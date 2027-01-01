// GeneralTab.swift — device, service, preferences and versions.
//
// The page is grouped by intent instead of by data source: one card for the
// physical ring (connection, LEDs, firmware), one for the embedded service, then
// preferences and about. Controller setup is a sheet so the page stays short.

import AgentRingCore
import SwiftUI

// MARK: - 通用

struct GeneralTab: View {
    @EnvironmentObject private var model: AgentRingModel
    @State private var confirmingClear = false
    @State private var showingGeometryEditor = false
    @State private var showingControllerSetup = false
    @State private var confirmingOTA = false
    /// Nil means the firmware card follows the currently connected ring; a
    /// ring's menu can pin it to another paired ring before checking updates.
    @State private var firmwareTargetIP: String?
    @State private var showingPairing = false
    @State private var renamingRing: RingStatus?
    @State private var geometryRing: RingStatus?
    @State private var forgettingRing: RingStatus?
    @State private var ringMessage: String?
    @StateObject private var firmware = FirmwareUpdater()
    @AppStorage("appLanguage") private var appLanguage = AppLanguage.system.rawValue

    private let supportURL = URL(string: "https://ainx.ink/agentring/support/")!
    private let otaFootnote = "OTA 通过 Wi-Fi 写入备用 app 分区并重启，保留 Wi-Fi/NVS。更新期间不要断电断开网络。"

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    // MARK: Ring

    private var ringStatusText: String {
        guard model.ringConnected else { return L10n.text("未连接") }
        return L10n.ringStatus(model.ringFPS, connected: true)
    }

    private var ringStatusColor: Color {
        model.ringConnected ? Theme.green : Theme.amber
    }

    private var otaTargetIP: String {
        firmwareTargetIP ?? model.ringIP
    }

    private var firmwareVersions: String {
        let ring = firmware.checkedRingIP == otaTargetIP ? (firmware.ringVersion ?? "—") : "—"
        let site = firmware.manifest?.version ?? "—"
        return L10n.text("灯环") + " " + ring + " · " + L10n.text("官网") + " " + site
    }

    private var canCheckFirmware: Bool {
        !firmware.busy && !otaTargetIP.isEmpty
    }

    private var canOTA: Bool {
        guard canCheckFirmware,
              firmware.manifest != nil,
              firmware.checkedRingIP == otaTargetIP,
              case .updateAvailable = firmware.updateState else { return false }
        return true
    }

    /// One line under the firmware row: what the site manifest means relative to
    /// the ring, or the last failure / success. Hidden while a transfer is running.
    private var firmwareStatus: (text: String, color: Color)? {
        if case .failed(let message) = firmware.phase, !message.isEmpty {
            return (message, Theme.red)
        }
        if case .done = firmware.phase {
            return (
                L10n.firmwareUpdated(firmware.ringVersion ?? firmware.manifest?.version ?? ""),
                Theme.green
            )
        }
        guard !firmware.busy else { return nil }
        guard firmware.manifest != nil else {
            return (L10n.text("尚未检查官网固件"), Color.secondary)
        }
        switch firmware.updateState {
        case .unknown:
            return (
                firmware.ringVersionLoading
                    ? L10n.firmwareReadingRing()
                    : L10n.firmwareUnknownRing(),
                Color.secondary
            )
        case .upToDate(let ring):
            return (L10n.firmwareUpToDate(ring), Theme.green)
        case .updateAvailable(_, let latest):
            return (L10n.firmwareUpdateAvailable(from: firmware.ringVersion ?? "", to: latest), Theme.green)
        case .websiteOlder(let ring, let latest):
            return (L10n.firmwareWebsiteOlder(ring: ring, site: latest), Theme.amber)
        }
    }

    private func checkFirmware() {
        let ip = otaTargetIP
        Task {
            await firmware.checkForUpdates(ringIP: ip)
        }
    }

    private var ringCardDetail: String {
        guard !model.rings.isEmpty else { return "ESP32-C3" }
        return L10n.ringCount(model.connectedRingCount, model.rings.count)
    }

    private var ringHint: String {
        guard !model.rings.isEmpty else {
            return L10n.text("灯环未连接。检查电源与 2.4 GHz Wi-Fi。")
        }
        if model.rings.contains(where: { $0.legacy }) {
            return L10n.text("有旧固件灯环尚未配对：先按旧方式更新固件，再配对。")
        }
        return L10n.text("同一 Wi-Fi 下的灯环可分别配对；配对后只有这台 Mac 能驱动它。")
    }

