import SwiftUI

/// 实时语音通话的内容层：页签和弹窗共用，只负责展示，不负责启动/停止服务。
struct RealtimeCallScreen: View {
    let service: VolcanoRealtimeService
    let work: VoiceCallWork
    var onEnd: () -> Void
    var onFallback: (() -> Void)? = nil
    var showsStart = false
    var onStart: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(AssistantViewModel.self) private var assistant
    @Environment(SettingsStore.self) private var settings
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @State private var speaker = SpeechSpeaker()
    @State private var undo = VoiceUndo.shared
    @State private var showCaptions = true

    var body: some View {
        ZStack {
            background

            VStack(spacing: 0) {
                topBar

                orb
                    .padding(.top, 8)

                statusView
                    .padding(.top, 12)

                captions

                if service.canRetryCommand {
                    retryCommandChip
                        .padding(.top, 10)
                }

                if undo.hasPending {
                    undoChip
                        .padding(.top, 8)
                }

                if isIdle {
                    startButton
                        .padding(.top, 20)
                }

                if case .failed(let message) = service.phase {
                    failureCard(message)
                        .padding(.bottom, 12)
                }

                // 实时语音里也可能触发破坏性操作：确认卡必须能在通话页点到
                if let pending = assistant.pendingAction {
                    destroyConfirmCard(pending)
                        .padding(.bottom, 12)
                }

                if !isIdle {
                    if case .ended = service.phase {
                        Button("重新开始") {
                            Task { await service.start() }
                        }
                        .font(.gmCardTitle)
                        .foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(GlassSoft.selectionGradient))
                        .buttonStyle(.plain)
                        .padding(.bottom, 10)
                    }

                    controls
                }

                Text(isIdle ? "点开始，然后直接说话" : "轻点波形可以打断")
                    .font(.gmMeta)
                    .foregroundStyle(faintText)
                    .padding(.top, 18)
                    .padding(.bottom, 4)
            }
            .padding(.horizontal, 24)
            .padding(.top, 3)
        }
        .task { @MainActor in
            // 语音里的指令走本地工具链，再用火山音色把结果念出来
            service.onVoiceQuery = { text, context in
                await assistant.send(
                    text,
                    settings: settings,
                    todos: todos,
                    diary: diary,
                    speakReply: false,
                    speaker: speaker,
                    voiceCall: true,
                    voiceContext: context,
                    askContext: work.context
                )
            }
        }
    }

    private var isIdle: Bool {
        guard showsStart else { return false }
        if case .idle = service.phase { return true }
        if case .ended = service.phase { return true }
        return false
    }

    private var startButton: some View {
        Button {
            onStart?()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "waveform")
                    .font(.gmIcon(18, weight: .semibold))
                Text("开始对话")
                    .font(.gmCardTitle)
            }
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 28)
            .padding(.vertical, 13)
            .background(Capsule().fill(GlassSoft.selectionGradient))
            .shadow(color: Theme.accent.opacity(0.08), radius: 10, x: 0, y: 4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("开始实时对话")
    }

    // MARK: - 背景

    private var isDark: Bool { colorScheme == .dark }
    private var primaryText: Color { GlassSoft.text }
    private var secondaryText: Color { GlassSoft.text2Color(colorScheme) }
    private var faintText: Color { primaryText.opacity(0.30) }
    private var glassFill: Color { GlassSoft.voiceGlassColor(colorScheme) }
    private var glassStroke: Color { GlassSoft.voiceStrokeColor(colorScheme) }

    private var background: some View {
        ZStack {
            GlassSoft.base
            RadialGradient(
                colors: [
                    GlassSoft.deepBlue.opacity(isDark ? 0.70 : 0.20),
                    .clear
                ],
                center: .topLeading,
                startRadius: 0,
                endRadius: 520
            )
            RadialGradient(
                colors: [
                    GlassSoft.accent2.opacity(isDark ? 0.65 : 0.18),
                    .clear
                ],
                center: .bottomTrailing,
                startRadius: 0,
                endRadius: 480
            )
        }
        .ignoresSafeArea()
    }

    // MARK: - 顶部

    private var topBar: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("鲸")
                    .font(.gmPageTitle)
                    .foregroundStyle(primaryText)
                Text("实时对话")
                    .font(.gmCompactControl)
                    .foregroundStyle(secondaryText)
            }

            Spacer()
        }
    }

    // MARK: - 实时音频波形（macOS 声学监视器风格，不再有圆球）

    private var orb: some View {
        GeometryReader { geo in
            // 主舞台：直径 close to min(屏宽-24, 340)，水平/垂直都居中，峰值不裁切
            let side = max(160, min(geo.size.width - 24, 340, geo.size.height))
            LiveAudioWaveformView(
                level: service.activeAudioLevel,
                db: service.db,
                isActive: service.isActive,
                isSpeaking: service.isSpeaking,
                pitch: service.pitch,
                bands: service.bands
            )
            .frame(width: side, height: side)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
            .contentShape(Rectangle())
            .onTapGesture {
                if service.isSpeaking {
                    service.interrupt()
                }
            }
            .accessibilityElement()
            .accessibilityLabel(orbLabel)
            .accessibilityAddTraits(.isButton)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 字幕

    @ViewBuilder
    private var captions: some View {
        if showCaptions {
            VStack(spacing: 9) {
                if !service.transcript.isEmpty {
                    Text("你：\(service.transcript)")
                        .font(.gmMeta)
                        .foregroundStyle(secondaryText)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }

                if !service.replyText.isEmpty {
                    Text(service.replyText)
                        .font(.gmCardTitle)
                        .foregroundStyle(primaryText.opacity(0.92))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                }
            }
            .frame(maxWidth: 340)
            .padding(.top, 26)
            .animation(.easeOut(duration: 0.2), value: service.replyText)
        }
    }

    private var undoChip: some View {
        Button {
            if let message = undo.undo(todos: todos, diary: diary) {
                service.say(message)
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.gmIcon(10, weight: .semibold))
                Text("撤销上一步")
                    .font(.gmMeta.weight(.medium))
            }
            .foregroundStyle(secondaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(glassFill))
            .overlay(Capsule().strokeBorder(glassStroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("撤销刚刚执行的操作")
    }

    private var retryCommandChip: some View {
        Button {
            service.retryLastAsCommand()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.clockwise")
                    .font(.gmIcon(10, weight: .semibold))
                Text("没执行？交给 App 再试一次")
                    .font(.gmMeta.weight(.medium))
            }
            .foregroundStyle(secondaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(glassFill))
            .overlay(Capsule().strokeBorder(glassStroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("让 App 重新执行刚才那句")
    }

    private var statusView: some View {
        HStack(spacing: 8) {
            if case .listening = service.phase, !service.isMuted {
                Circle()
                    .fill(GlassSoft.accent2)
                    .frame(width: 6, height: 6)
                    .shadow(color: GlassSoft.accent2.opacity(0.8), radius: 5)
            }

            Text(statusLine)
                .font(.gmCardTitle)
                .foregroundStyle(statusColor)
                .multilineTextAlignment(.center)
        }
    }

    // MARK: - 失败

    private func failureCard(_ message: String) -> some View {
        VStack(spacing: 10) {
            Text(message)
                .font(.gmBody)
                .foregroundStyle(Theme.warning)
                .multilineTextAlignment(.center)

            HStack(spacing: 22) {
                Button("重试") {
                    Task { await service.start() }
                }
                .foregroundStyle(primaryText)

                if let onFallback {
                    Button("改用普通通话") {
                        onFallback()
                    }
                    .foregroundStyle(secondaryText)
                }
            }
            .font(.gmCardTitle)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(glassFill)
        )
    }

    // MARK: - 破坏性操作确认

    private func destroyConfirmCard(_ pending: AssistantViewModel.PendingAction) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(pending.destructive ? (pending.step == 2 ? "最后确认" : "删除确认") : "需要确认")
                .font(.gmMicroBadge)
                .foregroundStyle(Theme.destructiveText)

            Text(pending.prompt)
                .font(.gmBody)
                .foregroundStyle(primaryText)
                .multilineTextAlignment(.leading)

            HStack(spacing: 20) {
                Button("取消") {
                    assistant.confirmPendingAction(false)
                }
                .foregroundStyle(secondaryText)

                Button(pending.destructive ? (pending.step == 2 ? "确认删除" : "继续") : "允许") {
                    assistant.confirmPendingAction(true)
                }
                .foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 18)
                .padding(.vertical, 7)
                .background(Capsule().fill(pending.destructive ? AnyShapeStyle(Theme.coral) : AnyShapeStyle(GlassSoft.selectionGradient)))
            }
            .font(.gmCompactControl.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(glassFill)
        )
    }

    // MARK: - 底部控制

    private var controls: some View {
        HStack(alignment: .top, spacing: 30) {
            circleControl(
                icon: service.isMuted ? "waveform.slash" : "waveform",
                title: service.isMuted ? "已静音" : "静音"
            ) {
                service.toggleMute()
            }

            circleControl(
                icon: showCaptions ? "captions.bubble.fill" : "captions.bubble",
                title: "字幕"
            ) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showCaptions.toggle()
                }
            }

            VStack(spacing: 7) {
                Button(action: onEnd) {
                    Image(systemName: "waveform.slash")
                        .font(.gmIcon(22, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 64, height: 64)
                        .background(Circle().fill(GlassSoft.up))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("结束通话")

                Text("结束")
                    .font(.gmMeta)
                    .foregroundStyle(secondaryText)
            }
        }
        .padding(.top, 6)
    }

    private func circleControl(
        icon: String,
        title: String,
        action: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 7) {
            Button(action: action) {
                Image(systemName: icon)
                    .font(.gmIcon(20, weight: .semibold))
                    .foregroundStyle(primaryText)
                    .frame(width: 54, height: 54)
                    .background(Circle().fill(glassFill))
                    .overlay(
                        Circle().strokeBorder(glassStroke, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)

            Text(title)
                .font(.gmMeta)
                .foregroundStyle(secondaryText)
        }
    }

    // MARK: - 状态

    private var statusLine: String {
        if isIdle { return "准备好了就开始" }
        if service.isMuted, case .listening = service.phase {
            return "已静音，点麦克风恢复"
        }
        switch service.phase {
        case .idle: return "准备中…"
        case .connecting: return "连接中…"
        case .listening: return "正在聆听"
        case .thinking: return "鲸在想…"
        case .speaking: return "鲸正在说"
        case .ended: return "通话结束"
        case .failed(_): return "连接失败"
        }
    }

    private var statusColor: Color {
        if case .failed(_) = service.phase { return .orange }
        return primaryText.opacity(0.65)
    }

    private var orbLabel: String {
        switch service.phase {
        case .listening: return "正在听"
        case .speaking: return "鲸在说话，点一下打断"
        default: return "等待中"
        }
    }
}

/// 弹窗形态的实时通话：进入即连接，退出即挂断。
struct VolcanoCallView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AssistantViewModel.self) private var assistant
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @State private var service = VolcanoRealtimeService()

    let work: VoiceCallWork
    let onFallback: () -> Void

    var body: some View {
        RealtimeCallScreen(
            service: service,
            work: work,
            onEnd: {
                service.stop()
                work.finish()
                dismiss()
            },
            onFallback: onFallback
        )
        .task {
            service.onFinalVoiceWork = { [work, todos, diary] text in
                work.receive(text, final: true, todos: todos, diary: diary)
            }
            // 建立会话前注入事实上下文：实时快照 + 记忆画像 + 最近话题（不注入性格与话术）
            service.liveContext = VoiceLiveContext.build(
                liveSnapshot: AssistantContext.snapshot(todos: todos, diary: diary, ask: work.context),
                memory: AssistantMemory.promptContext(),
                recentTopics: assistant.recentTopics(limit: 3, workTopic: work.context.workTopic)
            )
            await service.start()
        }
        .onDisappear {
            service.stop()
            service.onFinalVoiceWork = nil
            service.onVoiceQuery = nil
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                service.stop()
                dismiss()
            }
        }
    }
}
