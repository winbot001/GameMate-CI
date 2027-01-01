import SwiftUI
import UIKit

/// 有火山实时语音凭证就走端到端实时通话，否则退回原来的识别 + DeepSeek + 朗读。
struct VoiceCallView: View {
    @State private var useLegacy = !VolcanoConfig.isConfigured
    @State private var work = VoiceCallWork(context: AppRouter.shared.callContext)

    var body: some View {
        if useLegacy {
            LegacyVoiceCallView(work: work)
        } else {
            VolcanoCallView(work: work) {
                useLegacy = true
            }
        }
    }
}

/// 免提通话：听 → 发送 → 等它说完 → 接着听，循环到你挂断。
/// 说完一句话自动提交；它说话时点一下光球可以打断。
struct LegacyVoiceCallView: View {
    let work: VoiceCallWork
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(AssistantViewModel.self) private var model
    @Environment(SettingsStore.self) private var settings
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary

    @State private var recognizer = SpeechRecognizer()
    @State private var speaker = SpeechSpeaker()
    @State private var phase: Phase = .listening
    @State private var lastUser = ""
    @State private var lastReply = ""
    @State private var loop: Task<Void, Never>?
    @State private var showCaptions = true

    private enum Phase: Equatable {
        case listening, thinking, speaking, ended
    }

    private var palette: VoicePalette { VoicePalette(colorScheme) }

    var body: some View {
        ZStack {
            VoiceAuraBackground()

            VStack(spacing: 0) {
                VoiceTopBar(title: "鲸", subtitle: "语音通话") {
                    hangUp()
                }

                orb
                    .padding(.top, 8)

                statusView
                    .padding(.top, 16)

                captions

                if let pending = model.pendingAction {
                    pendingCard(pending)
                        .padding(.top, 12)
                }

                controls

                Text("轻点波形可以打断")
                    .font(.gmMeta)
                    .foregroundStyle(palette.faint)
                    .padding(.top, 18)
                    .padding(.bottom, 4)
            }
            .padding(.horizontal, 24)
            .padding(.top, 3)
        }
        .task {
            // 通话期间别让屏幕自己睡过去，否则麦克风会被系统收走
            UIApplication.shared.isIdleTimerDisabled = true
            // 通话里停顿 1.4 秒就收尾，比文字语音输入的 2.5 秒更跟手
            recognizer.silenceInterval = 1.4
            recognizer.waitForCallFinal = true
            await startListening()
        }
        .onChange(of: speaker.isSpeaking) { _, speaking in
            if speaking, phase == .thinking {
                phase = .speaking
            }
        }
        .onChange(of: recognizer.isRecording) { _, recording in
            guard !recording, phase == .listening else { return }
            Task { @MainActor in
                // 火山已配置时等最终结果；失败/超时用 Apple 当场文字，不阻塞下一轮。
                let text = await recognizer.finalTranscript()
                guard phase == .listening else { return }
                if text.isEmpty {
                    if recognizer.errorMessage == nil {
                        try? await Task.sleep(nanoseconds: 500_000_000)
                        if phase == .listening { await startListening() }
                    }
                } else {
                    lastUser = text
                    send(text, final: recognizer.hasConfirmedFinal)
                }
            }
        }
        .onDisappear {
            phase = .ended
            UIApplication.shared.isIdleTimerDisabled = false
            loop?.cancel()
            speaker.stop()
            recognizer.stop()
        }
    }

    // MARK: - 实时音频波形（振幅绑定麦克风 RMS 电平，不再有圆球）

