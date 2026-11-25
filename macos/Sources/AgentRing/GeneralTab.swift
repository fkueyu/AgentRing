// GeneralTab.swift — service/ring diagnostics and maintenance actions.

import SwiftUI

// MARK: - 通用

struct GeneralTab: View {
    private enum FlashRoute {
        case ota
        case usb
    }

    @EnvironmentObject private var model: AgentRingModel
    @State private var confirmingClear = false
    @State private var flashRoute: FlashRoute?
    @StateObject private var firmware = FirmwareUpdater()
    @AppStorage("appLanguage") private var appLanguage = AppLanguage.system.rawValue

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    private var ringConnectionText: String {
        guard model.ringConnected else { return L10n.text("未连接") }
        return L10n.ringStatus(model.ringFPS, connected: true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "通用", subtitle: "本地服务、灯环与版本信息。") {
                StatusPill(
                    model.connected ? "已连接" : "未连接",
                    color: model.connected ? Theme.green : Theme.red
                )
            }
            .padding(.horizontal, Metrics.pagePadding)
            .padding(.top, 22)

            ScrollView(.vertical) {
                VStack(spacing: 14) {
                    SettingsCard("连接") {
                        SettingRow("本地服务", caption: L10n.text("内置") + " · " + model.base.absoluteString.replacingOccurrences(of: "http://", with: "")) {
                            Label(
                                LocalizedStringKey(model.connected ? "已连接" : "未连接"),
                                systemImage: model.connected ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                            )
                            .font(.callout)
                            .foregroundStyle(model.connected ? Theme.green : Theme.red)
                        }

                        Divider()

                        SettingRow("灯环", caption: model.ringConnected && !model.ringIP.isEmpty ? model.ringIP : nil) {
                            VStack(alignment: .trailing, spacing: 1) {
                                Label(
                                    LocalizedStringKey(ringConnectionText),
                                    systemImage: model.ringConnected
                                        ? "checkmark.circle.fill"
                                        : "exclamationmark.triangle.fill"
                                )
                                .font(.callout)
                                .foregroundStyle(model.ringConnected ? Theme.green : Theme.amber)
                            }
                        }

                        Divider()

                        HStack(spacing: 8) {
                            Button("重启服务") { model.restartService() }
                                .help("重启后会自动重连")
                            Spacer(minLength: 0)
                        }
                        .padding(.top, 2)
                    }

                    SettingsCard(
                        "灯环固件",
                        detail: firmware.manifest.map { "ESP32-C3 · \($0.version)" } ?? "ESP32-C3"
                    ) {
                        SettingRow(
                            "官网固件",
                            caption: L10n.text(firmware.phase.label)
                        ) {
                            HStack(spacing: 8) {
                                if firmware.busy {
                                    ProgressView().controlSize(.small)
                                }
                                Button("检查") {
                                    Task { await firmware.checkManifest() }
                                }
                                .disabled(firmware.busy)
                            }
                        }

                        Divider()

                        SettingRow(
                            "无线更新",
                            caption: model.ringConnected
                                ? (model.ringIP.isEmpty ? L10n.text("灯环已连接") : L10n.text("灯环") + " " + model.ringIP)
                                : L10n.text("灯环未连接")
                        ) {
                            Button("OTA 更新") {
                                flashRoute = .ota
                            }
                            .disabled(
                                firmware.busy
                                    || firmware.manifest == nil
                                    || !model.ringConnected
                                    || model.ringIP.isEmpty
                            )
                        }

                        #if DIRECT_BUILD
                        Divider()

                        SettingRow(
                            "USB 设备",
                            caption: firmware.selectedPort ?? L10n.text("未检测到 USB 设备")
                        ) {
                            HStack(spacing: 6) {
                                Picker("", selection: $firmware.selectedPort) {
                                    ForEach(firmware.ports) { port in
                                        Text(port.name).tag(Optional(port.path))
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 190)
                                .disabled(firmware.busy || firmware.ports.isEmpty)

                                Button {
                                    firmware.refreshPorts()
                                } label: {
                                    Image(systemName: "arrow.clockwise")
                                }
                                .disabled(firmware.busy)
                                .help("重新扫描串口")
                            }
                        }

                        Divider()

                        HStack(spacing: 10) {
                            Button("USB 刷写") {
                                flashRoute = .usb
                            }
                            .disabled(
                                firmware.busy
                                    || firmware.manifest == nil
                                    || firmware.selectedPort == nil
                            )
                            Spacer(minLength: 0)
                        }
                        .padding(.top, 2)
                        #endif

                        if firmware.phase == .flashing {
                            HStack(spacing: 10) {
                                if firmware.indeterminate {
                                    ProgressView().controlSize(.small)
                                    Text("正在通过 Wi-Fi 写入…")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                } else {
                                    ProgressView(value: firmware.progress)
                                        .frame(width: 130)
                                    Text("\(Int(firmware.progress * 100))%")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.top, 4)
                        } else if firmware.phase == .downloading {
                            ProgressView()
                                .controlSize(.small)
                                .padding(.top, 4)
                        }

                        Text("OTA 通过 Wi-Fi 写入备用 app 分区并重启，保留 Wi-Fi/NVS；USB 只用于直发版恢复。更新期间不要断电断开网络。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 6)

                        if case .failed(let message) = firmware.phase {
                            Text(message)
                                .font(.caption)
                                .foregroundStyle(Theme.red)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    SettingsCard("语言") {
                        SettingRow(
                            "界面语言",
                            caption: "切换 App 的界面语言，立即生效。"
                        ) {
                            Picker("", selection: $appLanguage) {
                                Text("跟随系统").tag(AppLanguage.system.rawValue)
                                Text("中文").tag(AppLanguage.zh.rawValue)
                                Text("English").tag(AppLanguage.en.rawValue)
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 220)
                        }
                    }

                    SettingsCard("维护") {
                        SettingRow(
                            "演示模式",
                            caption: "没有 agent 或灯环时，用合成会话展示完整界面；供演示和 App Store 审核使用。"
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

                        SettingRow(
                            "清除所有会话记录",
                            caption: "被杀掉的 agent 不会再发结束事件；这里可以立刻清掉。"
                        ) {
                            Button("清除", role: .destructive) { confirmingClear = true }
                                .foregroundStyle(Theme.red)
                        }
                    }

                    SettingsCard("关于") {
                        SettingRow("App 版本") {
                            Text(version).foregroundStyle(.secondary)
                        }
                        Divider()
                        SettingRow("服务版本") {
                            Text(model.serviceVersion.isEmpty ? "—" : model.serviceVersion)
                                .foregroundStyle(.secondary)
                        }
                        Divider()
                        SettingRow("硬件") {
                            Text("ESP32-C3 · 24 × WS2812B").foregroundStyle(.secondary)
                        }
                        Divider()
                        SettingRow("菜单栏") {
                            Text("活跃数 · 状态提示").foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.top, 18)
                .padding(.bottom, 24)
            }
            .padding(.horizontal, Metrics.pagePadding)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .alert("更新灯环固件？", isPresented: Binding(
            get: { flashRoute != nil },
            set: { if !$0 { flashRoute = nil } }
        )) {
            Button("开始更新") {
                let route = flashRoute
                flashRoute = nil
                Task {
                    switch route {
                    case .ota: await firmware.flashOTA(ringIP: model.ringIP)
                    case .usb: await firmware.flashUsb()
                    case nil: break
                    }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(flashRoute == .ota
                ? "通过 Wi-Fi 写入备用 app 分区并重启；保留 Wi-Fi/NVS。更新期间不要断电。"
                : "通过 USB 写入 app 分区；保留 Wi-Fi/NVS。刷写期间不要断开 USB。")
        }
        .task {
            await firmware.refresh()
        }
        .confirmationDialog("清除所有会话记录？", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("清除", role: .destructive) { model.clearSessions() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("记录会立即消失；下一次 agent 事件会重新建立。")
        }
    }
}
