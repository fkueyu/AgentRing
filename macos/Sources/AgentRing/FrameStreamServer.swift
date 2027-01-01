// FrameStreamServer.swift — raw TCP 7802 frame stream for the ESP32 rings.
//
// Every ring announces itself with a hello line (`AGENTRING hello 2 id=… pixels=N
// shape=ring|strip state=paired|unpaired|probe`); the Mac answers with a single
// line (`ok` / `wait` / `reject` / `revoke` / `pair host=… secret=…`) and then,
// only for paired rings, streams N * 3 RGB bytes. Version 1 firmware keeps
// working as a legacy client: it receives frames and never receives text.
//
// The ownership model is one ring → one Mac, established by an explicit
// pairing step (ADR-011, docs/pairing.zh.md). Bonjour TXT only carries identity
// for discovery; the secret is what authorises a ring.

import Foundation
import Network
import AgentRingCore

struct FrameStreamStats: Sendable, Equatable {
    var frames = 0
    var lastAt: Double = 0
    var lastFrom = ""
    var clients = 0
    var lanFrames = 0
    var lanLastAt: Double = 0
    var lanLastFrom = ""
    var lanClients = 0
}

struct PairingWindowState: Sendable, Equatable {
    var open: Bool
    var until: Date?
}

enum PairingError: Error, Equatable {
    case notFound
    case timeout
    case refused
    case disconnected
    case saveFailed

    var message: String {
        switch self {
        case .notFound: return L10n.text("灯环不在配对候选中")
        case .timeout: return L10n.text("灯环没有确认配对")
        case .refused: return L10n.text("灯环拒绝了配对")
        case .disconnected: return L10n.text("灯环在配对完成前断开")
        case .saveFailed: return L10n.text("配对结果无法保存")
        }
    }
}

final class FrameStreamServer: @unchecked Sendable {
    private enum Phase: Equatable {
        case hello
        case candidate
        case pairing
        case ready
        case legacy
        case closing
    }

    private struct Client {
        let id: UUID
        let connection: NWConnection
        let remote: String
        let loopback: Bool
        var phase: Phase
        var hello: StreamHello?
        var pixels: Int
        var topology: LedTopology

        var isReady: Bool { phase == .ready || phase == .legacy }
    }

    private struct PendingPair {
        let ringID: String
        let name: String
        let secret: String
        let continuation: CheckedContinuation<Result<RingRecord, PairingError>, Never>
        var resumed = false
    }

    private let port: UInt16
    let hostID: String
    let hostName: String
    private let store: PairingStore
    private let queue = DispatchQueue(label: "ink.ainx.agentring.frames")
    private var listener: NWListener?
    private var clients: [UUID: Client] = [:]
    private var state = FrameStreamStats()
    private var helloBuffers: [UUID: Data] = [:]
    private var pairBuffers: [UUID: Data] = [:]
    private var pairingUntil: Date?
    private var windowTimer: DispatchWorkItem?
    private var pendingPairs: [String: PendingPair] = [:]
    private var ringLastFrame: [String: Double] = [:]
    private var ringLastIP: [String: String] = [:]
    private let helloTimeout: TimeInterval = 1.0
    private let candidateTimeout: TimeInterval = 180
    private let pairAckTimeout: TimeInterval = 8
    private let maxHelloBytes = 160

    init(port: UInt16, hostID: String, hostName: String, store: PairingStore) {
        self.port = port
        self.hostID = hostID
        self.hostName = hostName
        self.store = store
    }

    // MARK: - Lifecycle

