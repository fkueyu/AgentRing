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

    nonisolated static let httpPort: UInt16 = 7801
    nonisolated static let streamPort: UInt16 = 7802

    private let store = RingStateStore()
    private let paths = ServicePaths.resolve()
    private var config = CoreConfig.fallback
    private var http: HTTPServer?
    private var stream: FrameStreamServer?
    private var framePump: Task<Void, Never>?
    private var latestFrame: [UInt8] = []
    private var started = false
    private var preview: Preview?
    private var demoMode = UserDefaults.standard.bool(forKey: "AgentRingDemoMode")
    private var demoStartedAt = Date().timeIntervalSince1970 * 1_000
    private var saveTask: Task<Void, Never>?
    private var frameCount = 0
    private var lastFrameAt: Double = 0

    private var version: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "dev"
    }

    func start() async throws {
        guard !started else { return }
        try paths.ensure()
        await loadPersistedData()

        let http = HTTPServer(port: Self.httpPort) { [weak self] request in
            guard let self else { return .text("service stopped", status: 503) }
            return await self.handle(request)
        }
        let stream = FrameStreamServer(port: Self.streamPort)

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
        startFramePump()
        NSLog("AgentRing service listening on \(Self.httpPort)/tcp \(Self.streamPort)")
    }

    func stop() async {
        saveTask?.cancel()
        saveTask = nil
        framePump?.cancel()
        framePump = nil
        latestFrame = []
        http?.stop()
        stream?.stop()
        http = nil
        stream = nil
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
        let frame = await renderCurrentFrame(now: now)
        latestFrame = frame
        stream?.send(frame)
    }

    /// HTTP /frame reads the pump's latest frame, so the app preview and the
    /// physical ring always consume the same 30 fps sample.
    private func currentFrame(now: Double = Date().timeIntervalSince1970 * 1_000) async -> [UInt8] {
        if !latestFrame.isEmpty { return latestFrame }
        return await renderCurrentFrame(now: now)
    }

    private func renderCurrentFrame(now: Double) async -> [UInt8] {
        if let active = activePreview(now: now) {
            return renderPreview(active.state, effect: active.effect, now: now)
        }
        if demoMode {
            let elapsed = now - demoStartedAt
            let agents = DemoDirector.agents(elapsedMs: elapsed)
            let snapshot = RingSnapshot(
                ts: now,
                active: DemoDirector.activeCount(elapsedMs: elapsed),
                agents: agents
            )
            return FrameRenderer.render(snapshot, config: config, now: now)
        }
        let snapshot = await store.snapshot(
            doneHoldMs: config.motion.doneHoldSeconds * 1_000,
            staleMs: config.motion.staleMinutes * 60_000,
            endedGraceMs: 3 * 60_000
        )
        return FrameRenderer.render(snapshot, config: config, now: now)
    }

    private func renderPreview(_ state: String, effect: String, now: Double) -> [UInt8] {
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
        return FrameRenderer.render(snapshot, config: previewConfig, now: now)
    }

    private func previewGET(_ request: HTTPRequest) -> HTTPResponse {
        let state = request.query["state"] ?? "thinking"
        let effect = request.query["effect"] ?? effectFor(state)
        guard CoreConfig.effectsByState[state]?.contains(effect) == true else {
            return .text("unknown effect", status: 400)
        }
        let now = Date().timeIntervalSince1970 * 1_000
        return .data(Data(renderPreview(state, effect: effect, now: now)))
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
