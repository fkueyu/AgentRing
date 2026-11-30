// RingManagementSheets.swift — pairing and rename sheets for the ring card.
//
// Pairing is the only moment two devices talk in both directions: the ring
// knocks, the user confirms, the Mac hands over a secret. The sheet stays
// deliberately short — a status line, the found rings, one action per row.

import AgentRingCore
import SwiftUI

// MARK: - Pairing

struct RingPairingSheet: View {
    @EnvironmentObject private var model: AgentRingModel
    @Environment(\.dismiss) private var dismiss
    @State private var pendingID: String?
    @State private var error: String?

    private var windowCaption: String {
        model.pairing.open
            ? L10n.text("正在搜索附近灯环，窗口持续 2 分钟。")
            : L10n.text("配对窗口未打开。")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("配对灯环")
                    .font(.headline)
                Spacer(minLength: 8)
                Button("完成") { dismiss() }
                    .controlSize(.small)
            }

            Text("给灯环断电，10 秒内重新上电，重复三次；它会出现在下面。配对后只有这台 Mac 能驱动它。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Circle()
                    .fill(model.pairing.open ? Theme.green : Color.secondary.opacity(0.4))
                    .frame(width: 8, height: 8)
                Text(windowCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if model.pairing.open {
                    Button("停止搜索") { Task { await model.closePairingWindow() } }
                        .controlSize(.small)
                } else {
                    Button("开始搜索") { Task { await model.openPairingWindow() } }
                        .controlSize(.small)
                }
            }

            Divider()

            if model.pairingCandidates.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: model.pairing.open ? "antenna.radiowaves.left.and.right" : "wifi.slash")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(.secondary)
                    Text(model.pairing.open ? "等待灯环出现…" : "打开窗口后开始搜索附近灯环。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 130)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(model.pairingCandidates) { candidate in
                            candidateRow(candidate)
                            if candidate.id != model.pairingCandidates.last?.id {
                                Divider()
                            }
                        }
                    }
                }
            }

            if let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Theme.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(width: 440, height: 400)
        .task {
            if !model.pairing.open {
                await model.openPairingWindow()
            }
        }
    }

    private func candidateRow(_ candidate: PairingCandidate) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(candidate.id)
                    .font(.callout.monospaced())
                Text("\(candidate.pixels) × WS2812B · \(shapeName(candidate.shape)) · \(candidate.ip)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if pendingID == candidate.id {
                ProgressView().controlSize(.small)
            }
            Button("配对") {
                pendingID = candidate.id
                Task {
                    let failure = await model.pair(
                        candidate,
                        name: L10n.ringDefaultName(candidate.id)
                    )
                    pendingID = nil
                    if let failure { error = failure }
                }
            }
            .disabled(pendingID != nil)
        }
        .padding(.vertical, 8)
    }

    private func shapeName(_ shape: String) -> String {
        LedTopology(rawValue: shape) == .strip ? L10n.topologyName(.strip) : L10n.topologyName(.ring)
    }
}

// MARK: - Rename

struct RingRenameSheet: View {
    let ring: RingStatus
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String

    init(ring: RingStatus, onSave: @escaping (String) -> Void) {
        self.ring = ring
        self.onSave = onSave
        _name = State(initialValue: ring.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("重命名灯环")
                .font(.headline)
            TextField("灯环名称", text: $name)
                .textFieldStyle(.roundedBorder)
                .frame(width: 260)
            HStack {
                Spacer(minLength: 8)
                Button("取消") { dismiss() }
                Button("保存") {
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { onSave(trimmed) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
    }
}
