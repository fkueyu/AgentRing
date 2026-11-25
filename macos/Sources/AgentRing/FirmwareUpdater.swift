// FirmwareUpdater.swift — fetch the published firmware, verify it, and flash
// it over USB-Serial/JTAG.

import CryptoKit
import Foundation
import AgentRingCore

@MainActor
final class FirmwareUpdater: ObservableObject {
    enum Phase: Equatable {
        case idle
        case checking
        case ready
        case downloading
        case flashing
        case done
        case failed(String)

        var label: String {
            switch self {
            case .idle: "未检查"
            case .checking: "检查中"
            case .ready: "可刷写"
            case .downloading: "下载固件"
            case .flashing: "正在刷写"
            case .done: "刷写完成"
            case .failed(let message): message
            }
        }

        var isBusy: Bool {
            switch self {
            case .checking, .downloading, .flashing: true
            default: false
            }
        }
    }

    @Published private(set) var manifest: FirmwareManifest?
    @Published private(set) var ports: [SerialPortInfo] = []
    @Published var selectedPort: String?
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var progress: Double = 0
    @Published private(set) var indeterminate = false
    @Published private(set) var downloadedVersion: String?

    private let manifestURL: URL
    private let baseURL: URL
    private let otaToken = "agentring-ota-2026"
    /// The status URLSession is deliberately short-timeout; firmware is larger
    /// and may take longer than its 4 s resource limit.
    private let firmwareSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 180
        return URLSession(configuration: configuration)
    }()

    init() {
        let base: URL
        if let raw = ProcessInfo.processInfo.environment["AGENTRING_FIRMWARE_BASE"],
           let url = URL(string: raw) {
            base = url
        } else {
            base = URL(string: "https://ainx.ink/agentring/firmware/")!
        }
        baseURL = base
        manifestURL = base.appendingPathComponent("manifest.json")
        #if DIRECT_BUILD
        refreshPorts()
        #endif
    }

    var busy: Bool { phase.isBusy }

    func refresh() async {
        refreshPorts()
        await checkManifest()
    }

    func refreshPorts() {
        let found = ESP32Flasher.listPorts()
        ports = found
        if let selectedPort, found.contains(where: { $0.path == selectedPort }) {
            return
        }
        selectedPort = found.first?.path
    }

    func checkManifest() async {
        guard !busy else { return }
        phase = .checking
        do {
            var request = URLRequest(url: manifestURL)
            request.timeoutInterval = 12
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, response) = try await firmwareSession.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            let manifest = try JSONDecoder().decode(FirmwareManifest.self, from: data)
            self.manifest = manifest
            phase = .ready
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func flashUsb() async {
        guard !busy, let manifest, let port = selectedPort else { return }
        indeterminate = false
        do {
            phase = .downloading
            progress = 0
            let imageURL = try await download(manifest.app)
            phase = .flashing
            progress = 0
            let image = try Data(contentsOf: imageURL)
            try await runFlash(image: image, offset: manifest.app.offset, port: port)
            phase = .done
            progress = 1
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func flashOTA(ringIP: String) async {
        guard !busy, let manifest, !ringIP.isEmpty else { return }
        do {
            phase = .downloading
            progress = 0
            indeterminate = false
            let imageURL = try await download(manifest.app)
            let image = try Data(contentsOf: imageURL)

            phase = .flashing
            indeterminate = true
            var request = URLRequest(url: URL(string: "http://\(ringIP):8080/ota")!)
            request.httpMethod = "POST"
            request.timeoutInterval = 120
            request.setValue("application/octet-stream", forHTTPHeaderField: "content-type")
            request.setValue(otaToken, forHTTPHeaderField: "X-AgentRing-Token")
            // A successful OTA reboots the ring and may drop the connection
            // before the response is fully delivered; treat that as expected
            // and verify with /version below instead.
            _ = try? await firmwareSession.upload(for: request, from: image)
            indeterminate = false

            let ready = await waitForOTA(ringIP: ringIP)
            if ready {
                phase = .done
                progress = 1
            } else {
                phase = .failed("灯环没有重新上线；检查电源后重试，或改用 USB 恢复。")
            }
        } catch {
            indeterminate = false
            phase = .failed(error.localizedDescription)
        }
    }

    private func waitForOTA(ringIP: String) async -> Bool {
        for _ in 0..<12 {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            var request = URLRequest(url: URL(string: "http://\(ringIP):8080/version")!)
            request.timeoutInterval = 3
            request.cachePolicy = .reloadIgnoringLocalCacheData
            if let (_, response) = try? await firmwareSession.data(for: request),
               (response as? HTTPURLResponse)?.statusCode == 200 {
                return true
            }
        }
        return false
    }

    private func download(_ image: FirmwareManifest.Image) async throws -> URL {
        let directory = try cacheDirectory()
        let destination = directory.appendingPathComponent(image.file)
        if let cached = try? Data(contentsOf: destination),
           cached.count == image.size,
           SHA256.hash(data: cached).map({ String(format: "%02x", $0) }).joined() == image.sha256 {
            return destination
        }

        var request = URLRequest(url: baseURL.appendingPathComponent(image.file))
        request.timeoutInterval = 60
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (temporary, response) = try await firmwareSession.download(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        let data = try Data(contentsOf: temporary)
        guard data.count == image.size else {
            throw FirmwareError.sizeMismatch
        }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == image.sha256 else {
            throw FirmwareError.hashMismatch
        }
        try data.write(to: destination, options: .atomic)
        downloadedVersion = manifest?.version
        return destination
    }

    private func cacheDirectory() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = base.appendingPathComponent("AgentRing/firmware", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func runFlash(image: Data, offset: UInt32, port: String) async throws {
        let updater = self
        try await Task.detached(priority: .userInitiated) {
            try ESP32Flasher.flash(image: image, offset: offset, port: port) { percent in
                Task { @MainActor in
                    updater.progress = percent
                }
            }
        }.value
    }
}

enum FirmwareError: LocalizedError {
    case sizeMismatch
    case hashMismatch

    var errorDescription: String? {
        switch self {
        case .sizeMismatch: "Firmware size does not match the manifest"
        case .hashMismatch: "Firmware SHA-256 does not match the manifest"
        }
    }
}
