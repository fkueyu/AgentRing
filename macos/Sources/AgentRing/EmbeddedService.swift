// EmbeddedService.swift — the self-contained AgentRing service.
//
// The app hosts the HTTP API, the TCP frame stream, state/config persistence
// and the renderer in-process. There is no Node service and no launchd job.

import Foundation
import AgentRingCore

private typealias CoreConfig = AgentRingCore.RingConfig

// MARK: - Paths and wire types

private struct ServicePaths: Sendable {
    let directory: URL

    static func resolve() -> ServicePaths {
        if let override = ProcessInfo.processInfo.environment["AGENTRING_DATA_DIR"], !override.isEmpty {
            return ServicePaths(directory: URL(fileURLWithPath: override, isDirectory: true))
        }
        let manager = FileManager.default
        let home = manager.homeDirectoryForCurrentUser
        let legacy = home.appendingPathComponent(".agentring", isDirectory: true)
        if manager.fileExists(atPath: legacy.path) {
            return ServicePaths(directory: legacy)
        }
        let support = (try? manager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? home.appendingPathComponent("Library/Application Support", isDirectory: true)
        return ServicePaths(directory: support.appendingPathComponent("AgentRing", isDirectory: true))
    }

    var configURL: URL { directory.appendingPathComponent("config.json") }
    var stateURL: URL { directory.appendingPathComponent("state.json") }
    var ringsURL: URL { directory.appendingPathComponent("rings.json") }
    var identityURL: URL { directory.appendingPathComponent("identity.json") }

    func ensure() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
}

private struct WireAgent: Codable, Sendable {
    let key: String
    let source: String
    let sessionId: String?
    let label: String
    let cwd: String?
    let tool: String?
    let state: String
}

private struct WireState: Codable, Sendable {
    let agents: [WireAgent]
    let active: Int
    let config: CoreConfig?
}

private struct StateEnvelope: Codable, Sendable {
    let version: Int?
    let savedAt: Double?
    let agents: [StoredAgent]
}

private struct Preview: Sendable {
    let state: String
    let effect: String
    let expiresAt: Double
}

private struct ServiceError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// MARK: - Service

actor AgentRingService {
    static let shared = AgentRingService()

    /// Ports are fixed for the real app; the overrides let a second instance
    /// run beside it (screenshots, lab rings, the pairing integration test).
    nonisolated static let httpPort: UInt16 = {
        UInt16(ProcessInfo.processInfo.environment["AGENTRING_HTTP_PORT"] ?? "") ?? 7801
    }()
    nonisolated static let streamPort: UInt16 = {
        UInt16(ProcessInfo.processInfo.environment["AGENTRING_STREAM_PORT"] ?? "") ?? 7802
    }()

    private let store = RingStateStore()
    private let paths = ServicePaths.resolve()
    /// Stable Mac identity advertised in Bonjour TXT and stored by every ring
    /// it owns (ADR-011).
    private let hostID: String
    private let hostName: String
    private let pairingStore: PairingStore
    private var config = CoreConfig.fallback
    private var http: HTTPServer?
    private var stream: FrameStreamServer?
    private var framePump: Task<Void, Never>?
    private var latestFrame: [UInt8] = []
    /// Dev override for screenshots: AGENTRING_GEOMETRY=60strip.
    private let geometryOverride: DeviceGeometry? = {
        guard let raw = ProcessInfo.processInfo.environment["AGENTRING_GEOMETRY"] else { return nil }
        return DeviceGeometry(compact: raw)
    }()
    private var geometry: DeviceGeometry
    private var started = false
    private var preview: Preview?
    private var demoMode = UserDefaults.standard.bool(forKey: "AgentRingDemoMode")
    private var demoStartedAt = Date().timeIntervalSince1970 * 1_000
    private var saveTask: Task<Void, Never>?
    /// A hidden menu-bar app is a prime App Nap candidate. Without this
    /// assertion macOS can coalesce the 30 fps pump; the ring treats a 2 s gap
    /// as a dropped stream, so it would reset the connection and flash amber
    /// while the app still looked healthy.
    private var activityToken: NSObjectProtocol?
    private var lastPumpAt: Double = 0
    private var frameCount = 0
    private var lastFrameAt: Double = 0

    private var version: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "dev"
    }