    // MARK: Cards

    private var ringCard: some View {
        SettingsCard("灯环", detail: ringCardDetail) {
            if model.rings.isEmpty {
                legacyRingRows
            } else {
                ForEach(model.rings) { ring in
                    ringRow(ring)
                    Divider()
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(ringHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("配对灯环…") { showingPairing = true }
                    .controlSize(.small)
            }

            HStack(spacing: 8) {
                Button("接入新控制器…") { showingControllerSetup = true }
                    .controlSize(.small)
                Spacer(minLength: 8)
            }

            firmwareSection

            if let message = ringMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(Theme.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Pre-pairing firmware still reports a single ring through `/health`; keep
    /// the original card so those users can OTA to the paired firmware.
    @ViewBuilder
    private var legacyRingRows: some View {
        SettingRow(
            "连接",
            caption: model.ringConnected && !model.ringIP.isEmpty ? model.ringIP : nil
        ) {
            Label(
                LocalizedStringKey(ringStatusText),
                systemImage: model.ringConnected
                    ? "checkmark.circle.fill"
                    : "exclamationmark.triangle.fill"
            )
            .font(.callout)
            .foregroundStyle(ringStatusColor)
        }

        Divider()

        SettingRow(
            "灯珠",
            caption: "\(model.geometry.pixels) × WS2812B · "
                + L10n.topologyName(model.geometry.topology)
        ) {
            Button("修改") { showingGeometryEditor = true }
                .disabled(!model.ringConnected || model.ringIP.isEmpty)
        }

        Divider()

        SettingRow("固件", caption: firmwareVersions) {
            EmptyView()
        }
    }

    private func ringRow(_ ring: RingStatus) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle()
                .fill(ring.connected ? Theme.green : Theme.amber)
                .frame(width: 8, height: 8)
                .padding(.top, 5)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(ring.name)
                        .font(.callout.weight(.medium))
                    if ring.legacy {
                        Text("旧固件")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(ringSubtitle(ring))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Menu {
                Button("识别") { identify(ring) }
                    .disabled(!ring.connected)
                Button("重命名…") { renamingRing = ring }
                Button("修改灯珠…") { geometryRing = ring }
                    .disabled(ring.ip == nil)
                Divider()
                Button("检查并更新固件…") {
                    guard let ip = ring.ip else { return }
                    firmwareTargetIP = ip
                    checkFirmware()
                }
                .disabled(ring.ip == nil || firmware.busy)
                Divider()
                Button("忘记此灯环…", role: .destructive) { forgettingRing = ring }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.vertical, 4)
    }

    private func ringSubtitle(_ ring: RingStatus) -> String {
        let shape = L10n.topologyName(LedTopology(rawValue: ring.shape) ?? .ring)
        if ring.legacy {
            return "\(ring.pixels) × WS2812B · \(shape)"
        }
        let ip = ring.ip ?? "—"
        return "\(ring.id.prefix(8)) · \(ring.pixels) × WS2812B · \(shape) · \(ip)"
    }

    private func identify(_ ring: RingStatus) {
        Task {
            if let failure = await model.identify(ring) {
                ringMessage = failure
            }
        }
    }

    /// Explicit check + update controls, version comparison and a real
    /// byte-level progress bar for the Wi-Fi OTA transfer.
    private var firmwareSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
                .padding(.top, 4)

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L10n.text("固件更新"))
                    .font(.callout.weight(.medium))
                Spacer(minLength: 8)
                Text(firmwareVersions)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if let status = firmwareStatus {
                Text(status.text)
                    .font(.caption)
                    .foregroundStyle(status.color)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Button(L10n.text("检查更新")) { checkFirmware() }
                    .disabled(!canCheckFirmware)
                Button(L10n.text("更新固件")) { confirmingOTA = true }
                    .disabled(!canOTA)
                    .help(otaFootnote)
                Spacer(minLength: 0)
            }

            firmwareProgressRow

            Text(otaFootnote)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var firmwareProgressRow: some View {
        switch firmware.phase {
        case .checking:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L10n.text("正在检查官网固件…"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .downloading, .verifying, .flashing, .rebooting:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(L10n.firmwareProgress(firmware.phase, progress: firmware.overallProgress))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text("\(Int((firmware.overallProgress * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if firmware.indeterminate {
                    ProgressView().controlSize(.small)
                } else {
                    ProgressView(value: firmware.overallProgress)
                }
            }
            .padding(.vertical, 2)
        default:
            EmptyView()
        }
    }

    private var preferencesCard: some View {
        SettingsCard("偏好") {
            SettingRow("界面语言") {
                Picker("", selection: $appLanguage) {
                    Text("跟随系统").tag(AppLanguage.system.rawValue)
                    Text("中文").tag(AppLanguage.zh.rawValue)
                    Text("English").tag(AppLanguage.en.rawValue)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 220)
            }

            Divider()

            SettingRow(
                "演示模式",
                caption: "用合成会话展示完整界面，便于演示与审核。"
            ) {
                Toggle("", isOn: Binding(
                    get: { model.demoMode },
                    set: { value in Task { await model.setDemoMode(value) } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            Divider()

            SettingRow("清除所有会话记录") {
                Button("清除", role: .destructive) { confirmingClear = true }
                    .foregroundStyle(Theme.red)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(
                "AgentRing \(version) · " + L10n.text("服务") + " "
                    + (model.serviceVersion.isEmpty ? "—" : model.serviceVersion)
            )
            .font(.caption)
            .foregroundStyle(.secondary)

            Spacer(minLength: 8)

            Button("重启服务") { model.restartService() }
                .buttonStyle(.link)
                .font(.caption)
                .help("重启后会自动重连")

            Link("帮助与支持", destination: supportURL)
                .font(.caption)
        }
    }

    // MARK: Body

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "通用", subtitle: "灯环、服务与偏好。") {
                StatusPill(
                    model.connected ? "服务运行中" : "服务未运行",
                    color: model.connected ? Theme.green : Theme.red
                )
            }
            .padding(.horizontal, Metrics.pagePadding)
            .padding(.top, 22)

            ScrollView(.vertical) {
                VStack(spacing: 14) {
                    ringCard
                    preferencesCard
                }
                .padding(.top, 18)
                .padding(.bottom, 18)
            }
            .padding(.horizontal, Metrics.pagePadding)

            footer
                .padding(.horizontal, Metrics.pagePadding)
                .padding(.top, 8)
                .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .alert(L10n.text("更新灯环固件？"), isPresented: $confirmingOTA) {
            Button(L10n.text("开始更新")) {
                Task { await firmware.flashOTA(ringIP: otaTargetIP) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(L10n.firmwareConfirmMessage(
                from: firmware.ringVersion,
                to: firmware.manifest?.version ?? ""
            ))
        }
        .task(id: otaTargetIP) {
            guard !otaTargetIP.isEmpty else { return }
            await firmware.checkForUpdates(ringIP: otaTargetIP)
        }
        .sheet(isPresented: $showingGeometryEditor) {
            GeometryEditorView(ringIP: model.ringIP, initial: model.geometry) { saved in
                model.noteGeometrySaved(saved)
            }
        }
        .sheet(isPresented: $showingControllerSetup) {
            ControllerSetupView()
        }
        .sheet(isPresented: $showingPairing) {
            RingPairingSheet()
        }
        .sheet(item: $renamingRing) { ring in
            RingRenameSheet(ring: ring) { name in
                Task {
                    if let failure = await model.rename(ring, to: name) {
                        ringMessage = failure
                    }
                }
            }
        }
        .sheet(item: $geometryRing) { ring in
            GeometryEditorView(ringIP: ring.ip ?? "", initial: ring.geometry) { saved in
                model.noteGeometrySaved(saved)
            }
        }
        .confirmationDialog(
            "忘记这个灯环？",
            isPresented: Binding(
                get: { forgettingRing != nil },
                set: { if !$0 { forgettingRing = nil } }
            ),
            presenting: forgettingRing
        ) { ring in
            Button("忘记", role: .destructive) {
                Task {
                    if let failure = await model.unpair(ring) {
                        ringMessage = failure
                    }
                }
            }
            Button("取消", role: .cancel) {}
        } message: { ring in
            Text(L10n.unpairMessage(ring.name))
        }
        .confirmationDialog("清除所有会话记录？", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("清除", role: .destructive) { model.clearSessions() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("记录会立即消失；下一次 agent 事件会重新建立。")
        }
    }
}
