import Foundation

/// A line the Mac writes back to a v2 ring. Legacy v1 clients never receive
/// text (their next bytes are frame data), see `docs/pairing.zh.md` §4.
public enum StreamCommand: Equatable, Sendable {
    case ok
    case wait
    case reject
    case revoke
    case paired
    case pair(host: String, secret: String)
    case unknown(String)
}

public enum StreamLine {
    public static let ok = "AGENTRING ok\n"
    public static let wait = "AGENTRING wait\n"
    public static let reject = "AGENTRING reject\n"
    public static let revoke = "AGENTRING revoke\n"

    public static func pair(host: String, secret: String) -> String {
        "AGENTRING pair host=\(host) secret=\(secret)\n"
    }

    public static func parse(_ line: String) -> StreamCommand {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" })
        guard tokens.count >= 2, tokens[0] == "AGENTRING" else { return .unknown(trimmed) }

        switch tokens[1] {
        case "ok":
            return .ok
        case "wait":
            return .wait
        case "reject":
            return .reject
        case "revoke":
            return .revoke
        case "paired":
            return .paired
        case "pair":
            var fields: [String: String] = [:]
            for token in tokens.dropFirst(2) {
                guard let equals = token.firstIndex(of: "=") else { continue }
                let key = String(token[..<equals]).lowercased()
                let value = String(token[token.index(after: equals)...])
                guard !key.isEmpty, !value.isEmpty else { continue }
                fields[key] = value
            }
            guard
                let host = fields["host"],
                let secret = fields["secret"],
                PairingSecret.isValid(secret)
            else { return .unknown(trimmed) }
            return .pair(host: host.lowercased(), secret: secret.lowercased())
        default:
            return .unknown(trimmed)
        }
    }
}

/// The ring's local HTTP admin port. During the pairing migration the token is
/// still the shared legacy constant; P2 moves it to a per-ring secret.
public enum RingHTTP {
    public static let port = 8080
    public static let token = "agentring-ota-2026"
}

public enum PairingSecret {
    public static let byteCount = 16

    /// 16 random bytes as 32 lowercase hex characters. `SystemRandomNumberGenerator`
    /// is the platform CSPRNG on Apple platforms.
    public static func make() -> String {
        var rng = SystemRandomNumberGenerator()
        var bytes: [UInt8] = []
        bytes.reserveCapacity(byteCount)
        for _ in 0..<byteCount {
            bytes.append(UInt8.random(in: 0...255, using: &rng))
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    public static func isValid(_ value: String) -> Bool {
        value.count == byteCount * 2 && value.allSatisfy(\.isHexDigit)
    }
}

/// The Mac host name is advertised in Bonjour TXT; keep it short and single
/// line so every mDNS stack (including the ESP32) can read it.
public enum HostTXT {
    public static func name(_ raw: String, maxBytes: Int = 60) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty else { return "Mac" }
        var output = ""
        var used = 0
        for character in cleaned {
            let width = String(character).utf8.count
            if used + width > maxBytes { break }
            output.append(character)
            used += width
        }
        return output.isEmpty ? "Mac" : output
    }

    public static let serviceName = "AgentRing"
    public static let serviceType = "_agentring._tcp"
}
