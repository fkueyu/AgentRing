// Localization.swift — the in-app language switch and small bilingual helpers.
//
// Static interface copy lives in Resources/<language>.lproj/Localizable.strings
// and is selected with SwiftUI's locale environment. Strings that are assembled
// at runtime (counts, statuses and service-provided labels) go through L10n so
// they can be translated without maintaining a second view hierarchy.

import Foundation
import AgentRingCore

enum AppLanguage: String, CaseIterable, Identifiable {
    case system, zh, en

    var id: String { rawValue }

    /// An environment override is useful for screenshots and UI review; normal
    /// runs read the saved preference and fall back to the system language.
    static var current: AppLanguage {
        if let raw = ProcessInfo.processInfo.environment["AGENTRING_LANGUAGE"],
           let language = AppLanguage(rawValue: raw) {
            return language
        }
        let stored = UserDefaults.standard.string(forKey: "appLanguage") ?? ""
        return AppLanguage(rawValue: stored) ?? .system
    }

    var locale: Locale {
        switch self {
        case .system: Locale.autoupdatingCurrent
        case .zh: Locale(identifier: "zh-Hans")
        case .en: Locale(identifier: "en")
        }
    }

    var isEnglish: Bool {
        switch self {
        case .en: true
        case .zh: false
        case .system: !(Locale.preferredLanguages.first?.hasPrefix("zh") ?? false)
        }
    }
}

enum L10n {
    static var isEnglish: Bool { AppLanguage.current.isEnglish }
    static var locale: Locale { AppLanguage.current.locale }

    private static let englishBundle: Bundle? = {
        guard let path = Bundle.main.path(forResource: "en", ofType: "lproj") else { return nil }
        return Bundle(path: path)
    }()

    /// Translate a complete key (a service label, a status phrase, …). Missing
    /// English entries fall back to the Chinese key rather than an empty string.
    static func text(_ key: String) -> String {
        guard isEnglish, let englishBundle else { return key }
        return englishBundle.localizedString(forKey: key, value: key, table: nil)
    }

    private static func plural(_ count: Int, _ singular: String, _ plural: String? = nil) -> String {
        count == 1 ? singular : (plural ?? singular + "s")
    }

    // MARK: Counts

    static func sessions(_ total: Int, active: Int) -> String {
        if isEnglish {
            return "\(total) \(plural(total, "session")) · \(active) active"
        }
        return "\(total) 个会话 · \(active) 个活跃"
    }

    static func sessions(_ total: Int) -> String {
        isEnglish ? "\(total) \(plural(total, "session"))" : "\(total) 个会话"
    }

    static func sessionsParenthetical(_ total: Int, active: Int) -> String {
        if isEnglish {
            return "\(total) \(plural(total, "session")) (\(active) active)"
        }
        return "\(total) 个会话（\(active) 活跃）"
    }

    static func activeSessions(_ active: Int) -> String {
        isEnglish ? "\(active) \(plural(active, "session")) running" : "\(active) 个会话进行中"
    }

    static func waitingApprovals(_ count: Int, long: Bool = false) -> String {
        if isEnglish {
            return long
                ? "\(count) \(plural(count, "session")) waiting for approval"
                : "\(count) waiting for approval"
        }
        return long ? "\(count) 个会话等待审批" : "\(count) 个等待审批"
    }

    static func errors(_ count: Int, long: Bool = false) -> String {
        if isEnglish {
            return long
                ? "\(count) \(plural(count, "session")) failed"
                : "\(count) \(plural(count, "error"))"
        }
        return long ? "\(count) 个会话报错" : "\(count) 个报错"
    }

    static func wired(_ count: Int) -> String {
        isEnglish ? "\(count) wired" : "\(count) 个已接入"
    }

    static func waitingSources(_ count: Int) -> String {
        isEnglish ? "\(count) waiting" : "\(count) 个待接入"
    }

    static func sources(_ count: Int) -> String {
        isEnglish ? "\(count) \(plural(count, "source"))" : "\(count) 个"
    }

    static func restSources(_ count: Int) -> String {
        if isEnglish {
            return "\(count) more \(plural(count, "source")) (colour and switch)"
        }
        return "其余 \(count) 个来源（颜色与开关）"
    }

    static func profile(_ name: String) -> String {
        isEnglish ? "\(name) profile" : "\(name) 配置"
    }

    // MARK: Ring and status