    init() {
        hostID = (try? HostIdentity.loadOrCreate(at: paths.identityURL)) ?? UUID().uuidString.lowercased()
        hostName = Host.current().localizedName ?? "Mac"
        pairingStore = PairingStore(fileURL: paths.ringsURL)
        if let override = geometryOverride {
            geometry = override
        } else if let raw = UserDefaults.standard.string(forKey: "AgentRingGeometry"),
                  let restored = DeviceGeometry(compact: raw) {
            geometry = restored
        } else {
            geometry = .fallback
        }
    }

    /// The ring is the source of truth: its hello sets the pixel count and shape
    /// that the renderer and the stream use from now on.
    private func applyGeometry(_ next: DeviceGeometry) {
        guard geometryOverride == nil, geometry != next else { return }
        geometry = next
        latestFrame = []
        UserDefaults.standard.set(next.compact, forKey: "AgentRingGeometry")
        NSLog("AgentRing ring geometry: \(next.pixels) \(next.topology.rawValue)")
    }

    func start() async throws {
        guard !started else { return }
        try paths.ensure()
        await loadPersistedData()

        let http = HTTPServer(port: Self.httpPort) { [weak self] request in
            guard let self else { return .text("service stopped", status: 503) }
            return await self.handle(request)
        }
        let stream = FrameStreamServer(
            port: Self.streamPort,
            hostID: hostID,
            hostName: hostName,
            store: pairingStore
        )

        do {
            try http.start()
            try stream.start()
        } catch {
            http.stop()
            stream.stop()
            throw error
        }
        self.http = http
        self.stream = stream
        if demoMode { demoStartedAt = Date().timeIntervalSince1970 * 1_000 }
        started = true
        // Keep the frame pump out of App Nap while the service is running.
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
            reason: "Stream agent status frames to the ring"
        )
        startFramePump()
        NSLog("AgentRing service listening on \(Self.httpPort)/tcp \(Self.streamPort)")
    }

    func stop() async {
        saveTask?.cancel()
        saveTask = nil
        framePump?.cancel()
        framePump = nil
        lastPumpAt = 0
        latestFrame = []
        http?.stop()
        stream?.stop()
        http = nil
        stream = nil
        if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
            activityToken = nil
        }
        started = false
        await saveStateNow()
    }

    func restart() async {
        await stop()
        try? await Task.sleep(nanoseconds: 250_000_000)
        do {
            try await start()
        } catch {
            NSLog("AgentRing service restart failed: \(error.localizedDescription)")
        }
    }

    // MARK: - HTTP

    private func handle(_ request: HTTPRequest) async -> HTTPResponse {
        switch (request.method, request.path) {
        case ("GET", "/health"):
            return .json(await healthPayload())
        case ("POST", "/demo"):
            return setDemo(request)
        case ("GET", "/state"):
            return await stateResponse(includeConfig: request.query["config"] == "1")
        case ("POST", "/ingest"):
            return await ingest(request)
        case ("GET", "/frame"):
            frameCount += 1
            lastFrameAt = Date().timeIntervalSince1970 * 1_000
            let frame = await currentFrame()
            return .data(Data(frame))
        case ("GET", "/capabilities"):
            return json(Capabilities.fallback)
        case ("GET", "/config"):
            return json(config)
        case ("POST", "/config"), ("PATCH", "/config"):
            return updateConfig(request)
        case ("POST", "/config/reset"):
            config = .fallback
            saveConfig()
            return json(config)
        case ("POST", "/forget"):
            return await forget(request)
        case ("GET", "/preview"):
            return previewGET(request)
        case ("POST", "/preview"):
            return previewPOST(request)
        case ("DELETE", "/preview"):
            preview = nil
            return .empty(204)
        case ("GET", "/sources"):
            return .json(SourceProbe.report())
        case ("GET", "/rings"):
            return .json(ringsPayload())
        case ("GET", "/pairing"):
            return .json(pairingPayload())
        case ("POST", "/pairing/open"):
            return openPairingWindow(request)
        case ("POST", "/pairing/close"):
            stream?.closePairingWindow()
            return .json(pairingPayload())
        case ("POST", "/pairing/accept"):
            return await acceptCandidate(request)
        case ("POST", "/rings/unpair"):
            return await unpairRing(request)
        case ("POST", "/rings/rename"):
            return renameRing(request)
        case ("POST", "/rings/identify"):
            return await identifyRing(request)
        case ("POST", let path) where path.hasSuffix("/install"):
            return .json([
                "ok": false,
                "error": "This build has no one-click installer. The hook scripts are still installable from the repository.",
            ], status: 501)
        case ("OPTIONS", _):
            return .empty(204)
        default:
            return .text("not found", status: 404)
        }
    }

    private func healthPayload() async -> [String: Any] {
        let stats = stream?.stats() ?? FrameStreamStats()
        return [
            "ok": true,
            "version": version,
            "sessions": demoMode ? DemoDirector.sessionCount : await store.count,
            "demo": demoMode,
            "port": Int(Self.httpPort),
            "pixels": geometry.pixels,
            "shape": geometry.topology.rawValue,
            "preview": activePreview()?.state as Any? ?? NSNull(),
            "frames": frameCount,
            "lanFrames": 0,
            "lanLastFrameAt": 0,
            "lanLastFrameFrom": "",
            "lastFrameAt": lastFrameAt,
            "lastFrameFrom": "127.0.0.1",
            "streamClients": stats.clients,
            "streamFrames": stats.frames,
            "streamLastFrameAt": stats.lanLastAt > 0 ? stats.lanLastAt : stats.lastAt,
            "streamLastFrameFrom": stats.lanLastAt > 0 ? stats.lanLastFrom : stats.lastFrom,
            "hostId": hostID,
            "hostName": hostName,
            "pairing": pairingPayload(),
            "rings": ringsPayload()["rings"] as? [[String: Any]] ?? [],
        ]
    }

    private func stateResponse(includeConfig: Bool) async -> HTTPResponse {
        let agents: [RingAgentSnapshot]
        let active: Int
        if demoMode {
            let elapsed = Date().timeIntervalSince1970 * 1_000 - demoStartedAt
            agents = DemoDirector.agents(elapsedMs: elapsed)
            active = DemoDirector.activeCount(elapsedMs: elapsed)
        } else {
            let snapshot = await store.snapshot(
                doneHoldMs: config.motion.doneHoldSeconds * 1_000,
                staleMs: config.motion.staleMinutes * 60_000,
                endedGraceMs: 3 * 60_000
            )
            agents = snapshot.agents
            active = snapshot.active
        }
        let payload = WireState(
            agents: agents.map {
                WireAgent(
                    key: $0.key,
                    source: $0.source,
                    sessionId: $0.sessionId,
                    label: $0.label,
                    cwd: $0.cwd,
                    tool: $0.tool,
                    state: $0.state.rawValue
                )
            },
            active: active,
            config: includeConfig ? config : nil
        )
        return json(payload)
    }

    private func setDemo(_ request: HTTPRequest) -> HTTPResponse {
        guard let object = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
              let enabled = object["enabled"] as? Bool else {
            return .text("bad demo request", status: 400)
        }
        demoMode = enabled
        UserDefaults.standard.set(enabled, forKey: "AgentRingDemoMode")
        demoStartedAt = Date().timeIntervalSince1970 * 1_000
        preview = nil
        return .json(["demo": enabled])
    }

    private func ingest(_ request: HTTPRequest) async -> HTTPResponse {
        guard let object = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any] else {
            return .text("bad json", status: 400)
        }
        let event: RingEvent
        if let source = request.query["source"], !source.isEmpty {
            event = HookMapper.map(object, source: source)
        } else {
            let source = (object["source"] as? String) ?? ""
            let name = (object["event"] as? String) ?? ""
            event = RingEvent(
                source: source,
                event: name,
                sessionId: (object["session_id"] as? String) ?? (object["sessionId"] as? String),
                cwd: object["cwd"] as? String,
                label: object["label"] as? String,
                tool: object["tool"] as? String,
                kind: object["kind"] as? String,
                message: object["message"] as? String
            )
        }
        let result = await store.ingest(event)
        guard result.ok else { return .text(result.reason ?? "bad event", status: 400) }
        if event.event != "control" { scheduleSave() }
        return .empty(204)
    }

    private func updateConfig(_ request: HTTPRequest) -> HTTPResponse {
        guard let incoming = try? JSONDecoder().decode(CoreConfig.self, from: request.body) else {
            return .text("bad config", status: 400)
        }
        config = incoming
        saveConfig()
        return json(config)
    }

    private func forget(_ request: HTTPRequest) async -> HTTPResponse {
        let object = (try? JSONSerialization.jsonObject(with: request.body) as? [String: Any]) ?? [:]
        if object["all"] as? Bool == true {
            let count = await store.clear()
            scheduleSave()
            return .json(["cleared": count])
        }
        let removed: Int
        if let sessionId = object["sessionId"] as? String {
            removed = await store.forget(sessionId: sessionId)
        } else {
            removed = 0
        }
        scheduleSave()
        return .json(["removed": removed])
    }

    // MARK: - Rings and pairing

    private func ringsPayload() -> [String: Any] {
        let rings = (stream?.ringStatuses() ?? []).map(ringPayload)
        return ["rings": rings, "hostId": hostID]
    }

    private func ringPayload(_ ring: RingStatus) -> [String: Any] {
        [
            "id": ring.id,
            "name": ring.name,
            "pixels": ring.pixels,
            "shape": ring.shape,
            "connected": ring.connected,
            "ip": ring.ip as Any? ?? NSNull(),
            "lastFrameAt": ring.lastFrameAt,
            "lastSeen": ring.lastSeen as Any? ?? NSNull(),
            "legacy": ring.legacy,
        ]
    }

    private func pairingPayload() -> [String: Any] {
        let window = stream?.pairingState() ?? PairingWindowState(open: false, until: nil)
        let candidates = (stream?.candidates() ?? []).map { candidate -> [String: Any] in
            [
                "id": candidate.id,
                "pixels": candidate.pixels,
                "shape": candidate.shape,
                "ip": candidate.ip,
                "firmware": candidate.firmware as Any? ?? NSNull(),
                "connectedAt": candidate.connectedAt as Any? ?? NSNull(),
            ]
        }
        return [
            "open": window.open,
            "until": window.until.map(Self.iso) ?? NSNull(),
            "candidates": candidates,
        ]
    }

    private func openPairingWindow(_ request: HTTPRequest) -> HTTPResponse {
        let object = (try? JSONSerialization.jsonObject(with: request.body) as? [String: Any]) ?? [:]
        let seconds = object["seconds"] as? Int ?? 120
        _ = stream?.openPairingWindow(seconds: seconds)
        return .json(pairingPayload())
    }

    private func acceptCandidate(_ request: HTTPRequest) async -> HTTPResponse {
        guard
            let object = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
            let ringID = object["id"] as? String,
            !ringID.isEmpty
        else {
            return .text("bad pairing request", status: 400)
        }
        guard let stream else {
            return .json(["ok": false, "error": "服务未启动"], status: 503)
        }
        let name = object["name"] as? String ?? ""
        switch await stream.pairCandidate(ringID: ringID, name: name) {
        case .success(let record):
            return .json(["ok": true, "ring": ringPayload(RingStatus(
                id: record.id,
                name: record.name,
                pixels: record.pixels,
                shape: record.shape,
                connected: true,
                ip: record.lastIp,
                lastFrameAt: 0,
                lastSeen: record.lastSeen,
                legacy: false
            ))])
        case .failure(let error):
            return .json(["ok": false, "error": error.message], status: 400)
        }
    }

    private func unpairRing(_ request: HTTPRequest) async -> HTTPResponse {
        guard
            let object = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
            let ringID = object["id"] as? String,
            let record = pairingStore.ring(id: ringID)
        else {
            return .text("unknown ring", status: 404)
        }
        var reachable = false
        if let ip = record.lastIp, !ip.isEmpty {
            reachable = await ringCommand(ip: ip, path: "/unpair")
            if !reachable {
                // The ring acknowledges `/unpair` and reboots almost immediately,
                // so the HTTP response can be lost in the reboot race. Ask the
                // ring whether it still holds a pairing before calling it offline.
                reachable = await ringClearedPairing(ip: ip)
            }
        }
        try? pairingStore.remove(id: record.id)
        if !reachable {
            // The ring is offline; revoke it so it clears the stale pairing the
            // next time it connects (protocol §7).
            try? pairingStore.addRevoked(id: record.id)
        }
        return .json(["ok": true, "removed": record.id, "ringReachable": reachable])
    }

    private func renameRing(_ request: HTTPRequest) -> HTTPResponse {
        guard
            let object = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
            let ringID = object["id"] as? String,
            let name = object["name"] as? String
        else {
            return .text("bad rename request", status: 400)
        }
        try? pairingStore.rename(id: ringID, name: name)
        guard let record = pairingStore.ring(id: ringID) else {
            return .text("unknown ring", status: 404)
        }
        return .json([
            "ok": true,
            "ring": [
                "id": record.id,
                "name": record.name,
                "pixels": record.pixels,
                "shape": record.shape,
            ] as [String: Any],
        ])
    }

    private func identifyRing(_ request: HTTPRequest) async -> HTTPResponse {
        guard
            let object = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
            let ringID = object["id"] as? String,
            let record = pairingStore.ring(id: ringID),
            let ip = record.lastIp,
            !ip.isEmpty
        else {
            return .json(["ok": false, "error": L10n.text("灯环不在线")], status: 400)
        }
        let reachable = await ringCommand(ip: ip, path: "/identify")
        return .json(["ok": reachable], status: reachable ? 200 : 400)
    }

    private func ringCommand(ip: String, path: String) async -> Bool {
        guard let url = URL(string: "http://\(ip):\(RingHTTP.port)\(path)") else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        // `/identify` and `/unpair` block the ring's single-client HTTP server for
        // up to ~3 s (LED flash / reboot); 3 s was exactly the timeout and made
        // every call look like a failure.
        request.timeoutInterval = 10
        request.setValue(RingHTTP.token, forHTTPHeaderField: "X-AgentRing-Token")
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    /// True when the ring answers `GET /pair` with `paired == false`.
    private func ringClearedPairing(ip: String) async -> Bool {
        for attempt in 0..<3 {
            if attempt > 0 {
                try? await Task.sleep(for: .milliseconds(400))
            }
            guard let url = URL(string: "http://\(ip):\(RingHTTP.port)/pair") else { return false }
            var request = URLRequest(url: url)
            request.timeoutInterval = 2
            guard
                let (data, response) = try? await URLSession.shared.data(for: request),
                (response as? HTTPURLResponse)?.statusCode == 200,
                let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let paired = object["paired"] as? Bool
            else { continue }
            if !paired { return true }
        }
        return false
    }

    private static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    // MARK: - Preview and frame

    private func activePreview(now: Double = Date().timeIntervalSince1970 * 1_000) -> Preview? {
        guard let preview, now < preview.expiresAt else { return nil }
        return preview
    }

    private func startFramePump() {
        framePump?.cancel()
        framePump = Task { [weak self] in
            var next = ContinuousClock.now
            while !Task.isCancelled {
                await self?.pumpFrame()
                next += .milliseconds(33)
                let now = ContinuousClock.now
                if next < now { next = now }
                try? await Task.sleep(until: next, clock: .continuous)
            }
        }
    }

    private func pumpFrame() async {
        let now = Date().timeIntervalSince1970 * 1_000
        if lastPumpAt > 0 {
            let gap = now - lastPumpAt
            if gap > 1_000 { NSLog("AgentRing frame pump gap \(Int(gap)) ms") }
        }
        lastPumpAt = now

        // Render once per distinct geometry: a 24-LED ring and a 60-LED strip
        // can share the same Mac without sharing a frame buffer.
        let geometries = stream?.activeGeometries() ?? []
        if geometryOverride == nil, let first = geometries.first {
            applyGeometry(first)
        }
        let renderGeometries = geometries.isEmpty ? [geometry] : geometries
        var firstFrame: [UInt8] = []
        for target in renderGeometries {
            let frame: [UInt8]
            if let active = activePreview(now: now) {
                frame = renderPreview(active.state, effect: active.effect, now: now, geometry: target)
            } else {
                frame = await renderCurrentFrame(now: now, geometry: target)
            }
            if firstFrame.isEmpty { firstFrame = frame }
            stream?.publish(frame: frame, pixels: target.pixels, topology: target.topology)
        }
        latestFrame = firstFrame
    }

    /// HTTP /frame reads the pump's latest frame, so the app preview and the
    /// physical ring always consume the same 30 fps sample.
    private func currentFrame(now: Double = Date().timeIntervalSince1970 * 1_000) async -> [UInt8] {
        if !latestFrame.isEmpty { return latestFrame }
        return await renderCurrentFrame(now: now, geometry: geometry)
    }

    private func renderCurrentFrame(now: Double, geometry: DeviceGeometry) async -> [UInt8] {
        if let active = activePreview(now: now) {
            return renderPreview(active.state, effect: active.effect, now: now, geometry: geometry)
        }
        if demoMode {
            let elapsed = now - demoStartedAt
            let agents = DemoDirector.agents(elapsedMs: elapsed)
            let snapshot = RingSnapshot(
                ts: now,
                active: DemoDirector.activeCount(elapsedMs: elapsed),
                agents: agents
            )
            return FrameRenderer.render(
                snapshot,
                config: config,
                leds: geometry.pixels,
                topology: geometry.topology,
                now: now
            )
        }
        let snapshot = await store.snapshot(
            doneHoldMs: config.motion.doneHoldSeconds * 1_000,
            staleMs: config.motion.staleMinutes * 60_000,
            endedGraceMs: 3 * 60_000
        )
        return FrameRenderer.render(
            snapshot,
            config: config,
            leds: geometry.pixels,
            topology: geometry.topology,
            now: now
        )
    }

    private func renderPreview(_ state: String, effect: String, now: Double, geometry: DeviceGeometry) -> [UInt8] {
        let source = config.sources.first(where: { $0.value.enabled })?.key ?? "preview"
        var previewConfig = config
        previewConfig.motion.effects.set(effect, for: state)
        let agent = RingAgentSnapshot(
            key: "preview:\(state)",
            source: source,
            sessionId: "preview:\(state)",
            label: "Preview",
            state: RingState(rawValue: state) ?? .thinking,
            sinceMs: state == "done" ? now.truncatingRemainder(dividingBy: 4_000) : 0,
            updatedMs: 0
        )
        let snapshot = RingSnapshot(ts: now, active: 1, agents: [agent])
        return FrameRenderer.render(
            snapshot,
            config: previewConfig,
            leds: geometry.pixels,
            topology: geometry.topology,
            now: now
        )
    }

    private func previewGET(_ request: HTTPRequest) -> HTTPResponse {
        let state = request.query["state"] ?? "thinking"
        let effect = request.query["effect"] ?? effectFor(state)
        guard CoreConfig.effectsByState[state]?.contains(effect) == true else {
            return .text("unknown effect", status: 400)
        }
        let now = Date().timeIntervalSince1970 * 1_000
        return .data(Data(renderPreview(state, effect: effect, now: now, geometry: geometry)))
    }

    private func previewPOST(_ request: HTTPRequest) -> HTTPResponse {
        guard let object = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any] else {
            return .text("bad json", status: 400)
        }
        let state = object["state"] as? String ?? "thinking"
        let effect = object["effect"] as? String ?? effectFor(state)
        guard CoreConfig.effectsByState[state]?.contains(effect) == true else {
            return .text("unknown effect", status: 400)
        }
        let ttl = Swift.min(600_000, Swift.max(1_000, object["ttlMs"] as? Double ?? 45_000))
        let expiresAt = Date().timeIntervalSince1970 * 1_000 + ttl
        preview = Preview(state: state, effect: effect, expiresAt: expiresAt)
        return .json(["ok": true, "state": state, "effect": effect, "expiresAt": expiresAt])
    }

    private func effectFor(_ state: String) -> String {
        switch state {
        case "thinking": config.motion.effects.thinking
        case "tool": config.motion.effects.tool
        case "editing": config.motion.effects.editing
        case "waiting": config.motion.effects.waiting
        case "done": config.motion.effects.done
        case "error": config.motion.effects.error
        default: "breathe"
        }
    }

    // MARK: - Persistence

    private func loadPersistedData() async {
        if let data = try? Data(contentsOf: paths.configURL),
           let loaded = try? JSONDecoder().decode(CoreConfig.self, from: data) {
            config = loaded
        }
        if let data = try? Data(contentsOf: paths.stateURL),
           let envelope = try? JSONDecoder().decode(StateEnvelope.self, from: data) {
            await store.hydrate(envelope.agents)
        }
    }

    private func json<T: Encodable>(_ value: T) -> HTTPResponse {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value) else {
            return .text("encoding error", status: 500)
        }
        return .data(data, contentType: "application/json; charset=utf-8")
    }

    private func saveConfig() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(config) else { return }
        try? data.write(to: paths.configURL, options: .atomic)
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            await self?.saveStateNow()
        }
    }

    private func saveStateNow() async {
        let envelope = StateEnvelope(
            version: 1,
            savedAt: Date().timeIntervalSince1970 * 1_000,
            agents: await store.serialize()
        )
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(envelope) else { return }
        try? data.write(to: paths.stateURL, options: .atomic)
    }
}

