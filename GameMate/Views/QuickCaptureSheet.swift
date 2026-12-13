import SwiftUI

/// 两步完成的轻记录：点 chip → 写一句 → 记下。
/// 走现有 DiaryStore 与 4 秒收据，不新造存储。
struct QuickCaptureSheet: View {
    enum Kind: String, Identifiable {
        case note
        case win

        var id: String { rawValue }

        var title: String {
            switch self {
            case .note: return "记一笔"
            case .win: return "记下一个小胜"
            }
        }

        var placeholder: String {
            switch self {
            case .note: return "现在想记下什么？"
            case .win: return "今天做成了什么？"
            }
        }

        var prefix: String {
            switch self {
            case .note: return ""
            case .win: return "小胜："
            }
        }
    }

    let kind: Kind

    @Environment(DiaryStore.self) private var diary
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var showVoice = false
    @FocusState private var focused: Bool

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Space.m) {
                TextField(kind.placeholder, text: $text, axis: .vertical)
                    .font(.gmBody)
                    .lineLimit(3...6)
                    .focused($focused)
                    .padding(Space.m)
                    .background {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Theme.surface2)
                    }

                HStack(spacing: Space.m) {
                    Button {
                        showVoice = true
                    } label: {
                        Label("语音输入", systemImage: "waveform")
                            .font(.gmCompactControl)
                            .foregroundStyle(Theme.accentText)
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 0)
                }

                Spacer(minLength: 0)
            }
            .padding(Space.l)
            .background(AppBackground())
            .navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("记下") { save() }
                        .fontWeight(.semibold)
                        .disabled(trimmed.isEmpty)
                }
            }
            .sheet(isPresented: $showVoice) {
                VoiceInputSheet(hint: "说完写进这次记录") { spoken in
                    text += (text.isEmpty ? "" : "\n") + spoken
                }
            }
            .task {
                // 等 sheet 动画稳定再拉起键盘，避免第一帧焦点抢不到
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                focused = true
            }
        }
        .presentationDetents([.medium])
        .presentationCornerRadius(GlassSoft.rSheet)
    }

    private func save() {
        guard !trimmed.isEmpty else { return }
        var entry = DiaryEntry()
        entry.text = kind.prefix + trimmed
        diary.add(entry)
        MemoryExtractor.afterDiary(entry)

        ActionReceiptStore.shared.record(
            action: "diary.write",
            target: entry.title,
            summary: kind == .win ? "记下一个小胜" : "记了一笔",
            payload: .removeDiary(entry.id)
        )
        Haptics.success()
        dismiss()
    }
}