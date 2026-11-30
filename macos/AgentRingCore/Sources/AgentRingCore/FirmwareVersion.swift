// FirmwareVersion.swift — dotted-version comparison for the OTA manifest.
//
// The site manifest, the ring's /version response and the app are versioned
// separately, so the updater must only offer a newer firmware. Versions are
// dotted numbers ("0.4.0"); a suffix after the digits in a component is
// ignored ("0.4.0-rc1" compares as 0.4.0). Anything without a numeric leading
// component is treated as unknown instead of guessing.

public enum FirmwareVersion {
    /// Returns -1, 0 or 1, or nil when either side cannot be parsed.
    public static func compare(_ lhs: String, _ rhs: String) -> Int? {
        guard let left = components(lhs), let right = components(rhs) else { return nil }
        let count = Swift.max(left.count, right.count)
        for index in 0..<count {
            let l = index < left.count ? left[index] : 0
            let r = index < right.count ? right[index] : 0
            if l != r { return l < r ? -1 : 1 }
        }
        return 0
    }

    /// True only when both versions parse and `candidate` is strictly newer.
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        compare(candidate, current) == 1
    }

    private static func components(_ version: String) -> [Int]? {
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var values: [Int] = []
        for raw in trimmed.split(separator: ".") {
            let digits = raw.prefix { $0.isNumber }
            guard let value = Int(digits), !digits.isEmpty else { return nil }
            values.append(value)
        }
        return values.isEmpty ? nil : values
    }
}