// MARK: - Source probe

private enum SourceProbe {
    static func report() -> [String: Any] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let manager = FileManager.default
        var entries: [[String: Any]] = []

        let dshPath = home.appendingPathComponent(".dsh", isDirectory: true)
        entries.append(entry(
            id: "dsh",
            detected: manager.fileExists(atPath: dshPath.path),
            path: dshPath.path,
            bridge: bridge(
                state: hasDshBridge(home: home) ? "installed" : "missing",
                detail: hasDshBridge(home: home) ? "DSH profile plugin detected" : "No AgentRing plugin found"
            )
        ))

        let codexPath = home.appendingPathComponent(".codex", isDirectory: true)
        entries.append(entry(
            id: "codex",
            detected: manager.fileExists(atPath: codexPath.path),
            path: codexPath.path,
            bridge: bridge(
                state: hasHook(path: codexPath.appendingPathComponent("hooks.json")) ? "installed" : "missing",
                detail: hasHook(path: codexPath.appendingPathComponent("hooks.json"))
                    ? "Codex hooks detected"
                    : "No AgentRing hooks found"
            )
        ))

        let claudePath = home.appendingPathComponent(".claude", isDirectory: true)
        entries.append(entry(
            id: "claude",
            detected: manager.fileExists(atPath: claudePath.path),
            path: claudePath.path,
            bridge: bridge(
                state: hasHook(path: claudePath.appendingPathComponent("settings.json")) ? "installed" : "missing",
                detail: hasHook(path: claudePath.appendingPathComponent("settings.json"))
                    ? "Claude hooks detected"
                    : "No AgentRing hooks found"
            )
        ))