    private var orb: some View {
        GeometryReader { geo in
            // 240–350pt 级别的大舞台：外圈峰值仍完全落在可用宽度内，水平/垂直严格居中
            let side = max(160, min(geo.size.width - 24, 340, geo.size.height))
            LiveAudioWaveformView(
                level: recognizer.level,
                db: recognizer.inputDB,
                isActive: recognizer.isRecording,
                isSpeaking: phase == .speaking,
                pitch: recognizer.pitch,
                bands: recognizer.bands
            )
            .frame(width: side, height: side)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
            .contentShape(Rectangle())
            .onTapGesture(perform: tapOrb)
            .accessibilityElement()
            .accessibilityLabel(orbLabel)
            .accessibilityAddTraits(.isButton)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 状态与字幕

    private var statusView: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                if phase == .listening, recognizer.errorMessage == nil {
                    Circle()
                        .fill(GlassSoft.accent)
                        .frame(width: 6, height: 6)
                        .shadow(color: GlassSoft.accent.opacity(0.8), radius: 5)
                }

                Text(statusLine)
                    .font(.gmCardTitle)
                    .foregroundStyle(recognizer.errorMessage == nil ? palette.secondary : .orange)
                    .multilineTextAlignment(.center)
            }

            if recognizer.errorMessage != nil {
                // 按错误类型给对应动作：权限 → 去设置 / 网络超时 → 重试 / 服务端 → 稍后再试。
                // 不再对所有错误都推「去系统设置开麦克风」。
                HStack(spacing: 14) {
                    switch recognizer.errorRecovery {
                    case .openSettings:
                        Button("去系统设置") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                        .font(.gmCompactControl.weight(.semibold))
                        .foregroundStyle(Theme.accentText)

                    case .retry:
                        Button("再试一次") {
                            Task { await startListening() }
                        }
                        .font(.gmCompactControl.weight(.semibold))
                        .foregroundStyle(Theme.accentText)

                    default:
                        Button("先歇一下") {
                            recognizer.errorMessage = nil
                            recognizer.errorRecovery = .none
                        }
                        .font(.gmCompactControl.weight(.semibold))
                        .foregroundStyle(palette.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var captions: some View {
        if showCaptions {
            VStack(spacing: 9) {
                if !lastUser.isEmpty {
                    Text("你：\(lastUser)")
                        .font(.gmMeta)
                        .foregroundStyle(palette.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }

                if !displayedReply.isEmpty {
                    Text(displayedReply)
                        .font(.gmCardTitle)
                        .foregroundStyle(palette.primary.opacity(0.92))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                }
            }
            .frame(maxWidth: 340)
            .padding(.top, 26)
        }
    }

    private func pendingCard(_ pending: AssistantViewModel.PendingAction) -> some View {
        let tint = pending.destructive ? Theme.coral : Theme.accent

        return VStack(alignment: .leading, spacing: 10) {
            Text(pending.destructive ? (pending.step == 2 ? "最后确认" : "删除确认") : "需要确认")
                .font(.gmMicroBadge)
                .foregroundStyle(tint)

            Text(pending.prompt)
                .font(.gmBody)
                .foregroundStyle(palette.primary)
                .multilineTextAlignment(.leading)

            HStack(spacing: 20) {
                Button("取消") {
                    model.confirmPendingAction(false)
                }
                .foregroundStyle(palette.secondary)

                Button(pending.destructive ? (pending.step == 2 ? "确认删除" : "继续") : "允许") {
                    model.confirmPendingAction(true)
                }
                .foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(Capsule().fill(tint))
            }
            .font(.gmCardTitle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(palette.glass)
        )
    }

    // MARK: - 控制

    private var controls: some View {
        HStack(alignment: .top, spacing: 30) {
            VoiceCircleControl(
                icon: phase == .listening ? "waveform" : "waveform.slash",
                title: phase == .listening ? "说完了" : "打断"
            ) {
                tapOrb()
            }

            VoiceCircleControl(
                icon: showCaptions ? "captions.bubble.fill" : "captions.bubble",
                title: "字幕"
            ) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showCaptions.toggle()
                }
            }

            VoiceCircleControl(
                icon: "waveform.slash",
                title: "结束",
                size: 64,
                fill: GlassSoft.up,
                iconColor: Theme.onColorCard
            ) {
                hangUp()
            }
        }
        .padding(.top, 6)
    }

    // MARK: - 文案

    private var statusLine: String {
        if let error = recognizer.errorMessage, phase == .listening {
            return error
        }
        switch phase {
        case .listening: return "正在聆听"
        case .thinking: return "鲸在想…"
        case .speaking: return "鲸正在说"
        case .ended: return "通话结束"
        }
    }

    private var displayedReply: String {
        let streaming = model.streamingText.trimmingCharacters(in: .whitespacesAndNewlines)
        return streaming.isEmpty ? lastReply : streaming
    }

    private var orbLabel: String {
        switch phase {
        case .listening: return "正在听，点一下把这句话发出去"
        case .speaking: return "它在说话，点一下打断"
        default: return "等待中"
        }
    }

    // MARK: - 逻辑

    private func tapOrb() {
        switch phase {
        case .listening:
            recognizer.stop()
        case .speaking:
            loop?.cancel()
            speaker.stop()
            Task { await startListening() }
        case .thinking:
            loop?.cancel()
            speaker.stop()
            Task { await startListening() }
        case .ended:
            break
        }
    }

    private func startListening() async {
        guard phase != .ended else { return }
        phase = .listening
        await recognizer.start()
    }

    private func send(_ text: String, final: Bool) {
        phase = .thinking
        loop?.cancel()
        let local = work.receive(text, final: final, todos: todos, diary: diary)
        loop = Task { @MainActor in
            guard !Task.isCancelled else { return }
            if let local {
                lastReply = local
                speaker.speak(local)
            } else {
                await model.send(
                    text,
                    settings: settings,
                    todos: todos,
                    diary: diary,
                    speakReply: true,
                    speaker: speaker,
                    voiceCall: true,
                    askContext: work.context
                )
                guard !Task.isCancelled else { return }
                lastReply = model.messages.last?.text ?? ""
            }
            phase = .speaking
            await waitForSpeech()
            guard !Task.isCancelled else { return }
            await startListening()
        }
    }

    private func waitForSpeech() async {
        var waited: Double = 0
        while speaker.isSpeaking && waited < 60 {
            try? await Task.sleep(nanoseconds: 300_000_000)
            waited += 0.3
        }
    }

    private func hangUp() {
        UIApplication.shared.isIdleTimerDisabled = false
        phase = .ended
        loop?.cancel()
        speaker.stop()
        recognizer.stop()
        work.finish()
        dismiss()
    }
}
