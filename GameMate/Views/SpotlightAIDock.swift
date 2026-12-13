import SwiftUI
import UIKit
import Foundation

/// 全站常驻 Dock：
/// - 轻点：展开 3 条基于当前页面 / Live Context 的建议；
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
    @State private var experience = ExperienceStore.shared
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
        Group {
            if experience.isTodayClosed() {
                QuietDockDot {
                    openAsk()
                }
                .transition(.scale(scale: 0.2).combined(with: .opacity))
            } else {
                dockSurface
                    .overlay(alignment: .bottom) {
                        if isRecording {
                            recordingCard
                                .offset(y: -58)
                        } else if showSuggestions {
                            suggestionsPanel
                                .offset(y: -58)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if let note, !isRecording {
                            Text(note)
                                .font(.gmMeta)
                                .foregroundStyle(Theme.secondaryText)
                                .lineLimit(1)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .glassPill()
                                .offset(y: -58)
                                .transition(.opacity)
                        }
                    }
                    .onChange(of: router.tab) { _, _ in
                        showSuggestions = false
                    }
                    .onChange(of: router.askPresented) { _, presented in
                        if presented { showSuggestions = false }
                    }
            }
        }
        .animation(reduceMotion ? nil : GMotion.large, value: experience.isTodayClosed())
    }

    // MARK: - Dock 本体

    private var dockSurface: some View {
        HStack(spacing: 10) {
            Text("⌘")
                .font(.gmMicroBadge)
                .foregroundStyle(Theme.secondaryText)
                .frame(width: 24, height: 24)
                .background {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(GlassSoft.surface2Color(scheme))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(GlassSoft.lineColor(scheme), lineWidth: GlassSoft.hairline)
                        }
                }

            Image(systemName: "sparkles")
                .font(.gmIcon(13, weight: .semibold))
                .foregroundStyle(Theme.accentText)
                .symbolRenderingMode(.hierarchical)

            Text(isRecording ? "正在听 · 松手发送" : "问鲸，或按住说话")
                .font(.gmControl)
                .foregroundStyle(isRecording ? Theme.textPrimary : Theme.secondaryText)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            CompactAudioBarsView(
                level: demoRecording ? 0.72 : recognizer.level,
                isActive: isRecording
            )
            .frame(width: 26, height: 18)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background {
                Capsule()
                    .fill(GlassSoft.surface2Color(scheme))
                    .overlay {
                        Capsule().strokeBorder(GlassSoft.lineColor(scheme), lineWidth: GlassSoft.hairline)
                    }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: GlassSoft.rDock, style: .continuous)
                // 常驻 Dock 不再叠第二层实时毛玻璃：底部已经有 TabBar 的 Material，
                // 两层相邻模糊是常驻 GPU 合成负载的大头；这里用玻璃色保持观感。
                .fill(GlassSoft.glassFillColor(scheme, strong: true))
                .overlay {
                    RoundedRectangle(cornerRadius: GlassSoft.rDock, style: .continuous)
                        .strokeBorder(GlassSoft.glassBorderColor(scheme), lineWidth: GlassSoft.hairline)
                }
                .shadow(color: GlassSoft.softShadow, radius: 4, x: 0, y: 1)
                .shadow(color: GlassSoft.outerShadow, radius: 10, x: 0, y: 4)
        }
        .scaleEffect(dockScale)
        .animation(reduceMotion ? nil : GMotion.quick, value: dockScale)
        .padding(.horizontal, Space.l)
        .contentShape(RoundedRectangle(cornerRadius: GlassSoft.rDock, style: .continuous))
        .gesture(pressGesture)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("鲸 Dock")
        .accessibilityHint("轻点展开建议，按住说话，松手发送")
        .accessibilityAction(named: "展开建议") {
            withAnimation(.easeOut(duration: 0.16)) { showSuggestions = true }
        }
        .accessibilityAction(named: "键盘输入") {
            openAsk()
        }
    }

    /// 一次按压只有两种结果：不到 150ms = 轻点（建议），超过 = 按住说话。
    /// 按住后滑开 80pt 进取消区（一次 light），越过 130pt（一次 rigid）；
    /// 全程可以反向滑回，松手立即结束识别，不等动画。
    private var pressGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                dragX = value.translation.width

                if isRecording {
                    updateCancelHaptics()
                    return
                }

                // 一开始就明显横滑：取消长按，不抢轻点/滚动
                if abs(value.translation.width) >= 8 {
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
                let wasRecording = isRecording
                pressTask?.cancel()
                pressTask = nil

                if wasRecording {
                    let cancelled = -dragX >= GMotion.voiceCancelPoint
                    endVoice(cancelled: cancelled)
                } else if abs(value.translation.width) < 8 {
                    GMotion.run(GMotion.quick, reduceMotion: reduceMotion) {
                        showSuggestions.toggle()
                    }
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
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("收起建议")
            }

            ForEach(suggestions) { suggestion in
                Button {
                    Haptics.selection()
                    showSuggestions = false
                    run(suggestion)
                } label: {
                    HStack(spacing: Space.s) {
                        Image(systemName: suggestion.icon)
                            .font(.gmIcon(12, weight: .semibold))
                            .foregroundStyle(Theme.accentText)
                            .frame(width: 18)

                        Text(suggestion.title)
                            .font(.gmCompactControl.weight(.medium))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)

                        Spacer(minLength: 0)

                        Image(systemName: "chevron.right")
                            .font(.gmIcon(10, weight: .semibold))
                            .foregroundStyle(Theme.tertiaryText)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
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
                    openAsk()
                }
                .font(.gmCompactControl.weight(.medium))
                .foregroundStyle(Theme.accentText)
                .buttonStyle(.plain)

                Spacer(minLength: 0)

                if AssistantViewModel.currentAPIKey != nil || VolcanoConfig.isConfigured {
                    Button("实时通话") {
                        Haptics.selection()
                        showSuggestions = false
                        router.requestCall()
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
        .background {
            // 建议面板是浮层但内容较多：用不透明卡面盖住下面的画布，避免文字互相穿透
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Theme.surface)
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Theme.line, lineWidth: GlassSoft.hairline)
                }
                .shadow(color: GlassSoft.softShadow, radius: 6, x: 0, y: 2)
                .shadow(color: GlassSoft.outerShadow, radius: 16, x: 0, y: 6)
        }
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
        Task { await recognizer.start() }
    }

    private func endVoice(cancelled: Bool) {
        if demoRecording {
            demoRecording = false
            return
        }

        let text = recognizer.stop().trimmingCharacters(in: .whitespacesAndNewlines)
        voiceActive = false

        if cancelled {
            showNote("已取消")
            return
        }

        if !text.isEmpty {
            Haptics.success()
            ConversationRouter.open(.dockSuggestion(prompt: text, autoSend: true, context: currentContext()))
        } else if let error = recognizer.errorMessage {
            Haptics.attention()
            showNote(error)
        } else {
            showNote("没听到内容，再说一次")
        }
    }

    private func showNote(_ text: String) {
        noteTask?.cancel()
        withAnimation(.easeOut(duration: 0.15)) { note = text }
        noteTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.15)) { note = nil }
        }
    }

    private func openAsk() {
        Haptics.selection()
        showSuggestions = false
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