import SwiftUI
import UIKit
import Combine
import PhotosUI

struct AssistantView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary

    @Environment(AssistantViewModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    /// 用户 / 助手气泡按当前外观显式取色，避免窗口 override 与动态色解析不一致
    @Environment(\.colorScheme) private var colorScheme
    @State private var bridge = CommandBridge.shared
    @State private var router = AppRouter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showCall = false
    @State private var transcriptWidth: CGFloat = 320
    private var input: String {
        get { model.draft.text }
        nonmutating set { model.draft.text = newValue }
    }
    @State private var inputFocused = false
    /// 发送中的同步标记：回车连按两次也只发一条
    private var isSending: Bool { model.isSending }
    /// 用户是不是正停在最新一条附近；回前台时据此决定要不要跳底
    @State private var isNearBottom = true
    /// 流式输出时给滚动降温，避免每个 delta 都触发一次滚动动画
    @State private var lastStreamScrollAt = Date.distantPast
    @State private var scrollProxy: ScrollViewProxy?
    @State private var showClearConfirm = false
    @State private var sheet: AssistantSheet?
    @State private var speaker = SpeechSpeaker()
    @State private var hasKey = false
    /// 当前激活的模型提供商名，设置里切了要同步到未配置提示
    @State private var providerTitle = AIChatConfig.current.provider.title
    /// 删除后给四秒撤销机会，比二次确认轻
    @State private var undoItem: UndoItem?
    /// 待发送附件（相册 / 拍照 / 文件都汇到这里）
    private var composer: AttachmentComposer { model.draft.attachments }
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showAlbumPicker = false
    @State private var showCameraPicker = false
    @State private var showFileImporter = false
    @State private var previewAttachment: ChatAttachment?
    /// 「+」面板点了哪个附件入口：等面板关掉再弹对应的系统选择器
    @State private var pendingComposeIntent: ComposeIntent?
    /// 剪贴板链接轻胶囊：只在探测到「像网页链接」时浮出来，探测阶段不读内容
    @State private var clipboard = ClipboardLinkDetector()
    /// 长按段落 →「针对这段追问」时挂在这里的引用原文
    private var quotedSnippet: String? {
        get { model.draft.quote }
        nonmutating set { model.draft.quote = newValue }
    }
    /// 分享扩展送进来但没读到内容时的一句实话
    @State private var shareNotice: String?
    /// Phase 3.5 深度任务：App 级单例，进度板 / 交付卡都读它
    @State private var deepTasks = DeepTaskCenter.shared
    /// 全屏深度任务流程
    @State private var showDeepTask = false
    /// 从输入框带进深度任务的目标
    @State private var deepTaskSeed = ""
    /// 深度任务历史
    @State private var showDeepTaskHistory = false
    /// 「+」面板里点了深度任务：等面板关掉再present全屏页
    @State private var pendingDeepTask = false
    /// 正在换模型重答的那条消息：按钮转圈，同一条不会重复点
    private var regeneratingMessageID: UUID? { model.regeneratingMessageID }
    /// Phase 4 云端引擎：配对信息与云端重任务轨迹
    @State private var cloudConfig = CloudBridgeConfig.shared
    @State private var cloudTasks = CloudDeepTaskCenter.shared
    @State private var cloudBriefingSync = CloudBriefingSync.shared
    /// 云端失败自动回退本地时的一句实话（几秒后自己消失）
    @State private var cloudNotice: String?
    @State private var cloudNoticeTask: Task<Void, Never>?
    /// Ask 全屏页容器高度不足时收掉大插画
    private let compact: Bool
    private let showsCloseButton: Bool
    private let standalonePage: Bool
    private let onClose: (() -> Void)?

    init(
        compact: Bool = false,
        showsCloseButton: Bool = false,
        standalonePage: Bool = false,
        onClose: (() -> Void)? = nil
    ) {
        self.compact = compact
        self.showsCloseButton = showsCloseButton
        self.standalonePage = standalonePage
        self.onClose = onClose
        // 截图用：直接展开快捷技能面板，正常启动不生效
        _sheet = State<AssistantSheet?>(initialValue: ScreenshotMode.openQuickSkills ? .skills : nil)
    }

    private enum ComposeIntent {
        case album
        case camera
        case files
    }

    private struct SelectedText: Identifiable {
        let id = UUID()
        let text: String
    }
    private enum AssistantSheet: Identifiable {
        case settings
        case text(SelectedText)
        case voice
        case background
        case history
        case skills
        case reading(ReadingLink)
        /// 长回答产物导出（长图 / Markdown / PDF）
        case export(ChatMessage)

        var id: String {
            switch self {
            case .settings: return "settings"
            case .text(let value): return "text-\(value.id)"
            case .voice: return "voice"
            case .background: return "background"
            case .history: return "history"
            case .skills: return "skills"
            case .reading(let link): return "reading-\(link.id)"
            case .export(let message): return "export-\(message.id.uuidString)"
            }
        }
    }


    private struct UndoItem: Identifiable {
        let id = UUID()
        let text: String
        let restore: () -> Void
    }

    /// CI 截图用的内存对话，仅启动参数开启，不读写真实会话。
    private var displayedMessages: [ChatMessage] {
        ScreenshotMode.seedChatDemo ? Self.chatDemoMessages : model.messages
    }

    private static let chatDemoMessages: [ChatMessage] = {
        let now = Date()
        return [
            ChatMessage(
                role: .user,
                text: "帮我安排今天下午，先处理重要的事，也要留一点时间休息。",
                date: now.addingTimeInterval(-1800)
            ),
            ChatMessage(
                role: .assistant,
                text: """
                可以，今天下午按“先难后易、每段之间留缓冲”来排。

                14:00–15:10 先把需要深度思考的收尾工作做完。这段时间关掉消息提醒，只保留一个明确交付物。
                15:10–15:25 起身走动、喝水，不切进新的信息流。
                15:25–16:10 集中处理电话、回复和零散待办，把耗时相近的事一次清完。
                16:10 以后只留轻量事项，并给晚上留出余地。
                """,
                date: now.addingTimeInterval(-1760),
                modelLabel: "DeepSeek"
            ),
            ChatMessage(
                role: .user,
                text: "如果临时插进来一件急事，怎么调整？先保住哪一段？",
                date: now.addingTimeInterval(-900)
            ),
            ChatMessage(
                role: .assistant,
                text: """
                先保住 14:00–15:10 的主体工作，把急事压缩成一次十五分钟的集中处理。

                一、先判断急事是否真的需要立刻由你完成。能转交就先转交，能约到固定时间就不要让它一直悬着。
                二、如果必须现在处理，把原计划往下顺延，不要把休息和缓冲一起删掉。连续硬塞会让后面的判断质量明显下降。
                三、处理完用一句话记下结果和下一步，再回到原来的任务。不要顺手打开新的聊天、邮件或资讯页面。

                这样一来，下午的顺序会变成：主体工作、短时救火、缓冲恢复、集中清尾。重要的事还在，节奏也没有被打乱。
                """,
                date: now.addingTimeInterval(-860),
                modelLabel: "DeepSeek"
            )
        ]
    }()

    private var canSend: Bool {
        (hasKey || (cloudChatAvailable && composer.isEmpty))
            && !composer.isProcessing
            && !isSending
            && !model.isThinking
            && (!input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !composer.readyItems.isEmpty)
    }

    /// 云端对话这条路现在能不能走（配对完成 + 顶栏选了云端）
    private var cloudChatAvailable: Bool {
        cloudConfig.isReady && cloudConfig.preferCloudForChat
    }

    /// 顶栏胶囊当前指向的引擎
    private var chatEngine: CloudEngineMode {
        cloudConfig.preferCloudForChat ? .cloud : .local
    }

    /// 云端失败回退本地时留一句实话，6 秒后自己淡出
    private func showCloudNotice(_ text: String) {
        cloudNoticeTask?.cancel()
        cloudNotice = text
        cloudNoticeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            cloudNotice = nil
        }
    }

    /// 顶栏副标题：在干活时显示当前步骤，闲下来显示上一轮查了几个来源
    private var statusLine: String {
        if model.isThinking {
            return model.toolNote ?? "正在想…"
        }

        let latest = displayedMessages.last(where: { $0.role == .assistant })
        let sources = latest.map { message in
            message.sourceLinkList.isEmpty ? message.sources.count : message.sourceLinkList.count
        } ?? 0
        if !hasKey && !cloudChatAvailable { return "待配置" }
        return sources > 0 ? "已查阅 \(sources) 个来源" : providerTitle
    }

    /// 快捷指令带来的问题：有 Key 直接问，没 Key 先放进输入框，别把用户的话弄丢
    private func consumePendingQuestion() {
        guard let command = bridge.pending else { return }

        switch command {
        case .ask(let text):
            bridge.pending = nil
            guard hasKey else {
                model.draft.append(text)
                return
            }
            send(text)

        case .focusInput:
            bridge.pending = nil
            if hasKey {
                inputFocused = true
            }

        case .addTodo, .addDiary:
            // 由 RootView 写进 store，这里不掺和
            break

        case .startCall:
            bridge.pending = nil
            startCall()
        }
    }

    private func startCall() {
        guard hasKey || VolcanoConfig.isConfigured else {
            sheet = .settings
            return
        }
        speaker.stop()
        inputFocused = false
        showCall = true
    }

    // MARK: - 附件入口（相册 / 拍照 / 文件）

    /// 「+」面板关掉后再弹系统选择器，避开「presenting while dismissing」
    private func runPendingComposeIntent() {
        guard let intent = pendingComposeIntent else { return }
        pendingComposeIntent = nil
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 180_000_000)
            switch intent {
            case .album:
                showAlbumPicker = true
            case .camera:
                openCamera()
            case .files:
                showFileImporter = true
            }
        }
    }

    /// 技能面板关掉之后的唯一出口：先处理深度任务，再处理相册 / 拍照 / 文件，
    /// 避免两个系统选择器同时抢着 present。
    private func finishSheetDismissal() {
        if pendingDeepTask {
            pendingDeepTask = false
            deepTaskSeed = input.trimmingCharacters(in: .whitespacesAndNewlines)
            showDeepTask = true
            return
        }
        runPendingComposeIntent()
    }

    /// 模拟器 / 无相机设备：给克制的人话提示，绝不崩
    private func openCamera() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            composer.lastError = "这台设备用不了相机，可以从相册选一张。"
            return
        }
        showCameraPicker = true
    }

    /// Ask 层从主页面唤起时带过来的问题：自动发还是先填进输入框
    private func consumeAskSeed() {
        guard let seed = router.pendingAskSeed else { return }
        router.pendingAskSeed = nil

        // 指定了会话就先续接；没指定就沿用当前会话。
        if let conversationID = seed.conversationID, conversationID != model.activeConversationID {
            model.switchTo(conversationID)
            guard model.activeConversationID == conversationID else {
                shareNotice = "无法切换到指定对话，请在历史中重新选择。"
                if let prompt = seed.prompt { model.draft.append(prompt) }
                return
            }
        }

        guard let prompt = seed.prompt?.trimmingCharacters(in: .whitespacesAndNewlines),
              !prompt.isEmpty else { return }

        if seed.autoSend, hasKey || cloudChatAvailable {
            send(prompt)
        } else {
            model.draft.append(prompt)
            inputFocused = true
        }
    }

    /// 小屏也留出气泡与右侧空白，别让长消息顶出屏幕
    private var bubbleMaxWidth: CGFloat {
        max(120, min(720, transcriptWidth) - Space.l * 2 - 16)
    }
    private var conversationMenu: some View {
        Menu {
            Button {
                sheet = .settings
            } label: {
                Label("设置", systemImage: "gearshape")
            }
            Divider()
            Button {
                deepTaskSeed = input.trimmingCharacters(in: .whitespacesAndNewlines)
                showDeepTask = true
            } label: {
                Label("深度任务", systemImage: "point.3.connected.trianglepath.dotted")
            }
            Button {
                showDeepTaskHistory = true
            } label: {
                Label("深度任务历史", systemImage: "tray.full")
            }
            Button {
                model.startNewConversation()
            } label: {
                Label("新对话", systemImage: "square.and.pencil")
            }
            .disabled(isSending || model.isThinking)
            if ProactiveBrief.isMutedToday() {
                Button {
                    ProactiveBrief.unmute()
                } label: {
                    Label("恢复今天的提醒", systemImage: "bell")
                }
            } else {
                Button {
                    ProactiveBrief.muteToday()
                } label: {
                    Label("今天别打扰", systemImage: "moon.zzz")
                }
            }
            Divider()
            ShareLink(item: exportText) {
                Label("导出对话", systemImage: "square.and.arrow.down")
            }
            .disabled(model.messages.isEmpty)
            Button {
                sheet = .background
            } label: {
                Label("更换聊天背景", systemImage: "photo.on.rectangle")
            }
            Button("清空对话", role: .destructive) {
                showClearConfirm = true
            }
            .disabled(model.messages.isEmpty || model.isThinking || isSending)
        } label: {
            Image(systemName: "ellipsis")
                .font(.gmIcon(20, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 46, height: 46)
                .softControl(in: Circle())
                .contentShape(Circle())
        }
        .accessibilityLabel("更多对话操作")
    }

    /// 顶部：名字和状态靠左，菜单靠右；下面是可点删的上下文 chips。
    private var chatHeader: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: Space.xs) {
                if showsCloseButton {
                    Button {
                        onClose?()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.gmIcon(17, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭鲸")
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("鲸")
                        .font(.system(.headline, design: .rounded))
                        .accessibilityAddTraits(.isHeader)
                    Text(statusLine)
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HeaderIconButton(systemName: "clock.arrow.circlepath") {
                    sheet = .history
                }
                .accessibilityLabel("对话历史")
                HeaderIconButton(systemName: "phone.fill") {
                    startCall()
                }
                .accessibilityLabel("和鲸实时通话")
                conversationMenu
            }

            contextChips

            // Phase 4：只有完成配对之后才出现「本地 / 云端」胶囊。
            // 未配对时整块不存在，顶栏和以前一模一样——零云端噪音。
            if cloudConfig.isReady {
                CloudEngineCapsule(mode: chatEngine, showsIcon: true) { mode in
                    cloudConfig.setPreferCloudForChat(mode == .cloud)
                    cloudNotice = nil
                }
                .padding(.top, 4)
            }

            if let cloudNotice {
                Text(cloudNotice)
                    .font(.gmMicroBadge)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
                    .transition(.opacity)
            }

            // 云端重任务正在跑：一条可点开的进度行（和本地深度任务是两条独立的轨道）
            if cloudConfig.isReady, let cloudActive = cloudTasks.active {
                Button {
                    showDeepTask = true
                } label: {
                    HStack(spacing: Space.s) {
                        Image(systemName: "cloud.fill")
                            .font(.gmIcon(10, weight: .semibold))
                            .foregroundStyle(Theme.accentText)
                        Text(cloudActive.progressText)
                            .font(.gmMicroBadge)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.gmIcon(9, weight: .semibold))
                            .foregroundStyle(Theme.tertiaryText)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("打开云端任务进度")
            }

            // 深度任务正在跑（或刚跑完）：顶部一条可点开的实时进度板
            if let active = deepTasks.active {
                DeepTaskProgressBoardView(record: active, compact: true) {
                    showDeepTask = true
                }
                .padding(.top, 4)
            }

            // 长对话自动压缩后，顶部留一条可展开的摘要条：用户随时能看见「它记住了什么」
            if let compaction = model.compaction {
                CompactionBanner(
                    messageCount: compaction.messageCount,
                    summary: compaction.summary
                ) {
                    model.resetCompaction()
                }
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, standalonePage ? 10 : 6)
        .frame(maxWidth: standalonePage ? .infinity : 760)
        .modifier(AssistantBarChrome(standalonePage: standalonePage, edge: .top))
    }

    /// 跨页上下文：当前页面 / 正在看的文章 / 选中的股票，点 × 就这次不带它
    @ViewBuilder
    private var contextChips: some View {
        let chips = router.askContext.chips
        if !chips.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.s) {
                    ForEach(chips) { chip in
                        HStack(spacing: 5) {
                            Image(systemName: chip.icon)
                                .font(.gmIcon(9, weight: .bold))
                            Text(chip.label)
                                .font(.gmCompactControl)
                                .lineLimit(1)
                            Button {
                                var next = router.askContext
                                next.removeChip(chip.id)
                                router.updateAskContext(next)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.gmIcon(8, weight: .bold))
                                .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("移除上下文 \(chip.label)")
                        }
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.clear.glassPill())
                    }

                    CardActionButton(title: "清空上下文", icon: "xmark.circle") {
                        router.updateAskContext(.empty)
                    }
                }
                .padding(.top, 4)
            }
            // 大字号下不裁切：给一个最小高度，让这一行随内容/AX 字号自己长高
            .frame(minHeight: 30)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("对话上下文")
        }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: Space.s) {
                        Color.clear
                            .frame(height: 0)
                            .id("tabTop")

                        if !hasKey && !cloudChatAvailable && !ScreenshotMode.seedChatDemo {
                            keyPrompt
                        } else if displayedMessages.isEmpty {
                            emptyHint
                        }

                        let messages = displayedMessages
                        ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                            if index == 0
                                || !Calendar.current.isDate(message.date, inSameDayAs: messages[index - 1].date) {
                                dayDivider(message.date)
                            }
                            messageRow(message)
                        }

                        if !model.steps.isEmpty {
                            stepsCard
                        }

                        if !model.streamingText.isEmpty {
                            streamingBubble
                        }

                        // 执行中：一行脉冲胶囊说明鲸此刻在查什么
                        if model.isThinking, !model.liveTraces.isEmpty {
                            ToolTraceLivePill(
                                traces: model.liveTraces,
                                sourceCount: SourceRegistry.items.count
                            )
                        }

                        if let note = model.toolNote, model.liveTraces.isEmpty {
                            toolNoteRow(note)
                        }

                        if model.isThinking && model.streamingText.isEmpty && model.liveTraces.isEmpty {
                            thinkingRow
                        }

                        // 深度任务跑完：成品交付卡直接留在对话里，随时能看报告 / 导出 / 收进资料库
                        if let active = deepTasks.active,
                           active.status == .completed,
                           active.report != nil {
                            DeepTaskReportCardView(record: active)
                                .padding(.top, Space.s)
                        }

                        Color.clear
                            .frame(height: 1)
                            .id("bottom")
                    }
                    .padding(.horizontal, Space.l)
                    .padding(.vertical, Space.m)
                    .frame(maxWidth: 720)
                }
                .background {
                    GeometryReader { geometry in
                        Color.clear.onChange(of: geometry.size.width, initial: true) { _, width in
                            transcriptWidth = width
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                // 不要在这里加全局点按手势：它会抢走文字长按拖选
                .trackNearBottom($isNearBottom)
                .onChange(of: model.messages.count) { _, _ in
                    // 新消息只有在用户本来就贴着底部，或自己刚发出去时才自动跳
                    if isNearBottom || model.messages.last?.role == .user {
                        scrollToBottom(proxy)
                    }
                }
                // 流式输出时如果用户已经往上翻，就别再把他拽回底部
                .onChange(of: model.isThinking) { _, _ in
                    if isNearBottom { scrollToBottom(proxy) }
                }
                .onChange(of: model.toolNote) { _, _ in
                    if isNearBottom { scrollToBottom(proxy) }
                }
                .onChange(of: model.streamingText) { _, _ in
                    guard isNearBottom else { return }
                    let now = Date()
                    guard now.timeIntervalSince(lastStreamScrollAt) > 0.15 else { return }
                    lastStreamScrollAt = now
                    // 流式增长时不做动画，避免 12.5Hz 的滚动动画互相叠加
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
                .onChange(of: model.activeConversationID) { _, _ in
                    undoItem = nil
                    inputFocused = false
                    Task {
                        try? await Task.sleep(nanoseconds: 80_000_000)
                        jumpToBottom(proxy)
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    // 回前台时只在本来就贴着底部的情况下跳，别把正在翻历史的用户拽走
                    if phase == .active, isNearBottom { jumpToBottom(proxy) }
                }
                .task {
                    scrollProxy = proxy
                    // 等布局稳定再跳：恢复的对话第一次显示时容易停在最上面
                    try? await Task.sleep(nanoseconds: 120_000_000)
                    jumpToBottom(proxy)
                }
            }
            .background(chatBackground)
            .environment(\.openURL, OpenURLAction { url in
                // 地图链接直接交给系统地图，别的走内置浏览器
                guard url.isReadableWebLink else { return .systemAction }
                if url.host?.lowercased() == "maps.apple.com" { return .systemAction }
                sheet = .reading(ReadingLink(url))
                return .handled
            })
            .safeAreaInset(edge: .top, spacing: 0) { chatHeader }
            .safeAreaInset(edge: .bottom, spacing: 0) { inputBar }
            .toolbar(.hidden, for: .navigationBar)
            .fullScreenCover(isPresented: $showCall) {
                VoiceCallView().interactiveDismissDisabled()
            }
            .onChange(of: router.callRequest) { _, _ in startCall() }
            .sheet(item: $sheet, onDismiss: { finishSheetDismissal() }) { route in
                switch route {
                case .settings:
                    SettingsView()
                case .text(let selection):
                    TextSelectionSheet(text: selection.text)
                case .voice:
                    VoiceInputSheet(hint: "说出你的问题，说完自动发送") { text in
                        send(text)
                    }
                case .background:
                    ChatBackgroundSheet()
                case .history:
                    ConversationListView(model: model)
                case .skills:
                    QuickSkillSheet(
                        onRequest: { request in
                            guard let prompt = request.normalizedPrompt else { return }
                            if request.autoSend {
                                send(prompt)
                            } else {
                                model.draft.append(prompt)
                                inputFocused = true
                            }
                        },
                        onAlbum: {
                            pendingComposeIntent = .album
                            sheet = nil
                        },
                        onCamera: {
                            pendingComposeIntent = .camera
                            sheet = nil
                        },
                        onFiles: {
                            pendingComposeIntent = .files
                            sheet = nil
                        },
                        onDeepTask: {
                            pendingDeepTask = true
                            sheet = nil
                        }
                    )
                case .reading(let link):
                    SafariView(url: link.url)
                        .ignoresSafeArea()
                case .export(let message):
                    AnswerExportSheet(document: exportDocument(for: message))
                }
            }
            // 相册：SwiftUI 原生 PhotosUI（iOS 17 起支持 isPresented 形式）
            .photosPicker(
                isPresented: $showAlbumPicker,
                selection: $photoItems,
                maxSelectionCount: max(1, AttachmentComposer.maxCount - composer.items.count),
                matching: .images
            )
            .onChange(of: photoItems) { _, items in
                guard !items.isEmpty else { return }
                let picked = items
                photoItems = []
                Task { @MainActor [composer] in await composer.addPhotos(picked) }
            }
            // 拍照：这里能弹出来就说明相机可用（入口已检查）
            .sheet(isPresented: $showCameraPicker) {
                CameraPicker { image in
                    showCameraPicker = false
                    guard let data = image.jpegData(compressionQuality: 0.9) else { return }
                    Task { @MainActor [composer] in
                        await composer.addPhotoData(data, fileName: "拍照.jpg")
                    }
                } onCancel: {
                    showCameraPicker = false
                }
                .ignoresSafeArea()
            }
            // 文件：文本 / Markdown / 代码 / JSON / CSV / PDF / 图片
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: AttachmentFileTypes.allowedContentTypes,
                allowsMultipleSelection: true
            ) { result in
                switch result {
                case .success(let urls):
                    Task { @MainActor [composer] in
                        for url in urls {
                            await composer.addFile(at: url)
                        }
                    }
                case .failure(let error):
                    if (error as? CocoaError)?.code != .userCancelled {
                        composer.lastError = "文件没选上，再试一次。"
                    }
                }
            }
            .fullScreenCover(item: $previewAttachment) { attachment in
                AttachmentFullScreenPreview(attachment: attachment)
            }
            // 深度任务：显式可选模式，普通聊天路径完全不经过它
            .fullScreenCover(isPresented: $showDeepTask) {
                DeepTaskFlowView(initialGoal: deepTaskSeed)
            }
            .sheet(isPresented: $showDeepTaskHistory) {
                DeepTaskHistoryView()
            }
        }
        .alert("清空对话？", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) {
                speaker.stop()
                model.clear()
            }
        } message: {
            Text("这段对话的所有消息会被删除，不能撤销。")
        }
        .task {
            hasKey = model.hasAPIKey || ScreenshotMode.seedChatDemo
            providerTitle = AIChatConfig.current.provider.title
            if router.focusAskInput {
                router.focusAskInput = false
                inputFocused = true
            }
            consumePendingQuestion()
            consumeAskSeed()
            // 分享扩展冷启动直接进来的：把载荷填进输入框（或直接发）
            consumeSharePayload()
            // 进页面先探一次剪贴板链接（不读内容）
            refreshClipboard()
            // CI 端到端测试用：带 -askAssistant 时自动问一句。
            // 用「最后一条不是同一句」判断，而不是 messages.isEmpty——
            // 对话会从磁盘恢复，用 isEmpty 会让第二次启动问不出去
            if hasKey,
               let question = AssistantViewModel.launchQuestion,
               model.messages.last?.text != question {
                send(question)
            }
        }
        .onChange(of: bridge.pending) { _, _ in
            consumePendingQuestion()
        }
        .onChange(of: router.pendingAskSeed) { _, _ in
            consumeAskSeed()
        }
        .onDisappear {
            // 确认卡在离开这个页面后就看不见了，别让这一轮一直挂在那儿
            if model.pendingAction != nil {
                model.confirmPendingAction(false)
            }
        }
        .onChange(of: sheet?.id) { _, id in
            if id == nil { hasKey = model.hasAPIKey }
        }
        .onReceive(NotificationCenter.default.publisher(for: .assistantKeyChanged)) { _ in
            hasKey = model.hasAPIKey
            providerTitle = AIChatConfig.current.provider.title
        }
        // 系统分享扩展：`gamemate://share…` 落地后自动填好提问
        .onChange(of: router.pendingSharePayload?.id) { _, _ in
            consumeSharePayload()
        }
        .onChange(of: router.pendingShareNotice) { _, _ in
            consumeSharePayload()
        }
        // Phase 4：`gamemate-cloud://pair…` 落地后，顶栏留一句配对结果
        .onChange(of: router.pendingCloudNotice) { _, notice in
            guard let notice else { return }
            showCloudNotice(notice)
            router.pendingCloudNotice = nil
        }
        // 回到前台 → 探测一次剪贴板链接（探测阶段不读内容，不弹粘贴横幅）
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            refreshClipboard()
            // Phase 4：回到前台把没跑完的云端任务接上，顺手拉一次云端简报。
            // 两条都是「配对了才会真的发请求」，而且失败静默——绝不打扰本地使用。
            guard cloudConfig.isReady else { return }
            Task { await cloudTasks.resumePending() }
            Task { await cloudBriefingSync.syncIfNeeded() }
        }
    }

    // MARK: - 背景

    private var chatBackground: some View {
        ChatBackgroundView()
    }

    // MARK: - 提示态

    private var keyPrompt: some View {
        VStack(spacing: Space.m) {
            Image(systemName: "key.horizontal.fill")
                .font(.gmIcon(26))
                .foregroundStyle(Theme.tertiaryText)
            Text("还没有配置 \(providerTitle) API Key")
                .font(.gmSection)
                .foregroundStyle(Theme.textPrimary)
            Text("去设置填入智谱 BigModel 或 DeepSeek Key 即可开始，免费模型也能直接聊")
                .font(.gmBody)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
            Button("去设置里填写") {
                sheet = .settings
            }
            .font(.gmControl)
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, Space.l)
            .padding(.vertical, Space.s)
            .background(Capsule().fill(GlassSoft.selectionGradient))
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.xl)
        .card()
    }

    private var emptyHint: some View {
        VStack(spacing: Space.l) {
            Button {
                speaker.stop()
                sheet = .voice
            } label: {
                ZStack {
                    Circle()
                        .fill(Theme.accentSoft)
                        .frame(width: 104, height: 104)
                    Circle()
                        .strokeBorder(Theme.accent.opacity(0.25), lineWidth: 1)
                        .frame(width: 124, height: 124)
                    Image(systemName: "waveform")
                        .font(.gmIcon(46, weight: .semibold))
                        .foregroundStyle(Theme.accentText)
                }
            }
            .buttonStyle(.plain)
            .disabled(!hasKey)
            .accessibilityLabel("点一下说话")

            VStack(spacing: 4) {
                Text(hasKey ? "点一下说话" : "先在设置里填 \(providerTitle) Key")
                    .font(.gmCompactPageTitle)
                    .foregroundStyle(Theme.textPrimary)
                Text(hasKey ? "也可以直接在下面打字" : "填好之后就能开口问了")
                    .font(.gmBody)
                    .foregroundStyle(Theme.secondaryText)
            }

            VStack(spacing: Space.s) {
                ForEach(hints, id: \.self) { hint in
                    Button {
                        send(hint)
                    } label: {
                        HStack(spacing: Space.s) {
                            Image(systemName: "bubble.left")
                                .font(.gmIcon(12))
                                .foregroundStyle(Theme.accentText)
                            Text(hint)
                                .font(.gmBody)
                                .foregroundStyle(Theme.secondaryText)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, Space.m)
                        .padding(.vertical, Space.s + 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background {
                            Color.clear
                                .softControl(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, Space.s)
        }
        .padding(.top, compact ? Space.s : Space.xl)
        .frame(maxWidth: .infinity)
    }

    private var hints: [String] {
        let city = settings.place.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let weather = city.isEmpty ? "今天天气怎么样？" : "今天\(city)天气怎么样？"
        return [
            weather,
            "我还有什么没做完的？",
            "回顾一下我这周写的日记",
            "帮我记一条待办：晚上八点打副本"
        ]
    }

    // MARK: - 消息气泡

    /// 一条消息 = 气泡 + 它自己带的卡片 + 时间。卡片从消息里读，不再问当前这一轮出现过什么
    private func messageRow(_ message: ChatMessage) -> some View {
        let isUser = message.role == .user
        // 每条消息只抽一次待办：正文解析是纯函数但别在 body 里跑两遍
        let todoItems: [ActionableTodo] = (isUser || message.isInterrupted == true)
            ? [ActionableTodo]()
            : todoCandidates(for: message)

        return VStack(alignment: isUser ? .trailing : .leading, spacing: Space.s) {
            // 过程卡贴在正文顶部：执行中是一行脉冲胶囊，完成后默认折叠
            if !isUser, message.hasProcessDetail {
                ToolTracePanel(
                    traces: message.toolTraceList,
                    sources: message.sourceLinkList,
                    reasoning: message.reasoningContent,
                    reasoningSeconds: message.reasoningSeconds ?? 0,
                    onOpen: { url in
                        sheet = .reading(ReadingLink(url))
                    }
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let trace = message.trace {
                traceRow(trace)
            }

            bubble(message)
                .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)

            // 断流：已保留的正文一字不清，底部给一行「继续生成」
            if !isUser, message.isInterrupted == true {
                InterruptedStatusBar(isBusy: model.isThinking || isSending) {
                    continueMessage(message)
                }
                .padding(.leading, 4)
            }

            if !isUser, !message.text.isEmpty {
                assistantActionRow(message)
            }

            // 回复里出现明确的任务清单：气泡底部给一张可折叠的「勾选入库」卡片
            if !todoItems.isEmpty {
                ActionableTodoCard(todos: todoItems) { picked in
                    commitTodos(picked, from: message)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !message.cards.isEmpty {
                VStack(spacing: Space.s) {
                    ForEach(Array(message.cards.enumerated()), id: \.offset) { _, card in
                        cardView(card)
                    }
                }
                .frame(maxWidth: 320, alignment: isUser ? .trailing : .leading)
                .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
            }

            if !message.places.isEmpty {
                PlaceCardView(places: message.places)
            }

            if !message.sources.isEmpty {
                sourceChips(message.sources)
            }

            HStack(spacing: Space.s) {
                // 气泡元信息：时间 + 这条是哪个模型生成的（换模型重答后会跟着变）
                Text(timeText(message.date))
                    .font(.gmMeta)
                    .foregroundStyle(isUser ? GlassSoft.bubbleUserMetaColor(colorScheme) : Theme.tertiaryText)

                if !isUser, let label = message.modelLabel {
                    Text("·")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                    Text(label)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                }

                if !isUser {
                    messageMenu(message)
                }
            }
            .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
        }
    }

    /// 助手回复底部的轻量操作栏：朗读 · 换模型重答 · 导出。
    /// 每个按钮的实际热区都 ≥ 44×44pt。
    private func assistantActionRow(_ message: ChatMessage) -> some View {
        HStack(spacing: 2) {
            Button {
                readAction(message.text)
            } label: {
                Label(readLabel(message.text), systemImage: readIcon(message.text))
                    .font(.gmCompactControl)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(readLabel(message.text))

            modelSwitchButton(message)

            Button {
                sheet = .export(message)
            } label: {
                Label("导出", systemImage: "square.and.arrow.up")
                    .font(.gmCompactControl)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("导出这条回答")

            // Phase 3：把这条回答收进本机资料库，之后能被 search_knowledge_base 检索引用。
            // 收完落 4 秒可撤销收据，误点能当场撤回。
            Button {
                keepAnswerInLibrary(message)
            } label: {
                Label("收进资料库", systemImage: "books.vertical")
                    .font(.gmCompactControl)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("把这条回答收进资料库")

            Spacer(minLength: 0)
        }
        .padding(.leading, 4)
    }

    /// 一条回答 → 资料库。标题取同一轮里的提问，正文一字不删，来源随文档一起留档。
    private func keepAnswerInLibrary(_ message: ChatMessage) {
        let document = exportDocument(for: message)
        guard !document.answer.isEmpty else {
            shareNotice = "这条回答还是空的，等它写完再收"
            return
        }
        Task { @MainActor in
            guard let outcome = await KnowledgeLibrary.shared.importChatAnswer(
                answer: document.answer,
                question: document.question,
                sources: document.sources
            ) else {
                shareNotice = KnowledgeLibrary.shared.lastError ?? "没能收进资料库，稍后再试"
                return
            }
            if !outcome.isNew {
                ActionReceiptStore.shared.record(
                    action: "knowledge.add",
                    target: outcome.document.title,
                    summary: outcome.receiptSummary,
                    undoable: false
                )
            }
            Haptics.success()
        }
    }

    /// 「用 DeepSeek 重答」/「用智谱重答」：另一家没 Key 时给一句温和的引导，不隐藏入口
    @ViewBuilder
    private func modelSwitchButton(_ message: ChatMessage) -> some View {
        let current = ModelSwitchTarget.provider(fromLabel: message.modelLabel)
            ?? AIChatConfig.current.provider
        let option = ModelSwitchTarget.option(current: current) { provider in
            AIChatConfig.apiKey(for: provider) != nil
        }
        // 目标模型看不了图时，含图提问禁用「换模型重答」，并在按钮下方说明原因。
        // 没配 Key 时按钮本来就只负责引导去设置，不拦截。
        let blockReason = option.hasKey
            ? ModelSwitchTarget.imageRegenerationBlockReason(
                userMessage: userMessage(before: message),
                config: AIChatConfig.config(for: option.provider)
            )
            : nil
        let isBusy = regeneratingMessageID == message.id

        VStack(alignment: .leading, spacing: 2) {
            Button {
                guard !model.isThinking, regeneratingMessageID == nil else { return }
                if option.hasKey {
                    regenerate(message, with: option.provider)
                } else {
                    sheet = .settings
                }
                Haptics.selection()
            } label: {
                HStack(spacing: 4) {
                    if isBusy {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.gmIcon(10, weight: .semibold))
                    }
                    Text(option.actionTitle)
                        .font(.gmCompactControl)
                        .lineLimit(1)
                }
                .foregroundStyle(option.hasKey && blockReason == nil ? Theme.accentText : Theme.tertiaryText)
                .padding(.horizontal, 8)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.isThinking || isBusy || blockReason != nil)
            .accessibilityLabel(option.actionTitle)
            .accessibilityHint(blockReason ?? (option.hasKey ? "" : option.missingKeyHint))

            if let blockReason {
                Text(blockReason)
                    .font(.gmMicroBadge)
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
            }
        }
    }

    /// 这条回答对应的用户提问：从当前消息往前找最近的一条 user。
    private func userMessage(before message: ChatMessage) -> ChatMessage? {
        guard let index = displayedMessages.firstIndex(where: { $0.id == message.id }) else { return nil }
        return displayedMessages[..<index].last(where: { $0.role == .user })
    }

    /// 这条回复里能抽出来的待办（抽不到就是空数组，卡片不出现）
    private func todoCandidates(for message: ChatMessage) -> [ActionableTodo] {
        guard !message.text.isEmpty else { return [] }
        return ActionableTodoExtractor.pendingItems(in: message.text)
    }

    /// 回答上方那行痕迹：让用户看见它做过什么
    private func traceRow(_ text: String) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(Theme.accentAlt)
                .frame(width: 5, height: 5)

            Text(text)
                .font(.gmMeta)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 聊天里不放头像：气泡直接贴边，一行能多放两三个字
    private func bubble(_ message: ChatMessage) -> some View {
        HStack(alignment: .top, spacing: 0) {
            if message.role == .assistant {
                bubbleBody(message)
                Spacer(minLength: 0)
            } else {
                Spacer(minLength: 16)
                bubbleBody(message)
            }
        }
    }

    /// 一条回复就是一个气泡：整段正文（含列表、代码块、表格、引用）一起排版。
    /// 以前按句拆成 1–4 个气泡逐条弹，用户拿到的是「……项目名，」这种半截信息。
    private func bubbleBody(_ message: ChatMessage) -> some View {
        let isUser = message.role == .user
        // `ChatBubblePresentation.segments` 依旧是「一条回复 = 一段」的唯一契约入口
        let segments = ChatBubblePresentation.segments(for: message.text)

        return VStack(alignment: isUser ? .trailing : .leading, spacing: 6) {
            // 附件在正文上方：图片缩略图（点开全屏）/ 文件胶囊 + 一行提取摘要
            if !message.attachmentList.isEmpty {
                ChatAttachmentBubble(attachments: message.attachmentList) { attachment in
                    previewAttachment = attachment
                }
                .frame(maxWidth: 246, alignment: isUser ? .trailing : .leading)
            }

            VStack(alignment: isUser ? .trailing : .leading, spacing: 8) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    MarkdownBubbleContent(
                        text: segment,
                        isUser: isUser,
                        colorScheme: colorScheme,
                        contentMaxWidth: bubbleMaxWidth - (Space.s + 4) * 2
                    ) { snippet in
                        startQuote(snippet)
                    }
                }
            }
            .padding(.horizontal, Space.s + 4)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isUser
                        ? AnyShapeStyle(GlassSoft.bubbleUserFillColor(colorScheme))
                        : AnyShapeStyle(Theme.bubbleIncoming))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isUser ? GlassSoft.bubbleUserStrokeColor(colorScheme) : Theme.stroke,
                        lineWidth: GlassSoft.hairline
                    )
            )
        }
    }

    private func messageMenu(_ message: ChatMessage) -> some View {
        Menu {
            ShareLink(item: message.text) {
                Label("分享", systemImage: "square.and.arrow.up")
            }
            Button {
                sheet = .text(SelectedText(text: message.text))
            } label: {
                Label("选择文本", systemImage: "text.cursor")
            }
            Button {
                UIPasteboard.general.string = message.text
            } label: {
                Label("复制全文", systemImage: "doc.on.doc")
            }
            Button {
                readAction(message.text)
            } label: {
                Label(readLabel(message.text), systemImage: readIcon(message.text))
            }
            Divider()
            Button {
                saveMessageToDiary(message)
            } label: {
                Label("记到日记", systemImage: "book.closed")
            }
            Button {
                saveMessageAsTodo(message)
            } label: {
                Label("存为待办", systemImage: "checklist")
            }
            Divider()
            Button(role: .destructive) {
                deleteWithUndo(message)
            } label: {
                Label("删除", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.gmIcon(12, weight: .semibold))
                .foregroundStyle(Theme.tertiaryText)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("回答操作")
    }

    /// 一次要做三件以上时，把步骤摊开：做一件划掉一件
    private var stepsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(model.steps) { step in
                HStack(spacing: Space.s) {
                    Image(systemName: step.done ? "checkmark.circle.fill" : "circle")
                        .font(.gmIcon(13))
                        .foregroundStyle(step.done ? Theme.accentText : Theme.tertiaryText)

                    Text(step.title)
                        .font(.gmMeta)
                        .foregroundStyle(step.done ? Theme.secondaryText : Theme.textPrimary)

                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(corner: 14, padding: 0)
    }

    private var streamingBubble: some View {
        HStack(alignment: .top, spacing: 0) {
            // 流式阶段不解析链接：最终消息由 UITextView 的 dataDetectorTypes 负责，
            // 这里只做纯文本渲染，避免每 80ms 对整个增长中的文本做一次 URL 扫描。
            Text(model.streamingText + "▍")
                .font(.gmBody)
                .lineSpacing(2)
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, Space.s + 4)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Theme.bubbleIncoming)
                )
            Spacer(minLength: 48)
        }
    }

    private func toolNoteRow(_ note: String) -> some View {
        HStack(spacing: Space.xs) {
            ProgressView()
                .controlSize(.mini)
                .tint(Theme.tertiaryText)
            Text(note)
                .font(.gmMeta)
                .foregroundStyle(Theme.tertiaryText)
        }
        .frame(maxWidth: .infinity)
    }

    private var thinkingRow: some View {
        HStack(spacing: Space.xs) {
            ProgressView()
                .controlSize(.mini)
                .tint(Theme.accentAlt)
            Text("正在思考…")
                .font(.gmMeta)
                .foregroundStyle(Theme.tertiaryText)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 输入条

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    private static let exportFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    private var exportText: String {
        model.messages.map { message in
            let who = message.role == .user ? "我" : "鲸"
            return "[\(Self.exportFormatter.string(from: message.date))] \(who)：\(message.text)"
        }
        .joined(separator: "\n\n")
    }

    private func dayDivider(_ date: Date) -> some View {
        Text("\(dayText(date)) \(timeText(date))")
            .font(.gmMeta)
            .foregroundStyle(Theme.tertiaryText)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
    }

    private func dayText(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "今天" }
        if calendar.isDateInYesterday(date) { return "昨天" }
        return Self.dayFormatter.string(from: date)
    }

    /// 来源折叠成一个入口：点开才看到具体网页，避免一排链接占地方、误触
    private func sourceChips(_ sources: [ChatSource]) -> some View {
        Menu {
            ForEach(sources) { source in
                Button {
                    sheet = .reading(ReadingLink(source.url))
                } label: {
                    Text(source.title.isEmpty ? chipTitle(source) : source.title)
                        .lineLimit(1)
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "link")
                    .font(.gmIcon(9, weight: .semibold))
                Text(sources.count == 1 ? "引用 1 个来源" : "引用 \(sources.count) 个来源")
                    .font(.gmMeta.weight(.medium))
                Image(systemName: "chevron.down")
                    .font(.gmIcon(8, weight: .semibold))
            }
            .foregroundStyle(Theme.secondaryText)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.clear.glassPill())
        }
        .accessibilityLabel("引用来源")
    }

    private func chipTitle(_ source: ChatSource) -> String {
        let title = source.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty, title.count <= 12 { return title }

        let host = (source.url.host ?? "").replacingOccurrences(of: "www.", with: "")
        return host.isEmpty ? "来源" : host
    }

    @ViewBuilder
    private func cardView(_ card: ChatCard) -> some View {
        switch card {
        case .stock(let stock):
            StockCardView(card: stock)
        case .todo(let todo):
            TodoCardView(card: todo)
        case .diary(let diary):
            DiaryCardView(card: diary)
        case .weather(let weather):
            WeatherCardView(card: weather)
        case .news(let news):
            NewsCardView(card: news)
        case .ranking(let ranking):
            RankingCardView(card: ranking)
        case .github(let github):
            GitHubCardView(card: github)
        case .music(let music):
            MusicCardChatView(card: music)
        case .place(let place):
            PlaceSummaryCardView(card: place)
        case .plan(let plan):
            PlanCardView(card: plan)
        }
    }

    /// 破坏性写操作要连点两次：第一次说明删什么，第二次才真的删。
    private func confirmationCard(_ pending: AssistantViewModel.PendingAction) -> some View {
        let tint = pending.destructive ? Theme.coral : Theme.accent

        return VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .top, spacing: Space.s) {
                Image(systemName: pending.destructive ? "exclamationmark.triangle.fill" : "hand.raised.fill")
                    .font(.gmIcon(13))
                    .foregroundStyle(tint)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 3) {
                    Text(pending.destructive ? (pending.step == 2 ? "最后确认" : "删除确认") : "需要确认")
                        .font(.gmMicroBadge)
                        .foregroundStyle(tint)

                    Text(pending.prompt)
                        .font(.gmBody)
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: Space.s) {
                Spacer(minLength: 0)

                Button("取消") {
                    model.confirmPendingAction(false)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button(pending.destructive ? (pending.step == 2 ? "确认删除" : "继续") : "允许") {
                    model.confirmPendingAction(true)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .tint(tint)
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(corner: 14, padding: 0)
        .padding(.horizontal, Space.s)
        .padding(.top, Space.s)
    }

    private var inputBar: some View {
        VStack(spacing: 0) {
            transcriptTools
            // 分享扩展没读到内容时的一句实话，可手动关掉
            if let shareNotice {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Text(shareNotice)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("知道了") { self.shareNotice = nil }
                        .font(.gmCompactControl.weight(.semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .padding(.horizontal, Space.l)
                .padding(.top, 6)
            }

            // 引用片段：长按某一段 →「针对这段追问」后挂在这里
            if let quotedSnippet {
                QuoteChip(preview: QuoteReference.cardPreview(quotedSnippet)) {
                    withAnimation(.easeOut(duration: 0.18)) { self.quotedSnippet = nil }
                }
                .padding(.horizontal, Space.l)
                .padding(.top, 6)
            }

            // 刚复制的链接：探测阶段不读内容，点胶囊才读，点「×」就不再提
            if clipboard.isCapsuleVisible && !inputFocused && model.pendingAction == nil {
                ClipboardLinkCapsule(
                    title: "解读刚复制的链接？",
                    onTap: { acceptClipboardLink() },
                    onClose: {
                        withAnimation(.easeOut(duration: 0.18)) { clipboard.dismiss() }
                    }
                )
                .padding(.horizontal, Space.l)
                .padding(.top, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let pending = model.pendingAction {
                confirmationCard(pending)
            }

            if let error = model.errorMessage {
                ChatRecoveryBar(
                    message: error,
                    recovery: model.errorRecovery,
                    canRetry: retryTarget != nil,
                    configure: { sheet = .settings },
                    retry: {
                        if let message = retryTarget {
                            regenerate(message, with: AIChatConfig.current.provider)
                        }
                    },
                    dismiss: {
                        model.errorMessage = nil
                        model.errorRecovery = .none
                    }
                )
            }

            // 待发送附件预览条：缩略图 / 文件胶囊 + 44pt 删除
            if !composer.items.isEmpty {
                AttachmentDraftStrip(items: composer.items) { id in
                    composer.remove(id)
                }
                .disabled(isSending || model.isThinking)
            }

            if composer.isProcessing {
                HStack(spacing: Space.s) {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(Theme.tertiaryText)
                    Text("正在读附件…")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Space.l)
                .padding(.top, 6)
            }

            if let note = composer.lastError {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Text(note)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("知道了") { composer.lastError = nil }
                        .font(.gmCompactControl.weight(.semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .padding(.horizontal, Space.l)
                .padding(.top, 6)
            }

            ChatComposerBar(
                draft: model.draft,
                focused: $inputFocused,
                configured: hasKey || cloudChatAvailable || ScreenshotMode.seedChatDemo,
                canSend: canSend,
                busy: isSending || model.isThinking,
                openTools: {
                    inputFocused = false
                    sheet = hasKey ? .skills : .settings
                },
                dictate: {
                    inputFocused = false
                    speaker.stop()
                    sheet = hasKey || cloudChatAvailable ? .voice : .settings
                },
                configure: { sheet = .settings },
                send: submitInput,
                stop: stopGenerating,
                standalone: standalonePage
            )
        }
        .frame(maxWidth: standalonePage ? .infinity : 760)
        .padding(.horizontal, standalonePage ? Space.m : Space.s)
        .padding(.bottom, standalonePage ? 8 : 4)
        .modifier(AssistantBarChrome(standalonePage: standalonePage, edge: .bottom))
    }

    private var retryTarget: ChatMessage? {
        guard !isSending, !model.isThinking, let id = model.failedReplyID,
              model.messages.last?.id == id else { return nil }
        return model.messages.last
    }

    private var transcriptTools: some View {
        VStack(spacing: Space.s) {
            if !isNearBottom {
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        scrollProxy?.scrollTo("bottom", anchor: .bottom)
                    }
                } label: {
                    Label("回到最新", systemImage: "arrow.down")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, Space.m)
                        .frame(minHeight: 44)
                        .whaleGlass(radius: 22)
                }
                .buttonStyle(.plain)
            }
            if let undoItem {
                UndoBanner(text: undoItem.text) {
                    undoItem.restore()
                    self.undoItem = nil
                }
                .disabled(isSending || model.isThinking)
            }
        }
    }

    // MARK: - 动作

    private func readAction(_ text: String) {
        if speaker.currentText == text {
            if speaker.isPreparing {
                speaker.stop()
            } else if speaker.isPaused {
                speaker.resume()
            } else if speaker.isSpeaking {
                speaker.pause()
            } else {
                speaker.speak(text)
            }
        } else {
            speaker.speak(text)
        }
    }

    private func readLabel(_ text: String) -> String {
        guard speaker.currentText == text else { return "朗读" }
        if speaker.isPreparing { return "准备中" }
        if speaker.isPaused { return "继续" }
        if speaker.isSpeaking { return "暂停" }
        return "朗读"
    }

    private func readIcon(_ text: String) -> String {
        guard speaker.currentText == text else { return "waveform" }
        if speaker.isPreparing { return "hourglass" }
        if speaker.isPaused { return "play.fill" }
        if speaker.isSpeaking { return "pause.fill" }
        return "waveform"
    }

    // MARK: - 单段引用追问

    /// 长按气泡里的某一段 →「针对这段追问」：上方出引用卡，键盘自动聚焦
    private func startQuote(_ snippet: String) {
        let normalized = QuoteReference.normalized(snippet)
        guard QuoteReference.shouldOffer(normalized) else { return }
        withAnimation(.easeOut(duration: 0.18)) {
            quotedSnippet = normalized
        }
        if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            input = QuoteReference.defaultQuestion()
        }
        inputFocused = true
    }

    /// 发送时把「引用原文 + 追问」拼成一段清晰的焦点
    private func composedInput(_ text: String) -> String {
        guard let quotedSnippet else { return text }
        return QuoteReference.prompt(question: text, quote: quotedSnippet)
    }

    // MARK: - 待办清单批量入库

    /// 勾选的条目一次性写进待办，并落一条 4 秒可撤销的收据
    private func commitTodos(_ picked: [ActionableTodo], from message: ChatMessage) {
        guard !picked.isEmpty else { return }
        var ids: [UUID] = []
        for item in picked {
            var todo = TodoItem()
            todo.title = ActionableTodoExtractor.todoTitle(for: item)
            // 备注里留一句来源，之后翻待办时知道它是从哪条回答拆出来的
            todo.notes = "来自「鲸」的一条回答：" + QuoteReference.cardPreview(message.text, limit: 80)
            todos.add(todo)
            ids.append(todo.id)
        }

        ActionReceiptStore.shared.record(
            action: "todo.add",
            target: ids.count == 1 ? "1 条待办" : "\(ids.count) 条待办",
            summary: "已加入 \(ids.count) 条待办",
            payload: .removeTodos(ids)
        )
        Haptics.success()
    }

    // MARK: - 换模型重答

    /// 保留原提问与附件上下文，直接换另一家提供商原地重新生成这一条
    private func regenerate(_ message: ChatMessage, with provider: AIProvider) {
        guard !isSending, !model.isThinking, regeneratingMessageID == nil else { return }
        model.regeneratingMessageID = message.id
        model.sendTask = Task { @MainActor in
            defer {
                model.sendTask = nil
                model.regeneratingMessageID = nil
            }
            speaker.stop()
            await model.regenerate(message: message, provider: provider, settings: settings)
        }
    }

    /// 把这条回答直接记进今天的日记，四秒内可以撤销
    private func saveMessageToDiary(_ message: ChatMessage) {
        let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        var entry = DiaryEntry()
        entry.text = text
        diary.add(entry)
        ActionReceiptStore.shared.record(
            action: "diary.write",
            target: entry.title,
            summary: "已记到日记",
            payload: .removeDiary(entry.id)
        )
        Haptics.success()
    }

    /// 一条 AI 回复 → 可导出文档：提问取同一轮里上一条 user 消息，来源取这一轮查证到的直链
    private func exportDocument(for message: ChatMessage) -> AnswerExportDocument {
        var question = ""
        if let index = model.messages.firstIndex(where: { $0.id == message.id }) {
            question = model.messages[..<index]
                .last(where: { $0.role == .user })?
                .text ?? ""
        }
        return AnswerExportDocument(
            question: question,
            answer: message.text,
            sources: message.sourceLinkList,
            date: message.date
        )
    }

    // MARK: - 系统分享扩展

    /// 消费 `gamemate://share…` 带来的载荷：打开全屏对话页 + 填好提问。
    /// 图片走 Batch B 的附件链路（共享目录里的原件 → 暂存到附件 composer）。
    private func consumeSharePayload() {
        if let notice = router.pendingShareNotice {
            router.pendingShareNotice = nil
            shareNotice = notice
        }
        guard let payload = router.pendingSharePayload else { return }
        router.pendingSharePayload = nil

        var attachedImage = false
        if let data = router.pendingShareImageData {
            // consume 时已把共享目录里的图片删掉，这里用当时读进内存的副本。
            router.pendingShareImageData = nil
            attachedImage = true
            Task { @MainActor [composer] in
                await composer.addPhotoData(data, fileName: "分享的图片.jpg")
            }
        } else if let relativePath = payload.imageRelativePath {
            // 兼容旧路径：如果还有别的入口没走 consume，就继续从共享目录读。
            let inbox = ShareInboxStore.appGroup()
            if let data = inbox.imageData(for: relativePath) {
                attachedImage = true
                Task { @MainActor [composer] in
                    await composer.addPhotoData(data, fileName: "分享的图片.jpg")
                }
            }
        }

        // 该直接发还是只填进输入框：判断收在 ViewModel 里，界面只负责落地
        switch AssistantViewModel.sharePlan(for: payload, hasKey: hasKey, hasImage: attachedImage) {
        case .autoSend(let text):
            send(text)
        case .fill(let text):
            model.draft.append(text)
            inputFocused = true
        case .nothing:
            shareNotice = "这条分享没读到内容，可以复制链接后直接粘进对话。"
            inputFocused = true
        }
    }

    // MARK: - 剪贴板链接轻胶囊

    /// 回到对话页 / 回前台时探测一次。探测阶段不读粘贴板内容，不会弹系统粘贴横幅。
    private func refreshClipboard() {
        Task { @MainActor in
            await clipboard.refresh()
        }
    }

    /// 用户点了胶囊：这时候才读链接，填进输入框（GitHub 仓库直接给「深读」那道题）
    private func acceptClipboardLink() {
        guard let suggestion = clipboard.readLink() else {
            shareNotice = "刚才复制的好像不是网页链接。"
            return
        }
        model.draft.append(suggestion.prompt)
        inputFocused = true
        Haptics.selection()
    }

    /// 把这条回答存成待办：第一行当标题，全文放备注
    private func saveMessageAsTodo(_ message: ChatMessage) {
        let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let firstLine = (text.components(separatedBy: .newlines).first ?? text)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var item = TodoItem()
        item.title = firstLine.count > 40 ? String(firstLine.prefix(40)) : firstLine
        item.notes = text
        todos.add(item)
        ActionReceiptStore.shared.record(
            action: "todo.add",
            target: item.title,
            summary: "已存为待办",
            payload: .removeTodo(item.id)
        )
        Haptics.success()
    }

    private func deleteWithUndo(_ message: ChatMessage) {
        guard !model.isThinking, !isSending,
              let index = model.messages.firstIndex(where: { $0.id == message.id }) else { return }
        withAnimation(.snappy) { model.delete(message) }
        showUndo("已删除一条回复") {
            model.insert(message, at: index)
        }
    }

    private func showUndo(_ text: String, restore: @escaping () -> Void) {
        let item = UndoItem(text: text, restore: restore)
        withAnimation(.snappy) { undoItem = item }
        Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if undoItem?.id == item.id {
                withAnimation(.snappy) { undoItem = nil }
            }
        }
    }

    /// 回车或键盘上的发送：把输入框里的文字 + 附件一起交出去
    private func submitInput() {
        guard canSend else { return }
        Haptics.selection()
        let text = input
        let attachments = composer.readyItems
        input = ""
        inputFocused = false
        send(text, attachments: attachments, fromDraft: true)
    }

    private func send(_ text: String, attachments: [ComposedAttachment] = [], fromDraft: Bool = false) {
        let draft = model.draft
        guard !isSending, !model.isThinking else {
            draft.append(text)
            shareNotice = "鲸还在回复，新问题已放进输入框。"
            return
        }
        let outgoing = fromDraft ? composedInput(text) : text
        let quote = fromDraft ? draft.quote : nil
        if fromDraft { draft.quote = nil }
        let previousID = model.messages.last?.id
        model.sendTask = Task { @MainActor in
            defer { model.sendTask = nil }
            guard !Task.isCancelled else {
                draft.append(text)
                if let quote { draft.quote = quote }
                return
            }
            speaker.stop()

            // Phase 4：顶栏选了「云端」且配对可用时先走云端。
            // 带附件 / 引用片段的提问仍然留在本地管线——云端只是文本通道，
            // 读图片、读 PDF、写待办这些只在本机成立。
            if cloudConfig.preferCloudForChat, cloudConfig.isReady,
               attachments.isEmpty, quote == nil,
               !outgoing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let endpoint = cloudConfig.endpoint {
                do {
                    try await model.sendViaCloud(outgoing, client: CloudBridgeClient(endpoint: endpoint))
                    return
                } catch {
                    guard !Task.isCancelled, hasKey else {
                        draft.append(text)
                        return
                    }
                    let cloudError = (error as? CloudBridgeError) ?? .malformedReply
                    // 云端超时 / 断网 / 证书不对：说一句话，然后**自动回退本地**接着答
                    showCloudNotice(cloudError.userFacingMessage.text + " 已在本地继续。")
                    model.errorMessage = nil
                    model.errorRecovery = .none
                }
            }

            let result = await model.send(
                outgoing,
                settings: settings,
                todos: todos,
                diary: diary,
                speakReply: false,
                speaker: speaker,
                askContext: router.askContext,
                attachments: attachments
            )
            if result != nil || model.messages.last?.id != previousID {
                draft.attachments.markSent(attachments)
            } else {
                draft.append(text)
                if let quote { draft.quote = quote }
            }
        }
    }

    /// 断流后的「继续生成」：同一个 sendTask，停止按钮照样能取消
    private func continueMessage(_ message: ChatMessage) {
        guard !isSending, !model.isThinking else { return }
        model.sendTask = Task { @MainActor in
            defer { model.sendTask = nil }
            speaker.stop()
            await model.continueGeneration(
                for: message,
                settings: settings,
                todos: todos,
                diary: diary,
                speakReply: false,
                speaker: speaker
            )
        }
    }

    private func stopGenerating() {
        model.sendTask?.cancel()
        speaker.stop()
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            proxy.scrollTo("bottom", anchor: .bottom)
        }
    }

    /// 打开页面、切回前台或换会话时直接跳到底，不做动画
    private func jumpToBottom(_ proxy: ScrollViewProxy) {
        proxy.scrollTo("bottom", anchor: .bottom)
    }

    private func timeText(_ date: Date) -> String {
        Self.timeFormatter.string(from: date)
    }
}


/// 独立全屏页的头尾栏贴到屏幕边缘；嵌入式对话仍保留原来的悬浮玻璃容器。
private struct AssistantBarChrome: ViewModifier {
    let standalonePage: Bool
    let edge: Edge

    @ViewBuilder
    func body(content: Content) -> some View {
        if standalonePage {
            content
                .background(
                    Theme.surface
                        .ignoresSafeArea(edges: edge == .top ? .top : .bottom)
                )
                .overlay(alignment: edge == .top ? .bottom : .top) {
                    Rectangle()
                        .fill(Theme.line)
                        .frame(height: 0.5)
                }
        } else {
            content
                .whaleGlass(radius: 24)
                .padding(.horizontal, Space.s)
        }
    }
}