    static func ringStatus(_ fps: Int, synced: Bool = false, connected: Bool = false) -> String {
        if synced {
            if isEnglish { return fps > 0 ? "Ring synced · \(fps) fps" : "Ring synced" }
            return fps > 0 ? "灯环已同步 · \(fps) fps" : "灯环已同步"
        }
        if connected {
            if isEnglish { return fps > 0 ? "Connected · \(fps) fps" : "Connected" }
            return fps > 0 ? "已连接 · \(fps) fps" : "已连接"
        }
        if isEnglish { return fps > 0 ? "Ring online · \(fps) fps" : "Ring online" }
        return fps > 0 ? "灯环在线 · \(fps) fps" : "灯环在线"
    }

    static func previewFoot(synced: Bool) -> String {
        if isEnglish {
            return synced ? "Effect preview · synced to ring" : "Effect preview · ring offline"
        }
        return synced ? "效果预览 · 已同步灯环" : "效果预览 · 灯环未连接"
    }

    static func standbyLine(_ label: String) -> String {
        isEnglish ? "Standby · \(label)" : "待机 · \(label)"
    }

    static func effectLine(_ state: String, _ effect: String) -> String {
        "\(state) · \(effect)"
    }

    static func effectSpeedHelp(_ state: String) -> String {
        isEnglish ? "\(state) effect speed" : "\(state)的动效速度"
    }

    // MARK: Layout and timing

    static func segments(_ count: Int) -> String {
        isEnglish ? "\(count) \(plural(count, "segment"))" : "\(count) 段"
    }

    static func leds(_ count: Int) -> String {
        isEnglish ? "\(count) \(count == 1 ? "LED" : "LEDs")" : "\(count) 颗"
    }

    static func seconds(_ count: Int) -> String {
        isEnglish ? "\(count) s" : "\(count) 秒"
    }

    static func minutes(_ count: Int) -> String {
        isEnglish ? "\(count) min" : "\(count) 分"
    }

    static func segmentSummary(max: Int, gap: Int) -> String {
        if isEnglish {
            return "Up to \(max) \(plural(max, "segment")) · \(gap) \(gap == 1 ? "LED" : "LEDs") between"
        }
        return "最多 \(max) 段 · 段间空 \(gap) 颗灯"
    }

    static func actualBrightness(_ percent: Int) -> String {
        isEnglish ? "Output \(percent)%" : "实际输出 \(percent)%"
    }

    static func silentMinutes(_ minutes: Int) -> String {
        if isEnglish { return "Back to idle after \(minutes) min without events" }
        return "静默 \(minutes) 分钟后回到空闲"
    }

    static func colourFor(_ label: String) -> String {
        isEnglish ? "\(label) colours" : "\(label)配色"
    }

    static func layoutBlurb(_ id: String, seconds: Int) -> String {
        if isEnglish {
            switch id {
            case "focus":
                return "Keep only the segment that needs attention most; other sessions wait."
            case "rotate":
                return "Switch to the next group every \(seconds) s; useful when there are many sessions."
            default:
                return "Divide the ring between sessions in order; see all progress at a glance."
            }
        }
        switch id {
        case "focus":
            return "只保留最需要关注的那一段，其余会话暂时让位。"
        case "rotate":
            return "每隔 \(seconds) 秒轮换到下一组会话，适合会话很多时。"
        default:
            return "把环按顺序切分给每个会话，一眼看到全部进展。"
        }
    }

    // MARK: Service-provided source details

    /// The service describes a bridge in Chinese because it is also used by the
    /// browser preview. Translate the handful of shapes the sources probe emits
    /// while leaving paths, profile names and bundle names intact.
    static func sourceDetail(_ raw: String) -> String {
        guard isEnglish, raw != "—" else { return raw }

        if let range = raw.range(of: " 个 hook · ") {
            let count = raw[raw.startIndex..<range.lowerBound]
            let path = raw[range.upperBound...]
            return "\(count) hooks · \(path)"
        }

        if raw.hasPrefix("插件装在 "), let range = raw.range(of: "，当前运行 "), raw.hasSuffix(" 配置") {
            let installed = raw[raw.index(raw.startIndex, offsetBy: "插件装在 ".count)..<range.lowerBound]
            let profile = raw[range.upperBound..<raw.index(raw.endIndex, offsetBy: -" 配置".count)]
            return "Plugin installed in \(installed); running the \(profile) profile"
        }

        if raw.hasPrefix("已安装到 "), raw.hasSuffix("，但未在插件列表启用") {
            let profile = raw
                .replacingOccurrences(of: "已安装到 ", with: "")
                .replacingOccurrences(of: "，但未在插件列表启用", with: "")
            return "Installed in \(profile), but not enabled in the plugin list"
        }

        if raw.hasSuffix(" 中没有 AgentRing hook") {
            let path = raw.replacingOccurrences(of: " 中没有 AgentRing hook", with: "")
            return "No AgentRing hook in \(path)"
        }

        if raw.contains(" 配置 · ") {
            return raw.replacingOccurrences(of: " 配置 · ", with: " profile · ")
        }

        return text(raw)
    }

