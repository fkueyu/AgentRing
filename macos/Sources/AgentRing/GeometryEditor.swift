// GeometryEditor.swift — write the LED count and ring/strip shape to the ring.
//
// The ring owns the geometry (NVS). The editor sends `POST /geometry` to the
// ring's LAN endpoint, the ring persists it and resets its stream, and the app
// picks the new values up from the next hello/health poll.

import SwiftUI
import AgentRingCore

enum RingGeometryClient {
    static let token = "agentring-ota-2026"

    enum ClientError: LocalizedError {
        case badURL
        case badStatus(Int)
        case badPayload

        var errorDescription: String? {
            switch self {
            case .badURL: "invalid ring address"
            case .badStatus(let code): "ring returned \(code)"
            case .badPayload: "unexpected ring response"
            }
        }
    }

    static func send(
        ringIP: String,
        pixels: Int,
        topology: LedTopology
    ) async throws -> DeviceGeometry {
        var components = URLComponents()
        components.scheme = "http"
        components.host = ringIP
        components.port = 8080
        components.path = "/geometry"
        components.queryItems = [
            URLQueryItem(name: "pixels", value: String(pixels)),
            URLQueryItem(name: "shape", value: topology.rawValue),
        ]
        guard let url = components.url else { throw ClientError.badURL }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        // The ring services HTTP between frame writes; allow a few seconds.
        request.timeoutInterval = 12
        request.setValue(token, forHTTPHeaderField: "X-AgentRing-Token")

        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 30
        let session = URLSession(configuration: configuration)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ClientError.badPayload }
        guard http.statusCode == 200 else { throw ClientError.badStatus(http.statusCode) }

        struct Payload: Decodable {
            let pixels: Int?
            let shape: String?
        }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
              let pixels = payload.pixels,
              let shape = payload.shape,
              let topology = LedTopology(rawValue: shape) else {
            throw ClientError.badPayload
        }
        return DeviceGeometry(pixels: pixels, topology: topology)
    }
}

struct GeometryEditorView: View {
    let ringIP: String
    let initial: DeviceGeometry
    var onSaved: (DeviceGeometry) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @State private var pixels: Int
    @State private var topology: LedTopology
    @State private var busy = false
    @State private var error: String?

    init(
        ringIP: String,
        initial: DeviceGeometry,
        onSaved: @escaping (DeviceGeometry) -> Void = { _ in }
    ) {
        self.ringIP = ringIP
        self.initial = initial
        self.onSaved = onSaved
        _pixels = State(initialValue: initial.pixels)
        _topology = State(initialValue: initial.topology)
    }

    private var valid: Bool { (1...DeviceGeometry.maxPixels).contains(pixels) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("灯珠几何").font(.title3.weight(.semibold))
                Text("写入后灯环会短暂重连，App 会自动读取新的颗数与形态。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Picker("形态", selection: $topology) {
                Text("灯环").tag(LedTopology.ring)
                Text("灯条").tag(LedTopology.strip)
            }
            .pickerStyle(.segmented)

            HStack(spacing: 8) {
                Text("灯珠数量").font(.callout)
                Spacer(minLength: 8)
                TextField("", value: $pixels, format: .number)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64)
                Stepper("", value: $pixels, in: 1...DeviceGeometry.maxPixels)
                    .labelsHidden()
            }

            if let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Theme.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if busy {
                    ProgressView().controlSize(.small)
                }
                Button("写入灯环") {
                    Task { await save() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(busy || !valid)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    private func save() async {
        guard valid else { return }
        busy = true
        error = nil
        do {
            let saved = try await RingGeometryClient.send(
                ringIP: ringIP,
                pixels: pixels,
                topology: topology
            )
            onSaved(saved)
            dismiss()
        } catch {
            self.error = L10n.text("写入失败，请确认灯环在线后重试。")
            busy = false
        }
    }
}