    func start() throws {
        guard listener == nil else { return }
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw NSError(domain: "AgentRing.Stream", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "invalid stream port",
            ])
        }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        // A ring that vanishes with the Wi-Fi (no FIN/RST) must not stay
        // counted as connected: the app would keep writing into a dead socket
        // while the ring shows its amber link-loss animation.
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        tcp.keepaliveCount = 3
        tcp.keepaliveInterval = 2
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters, on: nwPort)
        // TXT carries identity for discovery; the ring selects its owner by
        // comparing `id`, so two Macs on one LAN never steal each other's rings.
        let txt = NWTXTRecord([
            "id": hostID,
            "name": HostTXT.name(hostName),
            "v": "2",
        ])
        listener.service = NWListener.Service(
            name: HostTXT.serviceName,
            type: HostTXT.serviceType,
            txtRecord: txt.data
        )
        listener.stateUpdateHandler = { state in
            if case .failed(let error) = state {
                NSLog("AgentRing stream listener failed: \(error)")
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    func stop() {
        queue.async {
            self.listener?.cancel()
            self.listener = nil
            for (ringID, pending) in self.pendingPairs {
                let result: Result<RingRecord, PairingError> = .failure(.disconnected)
                self.finishPendingLocked(ringID: ringID, pending: pending, result: result, rejectClientID: nil)
            }
            self.pendingPairs.removeAll()
            for client in self.clients.values { client.connection.cancel() }
            self.clients.removeAll()
            self.helloBuffers.removeAll()
            self.pairBuffers.removeAll()
            self.pairingUntil = nil
            self.windowTimer?.cancel()
            self.windowTimer = nil
            self.state.clients = 0
            self.state.lanClients = 0
        }
    }

    func stats() -> FrameStreamStats {
        queue.sync { state }
    }

    /// Pixel counts/topologies the pump must render this tick.
    func activeGeometries() -> [DeviceGeometry] {
        queue.sync {
            var seen = Set<String>()
            var result: [DeviceGeometry] = []
            for client in clients.values where client.isReady {
                let geometry = DeviceGeometry(pixels: client.pixels, topology: client.topology)
                if seen.insert(geometry.compact).inserted {
                    result.append(geometry)
                }
            }
            return result
        }
    }

    // MARK: - Pairing window

    func pairingState() -> PairingWindowState {
        queue.sync {
            PairingWindowState(open: pairingIsOpenLocked(), until: pairingUntil)
        }
    }

    func openPairingWindow(seconds: Int) -> PairingWindowState {
        queue.sync {
            let clamped = min(max(seconds, 30), 600)
            pairingUntil = Date().addingTimeInterval(TimeInterval(clamped))
            windowTimer?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.closePairingWindowLocked()
            }
            windowTimer = work
            queue.asyncAfter(deadline: .now() + TimeInterval(clamped), execute: work)
            return PairingWindowState(open: true, until: pairingUntil)
        }
    }

    func closePairingWindow() {
        queue.async {
            self.closePairingWindowLocked()
        }
    }

    private func pairingIsOpenLocked() -> Bool {
        guard let until = pairingUntil else { return false }
        return until > Date()
    }

    private func closePairingWindowLocked() {
        pairingUntil = nil
        windowTimer?.cancel()
        windowTimer = nil
        let candidates = clients.filter { $0.value.phase == .candidate }.map(\.key)
        for id in candidates {
            sendLine(StreamLine.reject, to: id, thenClose: true)
        }
    }

    func candidates() -> [PairingCandidate] {
        queue.sync {
            clients.values.compactMap { client in
                guard client.phase == .candidate, let hello = client.hello, let ringID = hello.ringID else {
                    return nil
                }
                return PairingCandidate(
                    id: ringID,
                    pixels: client.pixels,
                    shape: client.topology.rawValue,
                    ip: client.remote,
                    firmware: hello.firmware,
                    connectedAt: CoreISO8601.string(Date())
                )
            }
        }
    }

    /// Send `pair` to a waiting candidate and wait for its `paired` ack. The
    /// ring then closes the socket and reconnects with a paired hello.
    func pairCandidate(ringID: String, name: String) async -> Result<RingRecord, PairingError> {
        await withCheckedContinuation { continuation in
            queue.async {
                let key = ringID.lowercased()
                guard let clientID = self.clients.first(where: {
                    $0.value.phase == .candidate && $0.value.hello?.ringID == key
                })?.key else {
                    continuation.resume(returning: .failure(.notFound))
                    return
                }
                if var client = self.clients[clientID] {
                    client.phase = .pairing
                    self.clients[clientID] = client
                }
                let pending = PendingPair(
                    ringID: key,
                    name: name,
                    secret: PairingSecret.make(),
                    continuation: continuation
                )
                self.pendingPairs[key] = pending
                self.sendLine(StreamLine.pair(host: self.hostID, secret: pending.secret), to: clientID)
                self.readPairAck(clientID, ringID: key)
                self.queue.asyncAfter(deadline: .now() + self.pairAckTimeout) {
                    self.finishPair(ringID: key, result: .failure(.timeout), rejectClientID: clientID)
                }
            }
        }
    }

    // MARK: - Ring status

    func ringStatuses() -> [RingStatus] {
        queue.sync {
            var result = store.allRings().map { record -> RingStatus in
                let live = clients.values.first {
                    $0.isReady && $0.hello?.ringID == record.id
                }
                return RingStatus(
                    id: record.id,
                    name: record.name,
                    pixels: live?.pixels ?? record.pixels,
                    shape: live?.topology.rawValue ?? record.shape,
                    connected: live?.connection.state == .ready,
                    ip: live?.remote ?? ringLastIP[record.id] ?? record.lastIp,
                    lastFrameAt: ringLastFrame[record.id] ?? 0,
                    lastSeen: record.lastSeen,
                    legacy: false
                )
            }
            for client in clients.values where client.phase == .legacy {
                result.append(RingStatus(
                    id: "",
                    name: L10n.text("旧灯环"),
                    pixels: client.pixels,
                    shape: client.topology.rawValue,
                    connected: client.connection.state == .ready,
                    ip: client.remote,
                    lastFrameAt: 0,
                    lastSeen: nil,
                    legacy: true
                ))
            }
            return result
        }
    }

    // MARK: - Frames

    /// Push one rendered frame to every ready ring with this pixel count and
    /// topology. A ring that just announced a new geometry simply misses the
    /// current frame; the next pump tick renders its size.
    func publish(frame: [UInt8], pixels: Int, topology: LedTopology) {
        guard !frame.isEmpty, frame.count == pixels * 3 else { return }
        queue.async {
            let data = Data(frame)
            let now = Date().timeIntervalSince1970 * 1_000
            var sent = false
            var lanSent = false
            var lanRemote = ""
            for (id, client) in self.clients {
                guard
                    client.isReady,
                    client.pixels == pixels,
                    client.topology == topology,
                    client.connection.state == .ready
                else { continue }
                client.connection.send(content: data, completion: .contentProcessed { error in
                    if error != nil { self.remove(id) }
                })
                sent = true
                if let ringID = client.hello?.ringID, !ringID.isEmpty {
                    self.ringLastFrame[ringID] = now
                }
                if !client.loopback {
                    lanSent = true
                    lanRemote = client.remote
                }
            }
            guard sent else { return }
            self.state.frames += 1
            self.state.lastAt = now
            if lanSent {
                self.state.lanFrames += 1
                self.state.lanLastAt = now
                self.state.lanLastFrom = lanRemote
            }
            self.updateClientCounts()
        }
    }

    // MARK: - Connections

    private func accept(_ connection: NWConnection) {
        let id = UUID()
        let remote = Self.remoteHost(connection)
        let loopback = remote == "127.0.0.1" || remote == "::1"
            || remote == "localhost" || remote == "::ffff:127.0.0.1"
        let client = Client(
            id: id,
            connection: connection,
            remote: remote,
            loopback: loopback,
            phase: loopback ? .legacy : .hello,
            pixels: DeviceGeometry.fallback.pixels,
            topology: DeviceGeometry.fallback.topology
        )
        clients[id] = client
        updateClientCounts()

        connection.stateUpdateHandler = { [weak self] connectionState in
            if case .failed = connectionState { self?.remove(id) }
            if case .cancelled = connectionState { self?.remove(id) }
        }
        connection.start(queue: queue)

        if loopback {
            // Local readers (debug/preview) never send a hello.
            readForClose(id)
        } else {
            readHello(id)
            queue.asyncAfter(deadline: .now() + helloTimeout) { [weak self] in
                self?.helloDidTimeOut(id)
            }
        }
    }

    private func remove(_ id: UUID) {
        helloBuffers.removeValue(forKey: id)
        pairBuffers.removeValue(forKey: id)
        guard let client = clients.removeValue(forKey: id) else { return }
        if client.phase == .pairing, let ringID = client.hello?.ringID {
            finishPair(ringID: ringID, result: .failure(.disconnected), rejectClientID: nil)
        }
        if client.phase == .ready, let ringID = client.hello?.ringID {
            NSLog("AgentRing ring \(ringID) disconnected (\(client.remote))")
        }
        updateClientCounts()
        client.connection.cancel()
    }

    /// Only clients that finished the hello count as connected; a half-open
    /// socket waiting for a hello must not make the UI believe the ring is
    /// online.
    private func updateClientCounts() {
        let ready = clients.values.filter(\.isReady)
        state.clients = ready.count
        state.lanClients = ready.filter { !$0.loopback }.count
    }

    // MARK: - Hello

    private func readHello(_ id: UUID) {
        guard let client = clients[id], client.phase == .hello else { return }
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 256) {
            [weak self] data, _, isComplete, error in
            guard let self else { return }
            if isComplete || error != nil {
                self.remove(id)
                return
            }
            guard let data, !data.isEmpty else {
                self.readHello(id)
                return
            }
            self.consumeHello(id, data)
        }
    }

    private func consumeHello(_ id: UUID, _ data: Data) {
        guard let client = clients[id], client.phase == .hello else { return }
        var buffer = helloBuffers[id] ?? Data()
        buffer.append(data)

        if let newline = buffer.firstIndex(of: 0x0A) {
            let line = String(decoding: buffer[..<newline], as: UTF8.self)
            helloBuffers[id] = nil
            finishHello(id, line: line)
        } else if buffer.count > maxHelloBytes {
            helloBuffers[id] = nil
            reject(id)
        } else {
            helloBuffers[id] = buffer
            readHello(id)
        }
    }

    private func helloDidTimeOut(_ id: UUID) {
        guard let client = clients[id], client.phase == .hello else { return }
        helloBuffers[id] = nil
        // Old firmware before the hello line existed: assume the 24-LED ring.
        acceptLegacy(id, geometry: .fallback)
        _ = client
    }

    private func finishHello(_ id: UUID, line: String) {
        guard let client = clients[id], client.phase == .hello else { return }
        _ = client
        if let hello = StreamHello(line: line) {
            handleHello(id, hello: hello)
        } else if line.hasPrefix("AGENTRING hello 2") || line.contains("state=") {
            // A malformed v2 hello must never be mistaken for a legacy ring
            // that deserves frames.
            reject(id)
        } else {
            acceptLegacy(id, geometry: DeviceGeometry(helloLine: line) ?? .fallback)
        }
    }

    private func handleHello(_ id: UUID, hello: StreamHello) {
        switch hello.state {
        case .legacy:
            acceptLegacy(id, geometry: hello.geometry)

        case .probe:
            guard let ringID = hello.ringID else { reject(id); return }
            if store.hasRing(id: ringID) {
                sendLine(StreamLine.ok, to: id, thenClose: true)
            } else {
                reject(id)
            }

        case .unpaired:
            guard let ringID = hello.ringID else { reject(id); return }
            guard pairingIsOpenLocked() else {
                reject(id)
                return
            }
            var client = clients[id]!
            client.phase = .candidate
            client.hello = hello
            client.pixels = hello.pixels
            client.topology = hello.topology
            clients[id] = client
            sendLine(StreamLine.wait, to: id)
            updateClientCounts()
            queue.asyncAfter(deadline: .now() + candidateTimeout) { [weak self] in
                self?.candidateDidTimeOut(id, ringID: ringID)
            }

        case .paired:
            guard
                let ringID = hello.ringID,
                let secret = hello.secret
            else { reject(id); return }

            if store.isRevoked(id: ringID) {
                sendLine(StreamLine.revoke, to: id, thenClose: true)
                return
            }
            var known = store.ring(id: ringID)
            if known == nil, let previous = store.ring(matchingSecret: secret) {
                // The ring derives its id differently than when it was paired
                // (firmware changed the scheme). The secret is the durable
                // authorisation, so move the record to the new id and keep its
                // name instead of rejecting a ring the user already paired.
                if let adopted = try? store.rekey(id: previous.id, to: ringID) {
                    NSLog("AgentRing ring \(previous.id) returned as \(ringID)")
                    ringLastIP[previous.id] = nil
                    // The default name embeds the id; follow the new id so the
                    // list does not show a ring named after an id it no longer
                    // has. A name the user typed is left alone.
                    if adopted.name == L10n.ringDefaultName(previous.id) {
                        try? store.rename(id: ringID, name: L10n.ringDefaultName(ringID))
                    }
                    known = store.ring(id: ringID) ?? adopted
                }
            }
            guard let record = known else {
                // No record and no secret match: this Mac's authorisation for
                // the ring is gone. Revoke so the ring clears its stale NVS
                // pairing and can be paired again with one click, instead of
                // retrying forever.
                sendLine(StreamLine.revoke, to: id, thenClose: true)
                return
            }
            guard record.secret == secret else {
                sendLine(StreamLine.revoke, to: id, thenClose: true)
                return
            }
            acceptPaired(id, hello: hello, record: record)
        }
    }

    private func acceptLegacy(_ id: UUID, geometry: DeviceGeometry) {
        guard var client = clients[id], client.phase == .hello else { return }
        client.phase = .legacy
        client.hello = nil
        client.pixels = geometry.pixels
        client.topology = geometry.topology
        clients[id] = client
        updateClientCounts()
        readForClose(id)
    }

    private func acceptPaired(_ id: UUID, hello: StreamHello, record: RingRecord) {
        guard var client = clients[id], client.phase == .hello else { return }
        // 灯环断线重连时，旧连接可能还躺在 keepalive 窗口里；同一枚灯环
        // 只保留最新的一条，免得 UI 把死连接算成在线、帧继续写进旧 socket。
        let stale = clients.filter { $0.key != id && $0.value.hello?.ringID == record.id }.map(\.key)
        for old in stale {
            NSLog("AgentRing ring \(record.id) reconnected; closing stale client")
            remove(old)
        }
        client.phase = .ready
        client.hello = hello
        client.pixels = hello.pixels
        client.topology = hello.topology
        clients[id] = client
        store.markSeen(
            id: record.id,
            ip: client.remote,
            pixels: hello.pixels,
            shape: hello.topology.rawValue
        )
        ringLastIP[record.id] = client.remote
        sendLine(StreamLine.ok, to: id)
        NSLog("AgentRing ring \(record.id) connected from \(client.remote)")
        updateClientCounts()
        readForClose(id)
    }

    private func reject(_ id: UUID) {
        sendLine(StreamLine.reject, to: id, thenClose: true)
    }

    private func candidateDidTimeOut(_ id: UUID, ringID: String) {
        guard let client = clients[id], client.phase == .candidate else { return }
        sendLine(StreamLine.reject, to: id, thenClose: true)
        NSLog("AgentRing pairing candidate \(ringID) timed out")
    }

    // MARK: - Pairing ack

    private func readPairAck(_ id: UUID, ringID: String) {
        guard let client = clients[id], client.phase == .pairing else { return }
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 256) {
            [weak self] data, _, isComplete, error in
            guard let self else { return }
            if isComplete || error != nil {
                self.finishPair(ringID: ringID, result: .failure(.disconnected), rejectClientID: nil)
                return
            }
            guard let data, !data.isEmpty else {
                self.readPairAck(id, ringID: ringID)
                return
            }
            var buffer = self.pairBuffers[id] ?? Data()
            buffer.append(data)
            if let newline = buffer.firstIndex(of: 0x0A) {
                let line = String(decoding: buffer[..<newline], as: UTF8.self)
                self.pairBuffers[id] = nil
                if StreamLine.parse(line) == .paired {
                    self.completePair(id: id, ringID: ringID)
                } else {
                    self.finishPair(ringID: ringID, result: .failure(.refused), rejectClientID: id)
                }
            } else if buffer.count > maxHelloBytes {
                self.pairBuffers[id] = nil
                self.finishPair(ringID: ringID, result: .failure(.refused), rejectClientID: id)
            } else {
                self.pairBuffers[id] = buffer
                self.readPairAck(id, ringID: ringID)
            }
        }
    }

    private func completePair(id: UUID, ringID: String) {
        guard
            let pending = pendingPairs[ringID],
            !pending.resumed,
            let client = clients[id],
            let hello = client.hello
        else { return }
        let displayName = pending.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = RingRecord(
            id: ringID,
            name: displayName.isEmpty ? L10n.ringDefaultName(ringID) : displayName,
            secret: pending.secret,
            pixels: hello.pixels,
            shape: hello.topology.rawValue,
            lastIp: client.remote
        )
        do {
            let saved = try store.upsert(record)
            ringLastIP[ringID] = client.remote
            sendLine(StreamLine.ok, to: id, thenClose: true)
            if var closing = clients[id] {
                closing.phase = .closing
                clients[id] = closing
            }
            updateClientCounts()
            finishPair(ringID: ringID, result: .success(saved), rejectClientID: nil)
        } catch {
            NSLog("AgentRing pairing save failed: \(error)")
            finishPair(ringID: ringID, result: .failure(.saveFailed), rejectClientID: id)
        }
    }

    private func finishPair(
        ringID: String,
        result: Result<RingRecord, PairingError>,
        rejectClientID: UUID?
    ) {
        guard let pending = pendingPairs.removeValue(forKey: ringID) else { return }
        if let clientID = rejectClientID, clients[clientID]?.phase == .pairing {
            sendLine(StreamLine.reject, to: clientID, thenClose: true)
        }
        pending.continuation.resume(returning: result)
    }

    private func finishPendingLocked(
        ringID: String,
        pending: PendingPair,
        result: Result<RingRecord, PairingError>,
        rejectClientID: UUID?
    ) {
        if !pending.resumed {
            pending.continuation.resume(returning: result)
        }
        if let clientID = rejectClientID, clients[clientID]?.phase == .pairing {
            sendLine(StreamLine.reject, to: clientID, thenClose: true)
        }
    }

    // MARK: - Keep-alive read

    private func readForClose(_ id: UUID) {
        guard let client = clients[id] else { return }
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 1_024) {
            [weak self] _, _, isComplete, error in
            guard let self else { return }
            if isComplete || error != nil {
                self.remove(id)
                return
            }
            self.queue.async { self.readForClose(id) }
        }
    }

    // MARK: - Helpers

    private func sendLine(_ text: String, to id: UUID, thenClose: Bool = false) {
        guard let client = clients[id] else { return }
        let data = Data(text.utf8)
        let queue = self.queue
        client.connection.send(content: data, completion: .contentProcessed { [weak self] _ in
            guard thenClose else { return }
            // Give TCP a moment to flush the line before the FIN; a ring reads
            // this before it starts reading frames.
            queue.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.remove(id) }
        })
    }

    private static func remoteHost(_ connection: NWConnection) -> String {
        switch connection.endpoint {
        case .hostPort(let host, _):
            return String(describing: host)
        default:
            return ""
        }
    }
}
