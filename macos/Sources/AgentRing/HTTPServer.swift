// HTTPServer.swift — the tiny loopback HTTP API used by the app, hooks and
// local adapters. The service is embedded in the app; no Node process and no
// launchd job are involved.

import Foundation
import Network

struct HTTPRequest: Sendable {
    let method: String
    let version: String
    let path: String
    let query: [String: String]
    let headers: [String: String]
    let body: Data
    let remote: String

    var isLoopback: Bool {
        remote == "127.0.0.1" || remote == "::1" || remote == "localhost"
            || remote == "::ffff:127.0.0.1"
    }
}

struct HTTPResponse: Sendable {
    var status: Int
    var headers: [String: String]
    var body: Data

    static func json(_ object: Any, status: Int = 200) -> HTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]))
            ?? Data("{}".utf8)
        return HTTPResponse(
            status: status,
            headers: ["Content-Type": "application/json; charset=utf-8"],
            body: data
        )
    }

    static func text(_ text: String, status: Int = 200) -> HTTPResponse {
        HTTPResponse(
            status: status,
            headers: ["Content-Type": "text/plain; charset=utf-8"],
            body: Data(text.utf8)
        )
    }

    static func data(_ data: Data, contentType: String = "application/octet-stream") -> HTTPResponse {
        HTTPResponse(
            status: 200,
            headers: ["Content-Type": contentType, "Cache-Control": "no-store"],
            body: data
        )
    }

    static func empty(_ status: Int) -> HTTPResponse {
        HTTPResponse(status: status, headers: [:], body: Data())
    }

    func serialized(keepAlive: Bool = false) -> Data {
        var head = "HTTP/1.1 \(status) \(Self.reason(status))\r\n"
        var all = headers
        all["Content-Length"] = String(body.count)
        all["Connection"] = keepAlive ? "keep-alive" : "close"
        for key in all.keys.sorted() {
            head += "\(key): \(all[key] ?? "")\r\n"
        }
        head += "\r\n"
        var data = Data(head.utf8)
        data.append(body)
        return data
    }

    private static func reason(_ status: Int) -> String {
        switch status {
        case 200: "OK"
        case 204: "No Content"
        case 400: "Bad Request"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 413: "Payload Too Large"
        case 500: "Internal Server Error"
        case 501: "Not Implemented"
        case 503: "Service Unavailable"
        default: "Error"
        }
    }
}

/// One-request-per-connection HTTP/1.1 server. It is deliberately small: the
/// only clients are the app, the hook shims and local adapters.
final class HTTPServer: @unchecked Sendable {
    typealias Handler = @Sendable (HTTPRequest) async -> HTTPResponse

    private let port: UInt16
    private let handler: Handler
    private let queue = DispatchQueue(label: "ink.ainx.agentring.http")
    private var listener: NWListener?
    private var connections: [UUID: NWConnection] = [:]

    init(port: UInt16, handler: @escaping Handler) {
        self.port = port
        self.handler = handler
    }

    func start() throws {
        guard listener == nil else { return }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.allowLocalEndpointReuse = true
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw NSError(domain: "AgentRing.HTTP", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "invalid HTTP port",
            ])
        }
        // Bind loopback only. The API is for the app, hooks and local adapters;
        // the ring uses the separate TCP frame stream.
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: nwPort)
        let listener = try NWListener(using: parameters)
        listener.stateUpdateHandler = { state in
            if case .failed(let error) = state {
                NSLog("AgentRing HTTP listener failed: \(error)")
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
            for connection in self.connections.values { connection.cancel() }
            self.connections.removeAll()
        }
    }

    private func accept(_ connection: NWConnection) {
        let id = UUID()
        connections[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.remove(id, connection) }
            if case .cancelled = state { self?.remove(id, connection) }
        }
        connection.start(queue: queue)
        receive(connection, id: id, buffer: Data())
    }

    private func remove(_ id: UUID, _ connection: NWConnection) {
        connections.removeValue(forKey: id)
        connection.cancel()
    }

    private func receive(_ connection: NWConnection, id: UUID, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) {
            [weak self] data, _, isComplete, error in
            guard let self else { return }
            if error != nil {
                self.remove(id, connection)
                return
            }
            var combined = buffer
            if let data { combined.append(data) }

            switch self.parse(combined, connection: connection) {
            case .request(let request):
                Task { [weak self] in
                    guard let self else { return }
                    let response = request.isLoopback
                        ? await self.handler(request)
                        : HTTPResponse.text("local only", status: 403)
                    let keepAlive = request.version != "HTTP/1.0"
                        && request.headers["connection"]?.lowercased() != "close"
                        && request.isLoopback
                    self.send(response, on: connection, id: id, close: !keepAlive, keepAlive: keepAlive)
                }
            case .badRequest:
                self.send(.text("bad request", status: 400), on: connection, id: id, close: true)
            case .tooLarge:
                self.send(.text("payload too large", status: 413), on: connection, id: id, close: true)
            case .incomplete:
                if isComplete {
                    self.send(.text("incomplete request", status: 400), on: connection, id: id, close: true)
                } else {
                    self.receive(connection, id: id, buffer: combined)
                }
            }
        }
    }

    private enum ParseResult {
        case incomplete
        case request(HTTPRequest)
        case badRequest
        case tooLarge
    }

    private func parse(_ data: Data, connection: NWConnection) -> ParseResult {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerRange = data.range(of: separator) else {
            return data.count > 16_384 ? .badRequest : .incomplete
        }
        let headerData = data[..<headerRange.lowerBound]
        guard let headerText = String(data: headerData, encoding: .utf8) else { return .badRequest }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return .badRequest }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return .badRequest }
        let method = String(parts[0]).uppercased()
        let target = String(parts[1])
        let version = parts.count >= 3 ? String(parts[2]) : "HTTP/1.1"

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }

        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        if contentLength > 65_536 { return .tooLarge }
        let bodyStart = headerRange.upperBound
        let available = data.count - bodyStart
        guard available >= contentLength else { return .incomplete }
        let body = data.subdata(in: bodyStart..<(bodyStart + contentLength))

        var components = URLComponents(string: "http://127.0.0.1\(target)")
        let path = components?.path ?? target
        var query: [String: String] = [:]
        for item in components?.queryItems ?? [] {
            query[item.name] = item.value ?? ""
        }
        components = nil

        return .request(HTTPRequest(
            method: method,
            version: version,
            path: path,
            query: query,
            headers: headers,
            body: body,
            remote: Self.remoteHost(connection)
        ))
    }

    private func send(
        _ response: HTTPResponse,
        on connection: NWConnection,
        id: UUID,
        close: Bool = true,
        keepAlive: Bool = false
    ) {
        let data = response.serialized(keepAlive: keepAlive)
        connection.send(content: data, completion: .contentProcessed { [weak self] _ in
            guard let self else { return }
            if close {
                self.queue.async { self.remove(id, connection) }
            } else if keepAlive {
                // Reuse the socket for the next /frame poll. Closing every
                // preview frame made the preview visibly less smooth.
                self.queue.async {
                    guard self.connections[id] != nil else { return }
                    self.receive(connection, id: id, buffer: Data())
                }
            }
        })
        if close {
            queue.asyncAfter(deadline: .now() + 5) { [weak self] in
                self?.remove(id, connection)
            }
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