    // MARK: Firmware

    static func firmwareUpToDate(_ version: String) -> String {
        isEnglish ? "Up to date" : "已是最新"
    }

    static func firmwareUpdateAvailable(from ring: String, to latest: String) -> String {
        isEnglish ? "Update to \(latest) available" : "可更新到 \(latest)"
    }

    static func firmwareWebsiteOlder(ring: String, site: String) -> String {
        isEnglish
            ? "Ring \(ring) is newer than the site's \(site); downgrade blocked"
            : "灯环 \(ring) 比官网 \(site) 新，已阻止降级"
    }

    static func firmwareReadingRing() -> String {
        isEnglish ? "Reading ring version…" : "正在读取灯环版本…"
    }

    static func firmwareUnknownRing() -> String {
        isEnglish ? "Ring version unavailable" : "无法读取灯环版本"
    }

    static func firmwareCheckFailed(_ reason: String) -> String {
        isEnglish ? "Update check failed: \(reason)" : "检查更新失败：\(reason)"
    }

    static func firmwareProgress(_ phase: FirmwareUpdater.Phase, progress: Double) -> String {
        let pct = Int((progress * 100).rounded())
        switch phase {
        case .downloading:
            return isEnglish ? "Downloading firmware \(pct)%" : "下载固件 \(pct)%"
        case .verifying:
            return isEnglish ? "Verifying SHA-256…" : "校验 SHA-256…"
        case .flashing:
            return isEnglish ? "Flashing ring \(pct)%" : "写入灯环 \(pct)%"
        case .rebooting:
            return isEnglish ? "Waiting for ring to reboot…" : "等待灯环重启…"
        default:
            return ""
        }
    }

    static func firmwareUpdated(_ version: String) -> String {
        isEnglish ? "Updated to \(version)" : "已更新至 \(version)"
    }

    static func firmwareConfirmMessage(from: String?, to: String) -> String {
        if let from {
            return isEnglish
                ? "Update the ring from \(from) to \(to) over Wi-Fi (inactive app partition, reboot). Wi-Fi/NVS are preserved. Do not cut power."
                : "通过 Wi-Fi 将灯环从 \(from) 更新到 \(to)，写入备用 app 分区并重启；保留 Wi-Fi/NVS。更新期间不要断电。"
        }
        return isEnglish
            ? "Update ring firmware to \(to) over Wi-Fi (inactive app partition, reboot). Wi-Fi/NVS are preserved. Do not cut power."
            : "通过 Wi-Fi 将灯环固件更新到 \(to)，写入备用 app 分区并重启；保留 Wi-Fi/NVS。更新期间不要断电。"
    }

    static func firmwareVersionMismatch(got: String, expected: String) -> String {
        isEnglish
            ? "Ring rebooted on \(got), expected \(expected)"
            : "灯环已重启至 \(got)，但期望 \(expected)"
    }

    // MARK: Display geometry

    static func topologyName(_ topology: LedTopology) -> String {
        switch topology {
        case .ring: isEnglish ? "ring" : "灯环"
        case .strip: isEnglish ? "strip" : "灯条"
        }
    }

    static func powerCaption(lowLimit: Bool, pixels: Int, amps: String) -> String {
        if isEnglish {
            return lowLimit
                ? "The limit is low; bright scenes will be dimmed noticeably. \(pixels) white LEDs draw about \(amps) A."
                : "Frames scale down proportionally when the estimate exceeds the limit; \(pixels) white LEDs draw about \(amps) A."
        }
        return lowLimit
            ? "上限偏低，亮画面会被明显压暗；\(pixels) 颗全白约 \(amps) A。"
            : "估算电流超过上限时整帧等比压暗；\(pixels) 颗全白约 \(amps) A。"
    }
    // MARK: Rings

    static func ringCount(_ connected: Int, _ total: Int) -> String {
        isEnglish ? "\(connected)/\(total) online" : "\(connected)/\(total) 在线"
    }

    static func ringDefaultName(_ id: String) -> String {
        isEnglish ? "Ring \(id)" : "灯环 \(id)"
    }

    static func unpairMessage(_ name: String) -> String {
        isEnglish
            ? "“\(name)” will stop receiving frames; if it is offline, the pairing clears the next time it connects."
            : "「\(name)」将停止接收画面；如果它不在线，也会在下次连接时解除。"
    }

}
