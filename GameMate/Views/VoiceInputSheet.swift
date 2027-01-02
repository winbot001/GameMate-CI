import SwiftUI
import UIKit

/// 语音输入弹窗：和实时通话共用深色/浅色光晕样式。
struct VoiceInputSheet: View {
    var hint: String = "说点什么"
    let onResult: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var recognizer = SpeechRecognizer()
    @State private var hasStarted = false
    @State private var delivered = false
    @State private var cancelled = false

    private var palette: VoicePalette { VoicePalette(colorScheme) }

    private var transcript: String {
        recognizer.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var needsPermission: Bool {
        guard let error = recognizer.errorMessage else { return false }
        return error.contains("权限")
    }

    private var statusText: String {
        if let error = recognizer.errorMessage { return error }
        if recognizer.isFinalizing { return "正在整理文字" }
        if recognizer.isRecording {
            return transcript.isEmpty ? "正在聆听" : "说完会自动结束"
        }
        return transcript.isEmpty ? "没听到内容，再说一次" : "已停止"
    }

    var body: some View {
        ZStack {
            VoiceAuraBackground()

            VStack(spacing: 0) {
                VoiceTopBar(title: "鲸", subtitle: "语音输入") {
                    cancelled = true
                    recognizer.stop()
                    dismiss()
                }

                Text(hint)
                    .font(.gmMeta)
                    .foregroundStyle(palette.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 14)

                LiveAudioWaveformView(
                    level: recognizer.level,
                    db: recognizer.inputDB,
                    isActive: recognizer.isRecording,
                    pitch: recognizer.pitch,
                    bands: recognizer.bands
                )
                .frame(maxWidth: .infinity)
                .frame(height: 120)
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
                .onTapGesture { finishNow() }
                .accessibilityElement()
                .accessibilityLabel(recognizer.isRecording ? "正在听，点一下结束" : "点一下开始说话")
                .accessibilityAddTraits(.isButton)
                .padding(.top, 22)

                Text(statusText)
                    .font(.gmCardTitle)
                    .foregroundStyle(recognizer.errorMessage == nil ? palette.secondary : .orange)
                    .multilineTextAlignment(.center)
                    .padding(.top, 20)

                ScrollView {
                    Text(transcript.isEmpty ? "试着说一句话" : transcript)
                        .font(.gmCardTitle)
                        .foregroundStyle(transcript.isEmpty ? palette.faint : palette.primary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 8)
                        .animation(.easeOut(duration: 0.15), value: transcript)
                }
                .frame(maxHeight: 92)
                .scrollIndicators(.hidden)
                .padding(.top, 16)

                Spacer(minLength: 16)

                bottomBar
                    .padding(.bottom, 18)
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
        }
        .presentationDetents([.height(540)])
        .presentationCornerRadius(GlassSoft.rSheet)
        .presentationDragIndicator(.visible)
        .sensoryFeedback(.success, trigger: delivered)
        .task {
            guard !hasStarted else { return }
            hasStarted = true
            await recognizer.start()
        }
        .onChange(of: recognizer.isRecording) { _, recording in
            guard hasStarted, !recording else { return }
            Task { @MainActor in
                deliver(await recognizer.finalTranscript())
            }
        }
        .onDisappear {
            cancelled = true
            recognizer.stop()
        }
    }

    @ViewBuilder
    private var bottomBar: some View {
        HStack(spacing: 12) {
            Button("取消") {
                cancelled = true
                recognizer.stop()
                dismiss()
            }
            .font(.gmCardTitle)
            .foregroundStyle(palette.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Capsule().fill(palette.glass))
            .buttonStyle(.plain)

            if needsPermission {
                Button("去设置开启") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .font(.gmCardTitle)
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Capsule().fill(GlassSoft.selectionGradient))
                .buttonStyle(.plain)
            } else if !recognizer.isRecording && transcript.isEmpty {
                Button("重说") {
                    Task { await recognizer.start() }
                }
                .font(.gmCardTitle)
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Capsule().fill(GlassSoft.selectionGradient))
                .buttonStyle(.plain)
            } else {
                Button(recognizer.isRecording ? "说完了" : "用这段文字") {
                    finishNow()
                }
                .font(.gmCardTitle)
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Capsule().fill(GlassSoft.selectionGradient))
                .buttonStyle(.plain)
                .disabled(transcript.isEmpty)
                .opacity(transcript.isEmpty ? 0.5 : 1)
            }
        }
    }

    /// 轻点光球或点「说完了」：立刻收尾并把文字交回去
    private func finishNow() {
        if recognizer.isRecording {
            recognizer.stop()
        }
        Task { @MainActor in
            deliver(await recognizer.finalTranscript())
        }
    }

    private func deliver(_ text: String) {
        guard !delivered, !cancelled, !text.isEmpty else { return }
        delivered = true
        onResult(text)
        dismiss()
    }
}
