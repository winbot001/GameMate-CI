import SwiftUI
import UIKit
import Foundation

/// 全站常驻 Dock：
/// - 轻点输入区：打开全屏对话；右侧独立入口查看上下文建议。
/// - 按住：进入录音态，松手把识别结果直接发给现有 Ask 对话管线。
///
/// 位置固定在三个一级页面底部同一处，滚动不移动。
/// 实时通话仍保留在今天页头、Ask 层头和建议面板里，不在这里抢手势。
struct SpotlightAIDock: View {
    @State private var router = AppRouter.shared
    @Environment(TodoStore.self) private var todos
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var recognizer = SpeechRecognizer()
    @State private var showSuggestions = ScreenshotMode.openDockSuggestions
    @State private var pressTask: Task<Void, Never>?
    @State private var voiceActive = false
    @State private var demoRecording = ScreenshotMode.pushToTalkDemo
    @State private var note: String?
    @State private var noteTask: Task<Void, Never>?
    @State private var resolvingVoice = false
    @State private var afterSuggestions: (() -> Void)?
    @Environment(\.scenePhase) private var scenePhase
    @State private var dragX: CGFloat = 0
    @State private var cancelZoneFired = false
    @State private var cancelPointFired = false
    @State private var dockScale: CGFloat = 1

    private var suggestions: [DockSuggestion] {
        DockSuggestions.items(
            tab: router.tab,
            context: currentContext(),
            todos: todos.active
        )
    }

    private var isRecording: Bool {
        voiceActive || recognizer.isRecording || demoRecording
    }

    private var isCancelling: Bool {
        -dragX >= GMotion.voiceCancelPoint
    }

    private var cancelHint: String? {
        if isCancelling { return "松开取消" }
        if -dragX >= GMotion.voiceCancelZone { return "继续左滑取消" }
        return nil
    }