        let workbuddyPath = home.appendingPathComponent(".codebuddy", isDirectory: true)
        entries.append(entry(
            id: "workbuddy",
            detected: manager.fileExists(atPath: workbuddyPath.path),
            path: workbuddyPath.path,
            bridge: bridge(
                state: hasHook(path: workbuddyPath.appendingPathComponent("settings.json")) ? "installed" : "missing",
                detail: hasHook(path: workbuddyPath.appendingPathComponent("settings.json"))
                    ? "WorkBuddy hooks detected"
                    : "No AgentRing hooks found"
            )
        ))

        return [
            "checkedAt": Date().timeIntervalSince1970 * 1_000,
            "entries": entries,
        ]
    }

    private static func entry(
        id: String,
        detected: Bool,
        path: String,
        bridge: [String: Any]?
    ) -> [String: Any] {
        var value: [String: Any] = [
            "id": id,
            "detected": detected,
            "install": detected ? ["path": path, "running": false] as [String: Any] : NSNull(),
            "bridge": bridge ?? NSNull(),
        ]
        if !detected { value["install"] = NSNull() }
        return value
    }

    private static func bridge(state: String, detail: String) -> [String: Any] {
        [
            "state": state,
            "kind": "hooks",
            "detail": detail,
            "installable": false,
        ]
    }

    private static func hasHook(path: URL) -> Bool {
        guard let data = try? Data(contentsOf: path),
              let text = String(data: data, encoding: .utf8) else { return false }
        return text.lowercased().contains("agentring")
    }

    private static func hasDshBridge(home: URL) -> Bool {
        let profiles = home.appendingPathComponent(".dsh/profiles", isDirectory: true)
        guard let names = try? FileManager.default.contentsOfDirectory(
            at: profiles,
            includingPropertiesForKeys: nil
        ) else { return false }
        return names.contains { profile in
            // DSH profiles install local bundles as node_modules entries and
            // list them in package.json; there is no top-level plugins folder.
            let package = profile.appendingPathComponent("package.json")
            if let data = try? Data(contentsOf: package),
               let text = String(data: data, encoding: .utf8),
               text.lowercased().contains("agentring") {
                return true
            }
            let module = profile.appendingPathComponent("node_modules/@local/agentring-dsh")
            return FileManager.default.fileExists(atPath: module.path)
        }
    }
}

private extension CoreConfig.Motion.Effects {
    mutating func set(_ value: String, for state: String) {
        switch state {
        case "thinking": thinking = value
        case "tool": tool = value
        case "editing": editing = value
        case "waiting": waiting = value
        case "done": done = value
        case "error": error = value
        default: break
        }
    }
}
