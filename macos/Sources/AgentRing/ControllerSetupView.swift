// ControllerSetupView.swift — first-time controller setup, shown as a sheet so
// the General page stays short.

import SwiftUI

struct ControllerSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private let flasherURL = URL(string: "https://ainx.ink/agentring/flash/")!
    private let portalURL = URL(string: "http://192.168.4.1/")!

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("接入新控制器")
                        .font(.title3.weight(.semibold))
                    Text("新控制器先刷固件，再配网；已经预刷固件的控制器可以跳过第一步。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            step(
                1,
                "刷入固件",
                "用 USB-C 数据线连接控制器，在网页刷写器里选择串口并安装。只有裸板需要这一步。",
                action: ("网页刷写器", flasherURL)
            )
            step(
                2,
                "连接 Wi-Fi",
                "上电后连接 AgentRing-XXXX 热点，在打开的页面里选择 2.4 GHz 网络，并确认灯的形态与灯珠数，保存。",
                action: ("配网页面", portalURL)
            )
            step(
                3,
                "回到 App",
                "灯环会在这里自动出现；之后的固件升级用 Wi-Fi OTA。"
            )

            Text("网页刷写器需要在 Chrome 或 Edge 中打开。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: 440)
    }

    @ViewBuilder
    private func step(
        _ index: Int,
        _ title: String,
        _ body: String,
        action: (title: String, url: URL)? = nil
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(index)")
                .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.primary.opacity(0.08)))

            VStack(alignment: .leading, spacing: 3) {
                Text(LocalizedStringKey(title))
                    .font(.callout.weight(.medium))
                Text(LocalizedStringKey(body))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let action {
                    Button(LocalizedStringKey(action.title)) {
                        openURL(action.url)
                    }
                    .controlSize(.small)
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
    }
}