    var body: some View {
        HStack(spacing: 0) {
            dockSurface
            Button {
                showSuggestions = true
            } label: {
                Image(systemName: "sparkles")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.accentText)
                    .frame(width: 48, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("查看提问建议")
            .disabled(isRecording || resolvingVoice)
        }
        .background(Theme.surface, in: Capsule())
        .overlay(alignment: .bottom) {
            if isRecording {
                recordingCard.offset(y: -54)
            } else if let note {
                Text(note)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
                    .offset(y: -54)
            }
        }
        .sheet(isPresented: $showSuggestions, onDismiss: {
            afterSuggestions?()
            afterSuggestions = nil
        }) {
            ScrollView { suggestionsPanel }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .onChange(of: router.tab) { _, _ in cancelPress() }
        .onChange(of: router.askPresented) { _, presented in
            if presented { cancelPress() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { cancelPress() }
        }
        .onDisappear { cancelPress() }
    }

    private func cancelPress() {
        showSuggestions = false
        pressTask?.cancel()
        pressTask = nil
        if isRecording { endVoice(cancelled: true) }
        resetVoiceDrag()
    }

    private var dockSurface: some View {
        HStack(spacing: Space.s) {
            CompactAudioBarsView(
                level: demoRecording ? 0.72 : recognizer.level,
                isActive: isRecording
            )
            .frame(width: 28, height: 20)
            Text(isRecording ? "松手发送" : resolvingVoice ? "识别中…" : "问鲸，或按住说话")
                .font(.body)
                .foregroundStyle(isRecording ? Theme.textPrimary : Theme.secondaryText)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, Space.l)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .scaleEffect(reduceMotion ? 1 : dockScale)
        .gesture(pressGesture)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(resolvingVoice ? "正在识别" : "问鲸")
        .accessibilityHint("打开对话，可以打字或语音输入")
        .accessibilityAction { openAsk() }
    }

    /// 轻点直达键盘，持续按压启动语音。
    /// 按住后滑开 80pt 进取消区（一次 light），越过 130pt（一次 rigid）；
    /// 全程可以反向滑回，松手立即结束识别，不等动画。
    private var pressGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard !resolvingVoice else { return }
                dragX = value.translation.width

                if isRecording {
                    updateCancelHaptics()
                    return
                }

                // 一开始就明显横滑：取消长按，不抢轻点/滚动
                if abs(value.translation.width) >= 8 || abs(value.translation.height) >= 8 {
                    pressTask?.cancel()
                    pressTask = nil
                    return
                }

                guard pressTask == nil else { return }
                pressTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: UInt64(GMotion.pressToTalkDelay * 1_000_000_000))
                    guard !Task.isCancelled else { return }
                    beginVoice()
                }
            }
            .onEnded { value in
                guard !resolvingVoice else { return }
                let wasRecording = isRecording
                pressTask?.cancel()
                pressTask = nil

                if wasRecording {
                    let cancelled = -dragX >= GMotion.voiceCancelPoint
                    endVoice(cancelled: cancelled)
                } else if abs(value.translation.width) < 8 && abs(value.translation.height) < 8 {
                    openAsk()
                }
                resetVoiceDrag()
            }
    }

    private func updateCancelHaptics() {
        let distance = max(0, -dragX)
        if distance >= GMotion.voiceCancelZone {
            if !cancelZoneFired {
                cancelZoneFired = true
                GMHaptic.light()
            }
        } else {
            cancelZoneFired = false
        }

        if distance >= GMotion.voiceCancelPoint {
            if !cancelPointFired {
                cancelPointFired = true
                GMHaptic.rigid()
            }
        } else {
            cancelPointFired = false
        }
    }

    private func resetVoiceDrag() {
        dragX = 0
        cancelZoneFired = false
        cancelPointFired = false
        GMotion.run(GMotion.quick, reduceMotion: reduceMotion) { dockScale = 1 }
    }

    // MARK: - 建议面板

    private var suggestionsPanel: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: 6) {
                Circle()
                    .fill(Theme.accent)
                    .frame(width: 5, height: 5)
                Text(contextLabel)
                    .font(.gmMicroBadge)
                    .foregroundStyle(Theme.tertiaryText)

                Spacer(minLength: 0)

                Button {
                    withAnimation(.easeOut(duration: 0.16)) { showSuggestions = false }
                } label: {
                    Image(systemName: "xmark")
                        .font(.gmIcon(10, weight: .bold))
                        .foregroundStyle(Theme.tertiaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("收起建议")
            }

            ForEach(suggestions) { suggestion in
                Button {
                    Haptics.selection()
                    afterSuggestions = { run(suggestion) }
                    showSuggestions = false
                } label: {
                    HStack(spacing: Space.s) {
                        Image(systemName: suggestion.icon)
                            .font(.gmIcon(12, weight: .semibold))
                            .foregroundStyle(Theme.accentText)
                            .frame(width: 18)

                        Text(suggestion.title)
                            .font(.gmCompactControl.weight(.medium))
                                .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                        Spacer(minLength: 0)

                        Image(systemName: "chevron.right")
                            .font(.gmIcon(10, weight: .semibold))
                            .foregroundStyle(Theme.tertiaryText)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .background {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Theme.surface2)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: Space.m) {
                Button("键盘输入") {
                    afterSuggestions = { openAsk() }
                    showSuggestions = false
                }
                .font(.gmCompactControl.weight(.medium))
                .foregroundStyle(Theme.accentText)
                .buttonStyle(.plain)

                Spacer(minLength: 0)

                if AssistantViewModel.currentAPIKey != nil || VolcanoConfig.isConfigured {
                    Button("实时通话") {
                        Haptics.selection()
                        afterSuggestions = { router.requestCall() }
                        showSuggestions = false
                    }
                    .font(.gmCompactControl.weight(.medium))
                    .foregroundStyle(Theme.secondaryText)
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Space.l)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    // MARK: - 录音态

    private var recordingCard: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Circle()
                    .fill(Theme.coral)
                    .frame(width: 7, height: 7)

                Text(cancelHint ?? (demoRecording || recognizer.transcript.isEmpty ? "正在听，松手发送" : recognizer.transcript))
                    .font(.gmBody)
                    .foregroundStyle(isCancelling ? Theme.destructiveText : Theme.textPrimary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            CompactAudioBarsView(
                level: demoRecording ? 0.72 : recognizer.level,
                isActive: true
            )
            .frame(width: 132, height: 26)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            // 录音态也是浮层：不透明卡面，保证「正在听」和波形在任意画布上都清楚
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.surface)
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Theme.line, lineWidth: GlassSoft.hairline)
                }
                .shadow(color: GlassSoft.softShadow, radius: 6, x: 0, y: 2)
                .shadow(color: GlassSoft.outerShadow, radius: 16, x: 0, y: 6)
        }
        .padding(.horizontal, Space.l)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在录音，松手发送")
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    // MARK: - 动作

    private func beginVoice() {
        guard !isRecording else { return }
        showSuggestions = false
        note = nil
        GMotion.run(GMotion.quick, reduceMotion: reduceMotion) { dockScale = 1.015 }

        if ScreenshotMode.pushToTalkDemo {
            demoRecording = true
            return
        }

        voiceActive = true
        let session = SpeechRecognizer()
        recognizer = session
        pressTask = Task { @MainActor in
            guard !Task.isCancelled, voiceActive else { return }
            await session.start()
            if let error = session.errorMessage, !Task.isCancelled {
                showNote(error)
            }
        }
    }

    private func endVoice(cancelled: Bool) {
        if demoRecording {
            demoRecording = false
            return
        }

        voiceActive = false

        if cancelled {
            recognizer.stop()
            showNote("已取消")
            return
        }

        resolvingVoice = true
        let origin = router.tab
        Task { @MainActor in
            defer { resolvingVoice = false }
            let text = await recognizer.stopAndFinalize()
            guard scenePhase == .active, router.tab == origin, !router.askPresented else { return }
            if !text.isEmpty {
                Haptics.success()
                ConversationRouter.open(.dockSuggestion(prompt: text, autoSend: true, context: currentContext()))
            } else if let error = recognizer.errorMessage {
                Haptics.attention()
                showNote(error)
            } else {
                showNote("没听到内容，再说一次")
            }

            if let notice = recognizer.consumeNotice(), recognizer.errorMessage == nil {
                showNote(notice)
            }
        }
    }

    private func showNote(_ text: String) {
        noteTask?.cancel()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { note = text }
        noteTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { note = nil }
        }
    }

    private func openAsk() {
        Haptics.selection()
        showSuggestions = false
        router.focusAskInput = true
        ConversationRouter.open(.dockTap(context: currentContext()))
    }

    /// 建议点击统一走注册表 + 分发器；文案沿用面板上已渲染好的 prompt。
    private func run(_ suggestion: DockSuggestion) {
        let result = ActionDispatcher.dispatch(
            id: suggestion.actionID,
            parameters: ActionParameters(["prompt": suggestion.prompt]),
            context: actionContext
        )
        guard case .openPage(.ask(let prompt, let autoSend)) = result else { return }
        ConversationRouter.open(.dockSuggestion(prompt: prompt, autoSend: autoSend, context: currentContext()))
    }

    private var actionContext: ActionContext {
        let context = currentContext()
        return ActionContext(
            tab: router.tab,
            todoTitle: context.todoTitle,
            itemTitle: context.itemTitle,
            pageDetail: context.pageDetail,
            origin: .dock
        )
    }

    // MARK: - 上下文

    private var contextLabel: String {
        switch router.tab {
        case .home:
            return "实时上下文 · 今天"
        case .discover:
            if let item = currentContext().itemTitle, !item.isEmpty {
                return "实时上下文 · \(shorten(item))"
            }
            return "实时上下文 · 探索"
        case .notes:
            return "实时上下文 · 足迹"
        }
    }

    /// 当前页面的 Live Context：页面 + 页面细分 + 正在看的条目 / 待办。
    /// 只读取现有 `AskContext`，不新造上下文体系。
    private func currentContext() -> AskContext {
        var context = router.askContext
        if context.tab != router.tab.title {
            context = AskContext(tab: router.tab.title)
        }

        switch router.tab {
        case .home:
            if context.pageDetail == nil { context.pageDetail = "今天" }
            if context.todoTitle == nil, let next = todos.todayItems.first {
                context.todoTitle = next.title
            }
        case .discover:
            if context.pageDetail == nil { context.pageDetail = "资讯" }
        case .notes:
            if context.pageDetail == nil { context.pageDetail = "足迹" }
        }

        return context
    }

    private func shorten(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > 14 ? String(trimmed.prefix(14)) + "…" : trimmed
    }
}
