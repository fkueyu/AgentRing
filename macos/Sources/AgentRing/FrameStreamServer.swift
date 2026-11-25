// FrameStreamServer.swift — raw TCP 7802 frame stream for the ESP32.
//
// Clients read exactly 72 bytes at a time. The server pushes a fresh frame at
// ~30 fps and deliberately drops a tick for a slow client rather than building
// a stale backlog.

import Foundation
import Network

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

final class FrameStreamServer: @unchecked Sendable {
    typealias Provider = @Sendable () async -> [UInt8]

    private struct Client {
        let id: UUID
        let connection: NWConnection
        let remote: String
        let loopback: Bool
    }

    private let port: UInt16
    private let provider: Provider
    private let queue = DispatchQueue(label: "ink.ainx.agentring.frames")
    private var listener: NWListener?
    private var clients: [UUID: Client] = [:]
    private var timer: DispatchSourceTimer?
    private var fetching = false
    private var state = FrameStreamStats()

    init(port: UInt16, provider: @escaping Provider) {
        self.port = port
        self.provider = provider
    }

    func start() throws {
        guard listener == nil else { return }
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw NSError(domain: "AgentRing.Stream", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "invalid stream port",
            ])
        }
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters, on: nwPort)
        // The ESP32 finds the Mac via Bonjour; without this advertisement it
        // would keep polling the old service's stale address.
        listener.service = NWListener.Service(name: "AgentRing", type: "_agentring._tcp")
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

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(33))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        queue.async {
            self.timer?.cancel()
            self.timer = nil
            self.listener?.cancel()
            self.listener = nil
            for client in self.clients.values { client.connection.cancel() }
            self.clients.removeAll()
            self.state.clients = 0
            self.state.lanClients = 0
        }
    }

    func stats() -> FrameStreamStats {
        queue.sync { state }
    }

    private func accept(_ connection: NWConnection) {
        let id = UUID()
        let remote = Self.remoteHost(connection)
        let loopback = remote == "127.0.0.1" || remote == "::1"
            || remote == "localhost" || remote == "::ffff:127.0.0.1"
        let client = Client(id: id, connection: connection, remote: remote, loopback: loopback)
        clients[id] = client
        state.clients = clients.count
        if !loopback { state.lanClients += 1 }

        connection.stateUpdateHandler = { [weak self] connectionState in
            if case .failed = connectionState { self?.remove(id) }
            if case .cancelled = connectionState { self?.remove(id) }
        }
        connection.start(queue: queue)
        // Read so a peer close is observed. Clients only listen.
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) {
            [weak self] _, _, isComplete, error in
            if isComplete || error != nil { self?.remove(id) }
        }
    }

    private func remove(_ id: UUID) {
        guard let client = clients.removeValue(forKey: id) else { return }
        if !client.loopback {
            state.lanClients = Swift.max(0, state.lanClients - 1)
        }
        state.clients = clients.count
        client.connection.cancel()
    }

    private func tick() {
        guard !clients.isEmpty, !fetching else { return }
        fetching = true
        Task { [weak self] in
            guard let self else { return }
            let frame = await self.provider()
            self.queue.async {
                self.fetching = false
                guard !frame.isEmpty else { return }
                self.broadcast(frame)
            }
        }
    }

    private func broadcast(_ frame: [UInt8]) {
        guard !clients.isEmpty else { return }
        let data = Data(frame)
        let now = Date().timeIntervalSince1970 * 1_000
        var lanRemote = ""
        for client in clients.values {
            guard client.connection.state == .ready else { continue }
            client.connection.send(content: data, completion: .contentProcessed { _ in })
            if !client.loopback { lanRemote = client.remote }
        }
        state.frames += 1
        state.lastAt = now
        state.clients = clients.count
        if !lanRemote.isEmpty {
            state.lanFrames += 1
            state.lanLastAt = now
            state.lanLastFrom = lanRemote
        }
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
