// FirmwareUpdater.swift — check, verify and flash the published firmware over Wi-Fi.
// USB flashing lives in the web flasher now; the app only writes over the ring's
// token-protected OTA endpoint.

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
        case verifying
        case flashing
        case rebooting
        case done
        case failed(String)

        var label: String {
            switch self {
            case .idle: "未检查"
            case .checking: "检查中"
            case .ready: "可刷写"
            case .downloading: "下载固件"
            case .verifying: "校验固件"
            case .flashing: "正在刷写"
            case .rebooting: "等待灯环重启"
            case .done: "刷写完成"
            case .failed(let message): message
            }
        }

        var isBusy: Bool {
            switch self {
            case .checking, .downloading, .verifying, .flashing, .rebooting: true
            default: false
            }
        }
    }

    /// What the site manifest means relative to the firmware the ring reports.
    enum UpdateState: Equatable {
        case unknown
        case upToDate(ring: String)
        case updateAvailable(ring: String, latest: String)
        case websiteOlder(ring: String, latest: String)

        var canOffer: Bool {
            switch self {
            case .unknown, .updateAvailable: true
            case .upToDate, .websiteOlder: false
            }
        }
    }

    @Published private(set) var manifest: FirmwareManifest?
    /// The version the ring answers on `GET /version`; nil until it is read.
    @Published private(set) var ringVersion: String?
    /// IP of the ring `ringVersion` belongs to, so a multi-ring setup never
    /// compares one ring's version against another ring's OTA target.
    @Published private(set) var checkedRingIP: String?
    /// True while a version read is in flight, so the UI can distinguish
    /// "reading" from "the ring did not answer".
    @Published private(set) var ringVersionLoading = false
    @Published private(set) var lastCheckedAt: Date?
    @Published private(set) var phase: Phase = .idle
    /// Overall 0…1 progress across download, verification, upload and reboot.
    @Published private(set) var overallProgress: Double = 0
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

    private var transferConfiguration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 180
        return configuration
    }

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
    }

    var busy: Bool { phase.isBusy }

    var updateState: UpdateState {
        guard let ring = ringVersion, let latest = manifest?.version,
              let order = FirmwareVersion.compare(latest, ring) else { return .unknown }
        if order > 0 { return .updateAvailable(ring: ring, latest: latest) }
        if order == 0 { return .upToDate(ring: ring) }
        return .websiteOlder(ring: ring, latest: latest)
    }

    /// One-stop "Check for Updates": fetch the site manifest and read the
    /// target ring's running version, then let the UI compare them.
    func checkForUpdates(ringIP: String) async {
        guard !busy else { return }
        phase = .checking
        overallProgress = 0
        indeterminate = false
        lastCheckedAt = nil
        checkedRingIP = ringIP
        ringVersion = nil
        do {
            manifest = try await fetchManifest()
            if !ringIP.isEmpty {
                await refreshRingVersion(ringIP: ringIP)
            }
            phase = .ready
            lastCheckedAt = Date()
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Read the running firmware version. The ring's HTTP server is serviced
    /// between frame writes, so a reply can take a few seconds.
    func refreshRingVersion(ringIP: String) async {
        guard !ringIP.isEmpty else { return }
        ringVersionLoading = true
        defer { ringVersionLoading = false }
        var request = URLRequest(url: URL(string: "http://\(ringIP):8080/version")!)
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await firmwareSession.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let text = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            if checkedRingIP == ringIP { ringVersion = nil }
            return
        }
        ringVersion = text
        checkedRingIP = ringIP
    }

    func refresh() async {
        await checkManifest()
    }

    func checkManifest() async {
        guard !busy else { return }
        phase = .checking
        overallProgress = 0
        indeterminate = false
        do {
            manifest = try await fetchManifest()
            phase = .ready
            lastCheckedAt = Date()
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func fetchManifest() async throws -> FirmwareManifest {
        var request = URLRequest(url: manifestURL)
        request.timeoutInterval = 12
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await firmwareSession.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(FirmwareManifest.self, from: data)
    }

    func flashOTA(ringIP: String) async {
        guard !busy, let manifest, !ringIP.isEmpty else { return }
        if case .websiteOlder = updateState {
            phase = .failed(L10n.text("已阻止降级：官网固件比灯环旧。"))
            return
        }
        do {
            phase = .downloading
            overallProgress = 0.02
            indeterminate = false
            let image = try await download(manifest.app) { fraction in
                self.overallProgress = 0.02 + fraction * 0.33
            }

            // Let the progress bar settle on the verified step before upload.
            phase = .verifying
            overallProgress = 0.36
            indeterminate = true
            try await Task.sleep(nanoseconds: 80_000_000)

            phase = .flashing
            overallProgress = 0.36
            indeterminate = false
            let uploadFraction = try await upload(image, ringIP: ringIP) { fraction in
                self.overallProgress = 0.36 + fraction * 0.59
            }
            // A successful OTA reboots the ring and may drop the connection
            // before the response is fully delivered; waitForOTA verifies the
            // new version below instead of trusting the response.
            if uploadFraction < 0.98 {
                throw FirmwareError.connectionLost
            }

            phase = .rebooting
            overallProgress = 0.96
            indeterminate = true
            let version = await waitForOTA(ringIP: ringIP)
            if let version, version == manifest.version {
                ringVersion = version
                checkedRingIP = ringIP
                phase = .done
                overallProgress = 1
                indeterminate = false
            } else if let version {
                phase = .failed(L10n.firmwareVersionMismatch(got: version, expected: manifest.version))
                indeterminate = false
            } else {
                phase = .failed("灯环没有重新上线；检查电源后重试。")
                indeterminate = false
            }
        } catch {
            indeterminate = false
            phase = .failed(error.localizedDescription)
        }
    }

    private func waitForOTA(ringIP: String) async -> String? {
        for _ in 0..<15 {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            var request = URLRequest(url: URL(string: "http://\(ringIP):8080/version")!)
            // The ring serves HTTP between frame writes, so allow more than a
            // couple of seconds before calling it offline.
            request.timeoutInterval = 8
            request.cachePolicy = .reloadIgnoringLocalCacheData
            guard let (data, response) = try? await firmwareSession.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
            let version = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !version.isEmpty { return version }
        }
        return nil
    }

    private func download(
        _ image: FirmwareManifest.Image,
        progress: @escaping (Double) -> Void
    ) async throws -> Data {
        let directory = try cacheDirectory()
        let destination = directory.appendingPathComponent(image.file)
        if let cached = try? Data(contentsOf: destination),
           cached.count == image.size,
           SHA256.hash(data: cached).map({ String(format: "%02x", $0) }).joined() == image.sha256 {
            progress(1)
            downloadedVersion = manifest?.version
            return cached
        }

        var request = URLRequest(url: baseURL.appendingPathComponent(image.file))
        request.timeoutInterval = 60
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let delegate = TransferDelegate()
        delegate.onDownloadProgress = { written, expected in
            guard expected > 0 else { return }
            let fraction = min(1, Double(written) / Double(expected))
            Task { @MainActor in progress(fraction) }
        }
        let session = URLSession(configuration: transferConfiguration, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        let data: Data = try await withCheckedThrowingContinuation { continuation in
            delegate.onComplete = { status, error, buffer in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard status == 200 else {
                    continuation.resume(throwing: URLError(.badServerResponse))
                    return
                }
                continuation.resume(returning: buffer)
            }
            session.dataTask(with: request).resume()
        }
        guard data.count == image.size else {
            throw FirmwareError.sizeMismatch
        }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == image.sha256 else {
            throw FirmwareError.hashMismatch
        }
        try data.write(to: destination, options: .atomic)
        downloadedVersion = manifest?.version
        progress(1)
        return data
    }

    private func upload(
        _ image: Data,
        ringIP: String,
        progress: @escaping (Double) -> Void
    ) async throws -> Double {
        var request = URLRequest(url: URL(string: "http://\(ringIP):8080/ota")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/octet-stream", forHTTPHeaderField: "content-type")
        request.setValue(otaToken, forHTTPHeaderField: "X-AgentRing-Token")
        request.httpBody = image

        var lastFraction = 0.0
        let delegate = TransferDelegate()
        delegate.onUploadProgress = { sent, expected in
            guard expected > 0 else { return }
            let fraction = min(1, Double(sent) / Double(expected))
            Task { @MainActor in
                lastFraction = fraction
                progress(fraction)
            }
        }
        let session = URLSession(configuration: transferConfiguration, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        let status: Int? = await withCheckedContinuation { continuation in
            delegate.onComplete = { status, _, _ in
                continuation.resume(returning: status)
            }
            session.dataTask(with: request).resume()
        }
        if let status, status != 200 {
            throw FirmwareError.otaRejected(status)
        }
        return lastFraction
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

}

/// Reports byte-level download and upload progress for the two OTA transfers.
private final class TransferDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    var onDownloadProgress: ((Int64, Int64) -> Void)?
    var onUploadProgress: ((Int64, Int64) -> Void)?
    var onComplete: ((Int?, Error?, Data) -> Void)?
    private var buffer = Data()
    private var statusCode: Int?

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        statusCode = (response as? HTTPURLResponse)?.statusCode
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        buffer.append(data)
        onDownloadProgress?(Int64(buffer.count), dataTask.response?.expectedContentLength ?? -1)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        onUploadProgress?(totalBytesSent, totalBytesExpectedToSend)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let data = buffer
        buffer.removeAll(keepingCapacity: false)
        onComplete?(statusCode, error, data)
    }
}

enum FirmwareError: LocalizedError {
    case sizeMismatch
    case hashMismatch
    case otaRejected(Int)
    case connectionLost

    var errorDescription: String? {
        switch self {
        case .sizeMismatch: "Firmware size does not match the manifest"
        case .hashMismatch: "Firmware SHA-256 does not match the manifest"
        case .otaRejected(let status): "灯环拒绝了固件（HTTP \(status)）"
        case .connectionLost: "与灯环的连接中断；更新未完成，请重试。"
        }
    }
}
