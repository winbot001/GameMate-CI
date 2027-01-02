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
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var transcriptWidth: CGFloat = 320
    /// 微信式气泡字号（15.5pt）与 1.6 行高（随系统动态字体缩放）
    @ScaledMetric(relativeTo: .body) private var bubbleFontSize: CGFloat = MistChatBubbleSpec.bubbleFontBase
    @ScaledMetric(relativeTo: .body) private var bubbleLineSpacing: CGFloat = MistChatBubbleSpec.bubbleLineSpacingBase
    private var input: String {
        get { model.draft.text }
        nonmutating set { model.draft.text = newValue }
    }
    @State private var inputFocused = false
    /// 发送中的同步标记：回车连按两次也只发一条
    private var isSending: Bool { model.isSending }
    /// 用户是不是正停在最新一条附近；回前台时据此决定要不要跳底
    @State private var isNearBottom = true
    /// 流式输出时给滚动降温，避免每个 delta 都触发一次滚动
    @State private var lastStreamScrollAt = Date.distantPast
    /// 合并连续的贴底请求：新消息 / 流式增量同时到达时只滚一次（40ms 首滚）
    @State private var bottomScrollTask: Task<Void, Never>?
    /// 300ms 落定补滚：只由结构性事件派发，不被流式 150ms tick 合并取消
    @State private var bottomSettleTask: Task<Void, Never>?
    /// 落定补滚代次：新结构性事件到来时作废旧代次的补滚
    @State private var bottomSettleGeneration: UInt64 = 0
    @State private var showClearConfirm = false
    @State private var sheet: AssistantSheet?
    @State private var workDraft: WorkDraft?
    @State private var workDetails: WorkTopic?
    @State private var seededThread: UUID?
    @State private var targetMessageID: UUID?
    @State private var pendingSpeech: String?
    /// 当前展开气泡两动作菜单的消息行 id（复制 / 朗读）。
    @State private var activeBubbleMenuID: UUID?
    /// 正常发送时流式气泡的稳定行 id：从「正在思考」到定稿始终用同一个 ForEach 身份。
    @State private var pendingAssistantID: UUID?
    /// 发送前消息数：最终助手消息落在 base + 1，用它把同一条映射回 pendingAssistantID。
    @State private var pendingAssistantBaseCount: Int?
    @State private var pendingAssistantDate = Date()
    /// 断流「继续生成」时原地刷新的消息 id。
    @State private var continuingMessageID: UUID?
    @State private var bubbleToast: String?
    @State private var bubbleToastTask: Task<Void, Never>?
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
    /// Ask 全屏页容器高度不足时收掉大插画
    private let compact: Bool
    private let showsCloseButton: Bool
    private let standalonePage: Bool
    /// 嵌在主框架鲸页时，输入栏下方让出的底部高度（全屏沉浸后为 0）
    private let bottomReservedHeight: CGFloat
    private let onClose: (() -> Void)?

    init(
        compact: Bool = false,
        showsCloseButton: Bool = false,
        standalonePage: Bool = false,
        bottomReservedHeight: CGFloat = 0,
        onClose: (() -> Void)? = nil
    ) {
        self.compact = compact
        self.showsCloseButton = showsCloseButton
        self.standalonePage = standalonePage
        self.bottomReservedHeight = bottomReservedHeight
        self.onClose = onClose
        // 截图用：直接展开快捷技能面板，正常启动不生效
        _sheet = State<AssistantSheet?>(initialValue: (ScreenshotMode.openQuickSkills || ScreenshotMode.openAddPanel) ? .addPanel : nil)
    }

    private enum ComposeIntent {
        case album
        case camera
        case files
    }

    /// 从「···」面板换到另一个 sheet 的意图：等当前面板完全收起再弹出。
    private enum MoreIntent {
        case history
        case knowledge
        case engine
    }

    @State private var pendingMoreIntent: MoreIntent?

    private struct SelectedText: Identifiable {
        let id = UUID()
        let text: String
    }
    private enum AssistantSheet: Identifiable {
        case settings
        case text(SelectedText)
        case voice
        case diaryVoice
        case history
        case more
        case engine
        case addPanel
        case knowledge
        case document(String)
        case reading(ReadingLink)
        case offline(WhaleStory)
        /// 长回答产物导出（长图 / Markdown / PDF）
        case export(ChatMessage)

        var id: String {
            switch self {
            case .settings: return "settings"
            case .text(let value): return "text-\(value.id)"
            case .voice: return "voice"
            case .diaryVoice: return "diaryVoice"
            case .history: return "history"
            case .more: return "more"
            case .engine: return "engine"
            case .addPanel: return "addPanel"
            case .knowledge: return "knowledge"
            case .document(let id): return "document-\(id)"
            case .reading(let link): return "reading-\(link.id)"
            case .offline(let story): return "offline-\(story.id)"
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

    /// 云端对话这条路现在能不能走（配对完成 + 顶栏选了云端）
    private var cloudChatAvailable: Bool {
        cloudConfig.isReady && cloudConfig.preferCloudForChat
    }

    /// 语音入口是否就绪：本地 Key 或云端对话任一可用即可，供空态大按钮与输入栏按钮共用
    private var voiceEntryReady: Bool { hasKey || cloudChatAvailable }

    /// 顶栏胶囊当前指向的引擎
    private var chatEngine: CloudEngineMode {
        cloudConfig.preferCloudForChat ? .cloud : .local
    }

    /// 云端失败回退本地时留一句实话：复用输入栏上方的轻提示，不再常驻顶栏小字行。
    private func showCloudNotice(_ text: String) {
        shareNotice = text
    }

    /// 顶栏模型胶囊：当前模型（含自定义 ID）
    private var currentModelLabel: String {
        let config = AIChatConfig.current
        let model = config.model
        let name = ModelSwitchTarget.displayName(for: config)
        return model.isEmpty ? name : model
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

        }
    }

    private func startCall() {
        guard hasKey || VolcanoConfig.isConfigured else {
            sheet = .settings
            return
        }
        speaker.stop()
        inputFocused = false
        router.requestCall()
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

    /// 技能 / 更多面板关掉之后的唯一出口：先处理「···」里的二级入口（历史 / 资料库 / 模型），
    /// 再处理深度任务，最后处理相册 / 拍照 / 文件，避免两个面板同时抢着 present。
    private func finishSheetDismissal() {
        if let speech = pendingSpeech {
            pendingSpeech = nil
            let hadDraft = !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !composer.isEmpty || quotedSnippet != nil
            model.draft.append(speech)
            if hadDraft { inputFocused = true } else { submitInput() }
            return
        }
        if let intent = pendingMoreIntent {
            pendingMoreIntent = nil
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 180_000_000)
                switch intent {
                case .history: sheet = .history
                case .knowledge: sheet = .knowledge
                case .engine: sheet = .engine
                }
            }
            return
        }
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

        // 事项首次续聊时为它保留独立的对话和草稿，后续从索引找回。
        if let topic = seed.context.workTopic, seed.conversationID == nil {
            let previous = model.activeConversationID
            model.startNewConversation(workTopic: topic)
            guard let thread = model.activeConversationID, thread != previous else {
                router.updateAskContext(.empty)
                shareNotice = "请等当前回复结束，再从事项继续问鲸。"
                return
            }
            seededThread = thread
        } else if let conversationID = seed.conversationID, conversationID != model.activeConversationID {
            seededThread = conversationID
            model.switchTo(conversationID)
            guard model.activeConversationID == conversationID else {
                seededThread = nil
                router.updateAskContext(.empty)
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

    /// 为右侧引用留出 44pt 热区。
    private var bubbleMaxWidth: CGFloat {
        max(140, min(560, transcriptWidth - 80))
    }

    /// 历史和新会话是一级操作。点标题仍可进入模型切换、资料库等次级功能。
    private var chatHeader: some View {
        VStack(spacing: 0) {
            ZStack {
                Button {
                    inputFocused = false
                    activeBubbleMenuID = nil
                    sheet = .more
                } label: {
                    HStack(spacing: 4) {
                        Text("问鲸").font(.headline)
                        Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    }.frame(minHeight: 44)
                }
                .accessibilityLabel("问鲸，更多选项")
                HStack(spacing: 8) {
                    if showsCloseButton || onClose != nil {
                        Button(action: closeWhale) {
                            Image(systemName: "chevron.left").frame(width: 44, height: 44)
                        }.accessibilityLabel("返回")
                    }
                    Button {
                        inputFocused = false
                        activeBubbleMenuID = nil
                        sheet = .history
                    } label: {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.system(size: 19, weight: .medium))
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .accessibilityLabel("对话历史")
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: Circle())
                    .shadow(color: .black.opacity(0.055), radius: 8, y: 3)
                    Spacer(minLength: 76)
                    HStack(spacing: 0) {
                        MistCallHeaderButton { startCall() }
                        Button(action: newThread) {
                            Image(systemName: "square.and.pencil")
                                .font(.system(size: 19, weight: .medium))
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("新对话")
                        .disabled(isSending || model.isThinking)
                    }
                    .padding(.horizontal, 3)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                    .shadow(color: .black.opacity(0.055), radius: 8, y: 3)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
            .frame(minHeight: 54)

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
                    .padding(.horizontal, 12)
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
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
            }
        }
        .frame(maxWidth: standalonePage ? .infinity : 760)
        .background {
            // 顶栏底色延伸进状态栏，避免滚动内容从状态栏后面露出来
            chatNavBackground.ignoresSafeArea(edges: .top)
        }
    }

    /// 顶栏 / 输入栏共用的雾光导航条底色。
    private var chatNavBackground: some View {
        let p = Mist.palette(colorScheme)
        return ZStack {
            if reduceTransparency {
                p.frostOpaque
            } else {
                Rectangle().fill(.ultraThinMaterial)
                MistChatBubbleSpec.navFill(colorScheme)
            }
        }
    }

    private func closeWhale() {
        activeBubbleMenuID = nil
        if let onClose {
            onClose()
        } else {
            router.closeAsk()
            hideKeyboard()
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                chatHeader
                transcript
                inputBar.fixedSize(horizontal: false, vertical: true)
            }
            .background(chatBackground)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $workDraft) { draft in
                WorkComposer(draft, onDeferred: {
                    if draft.fromComposer, draft.message?.conversationID == model.activeConversationID { input = "" }
                    showChatToast("已放入今天和行动的待确认列表")
                }) { receipt, topic in
                    didSaveWork(draft, receipt: receipt, topic: topic)
                }
            }
            .sheet(item: $workDetails) { topic in
                WorkDetailView(topic: topic)
            }
            .sheet(item: $sheet, onDismiss: { finishSheetDismissal() }) { route in
                switch route {
                case .settings:
                    SettingsView()
                case .text(let selection):
                    TextSelectionSheet(text: selection.text)
                case .voice:
                    VoiceInputSheet(hint: "说出你的问题或安排") { text in
                        pendingSpeech = text
                    }
                case .diaryVoice:
                    VoiceInputSheet(hint: "说出日记正文，确认后保存") { text in
                        pendingSpeech = "写日记：" + text
                    }
                case .history:
                    ConversationListView(model: model, onSelected: restoreHistoryContext)
                case .more:
                    MistMoreSheet(
                        canStartNewConversation: !(isSending || model.isThinking),
                        modelSummary: "\(currentModelLabel) · \(chatEngine.title)",
                        onHistory: {
                            pendingMoreIntent = .history
                            sheet = nil
                        },
                        onNewConversation: {
                            newThread()
                            sheet = nil
                        },
                        onKnowledge: {
                            pendingMoreIntent = .knowledge
                            sheet = nil
                        },
                        onEngine: {
                            pendingMoreIntent = .engine
                            sheet = nil
                        }
                    )
                case .engine:
                    MistEngineSheet()
                case .addPanel:
                    MistAddPanel(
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
                case .knowledge:
                    KnowledgeBaseView()
                case .document(let id):
                    KnowledgeBaseView(initialDocumentID: id)
                case .offline(let article):
                    WhaleReadingSheet(item: article.news, category: article.category, cover: article.id)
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
            cancelBottomScroll()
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

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // 必须保留惰性 LazyVStack：长对话（上限 100 条、很多长回复）改成非惰性 VStack 后，
                // 打一个字触发的整页重算就要把全部气泡重新排版 / 构建，真机会直接卡死。
                // 「发送后空白」的修复放在 jumpToBottom 里：等新行测高、键盘收起后再贴底。
                LazyVStack(spacing: Space.s) {
                    Color.clear
                        .frame(height: 0)
                        .id("tabTop")

                    threadContext
                    if displayedMessages.isEmpty { emptyHint }

                    let rows = chatRows
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        let previous = index > 0 ? rows[index - 1].message.date : nil
                        let dayChanged = previous.map {
                            !Calendar.current.isDate($0, inSameDayAs: row.message.date)
                        } ?? true
                        if index > 0 && dayChanged {
                            dayDivider(row.message.date)
                        } else if index > 0 && ChatTimelineRules.shouldShowTimeDivider(previous: previous, current: row.message.date) {
                            timeDivider(row.message.date)
                        }
                        messageRow(row).id(row.id)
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
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 6)
                .frame(maxWidth: 720)
            }
            .background {
                GeometryReader { geometry in
                    Color.clear.onChange(of: geometry.size.width, initial: true) { _, width in
                        transcriptWidth = width
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if let bubbleToast {
                    Text(bubbleToast)
                        .font(MistType.sans(13.5, weight: .medium, relativeTo: .footnote))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(
                            Capsule().fill(Color(red: 20.0 / 255.0, green: 24.0 / 255.0, blue: 31.0 / 255.0).opacity(0.9))
                        )
                        .shadow(color: Color.black.opacity(0.25), radius: 10, x: 0, y: 4)
                        .padding(.bottom, 12)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            // 不要在这里加全局点按手势：它会抢走输入栏 / 卡片点击
            .trackNearBottom($isNearBottom)
            .onChange(of: targetMessageID) { _, target in
                guard let target else { return }
                cancelBottomScroll()
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                    proxy.scrollTo(target, anchor: .center)
                }
                targetMessageID = nil
            }
            .onChange(of: model.messages.count) { _, _ in
                // 新消息只有在用户本来就贴着底部，或自己刚发出去时才自动跳；
                // 统一无动画贴底，流式结束转正式消息时不再带缓动动画二次跳动
                guard !ScreenshotMode.openBubbleMenu else { return }
                if isNearBottom || model.messages.last?.role == .user {
                    jumpToBottom(proxy, settle: true)
                }
            }
            // 流式输出时如果用户已经往上翻，就别再把他拽回底部
            .onChange(of: model.isThinking) { _, thinking in
                if thinking { activeBubbleMenuID = nil }
                if isNearBottom { jumpToBottom(proxy, settle: true) }
            }
            .onChange(of: model.streamingText) { _, _ in
                guard isNearBottom else { return }
                let now = Date()
                guard now.timeIntervalSince(lastStreamScrollAt) > 0.15 else { return }
                lastStreamScrollAt = now
                // 流式增长时不做动画，避免 12.5Hz 的滚动动画互相叠加
                // 不传 settle：只发 40ms 首滚，绝不取消结构性事件的 300ms 落定补滚
                jumpToBottom(proxy)
            }
            .onChange(of: model.activeConversationID) { _, thread in
                if seededThread != thread && router.askContext.workSource != nil {
                    router.updateAskContext(.empty)
                }
                seededThread = nil
                undoItem = nil
                inputFocused = false
                pendingAssistantID = nil
                pendingAssistantBaseCount = nil
                continuingMessageID = nil
                activeBubbleMenuID = nil
                Task {
                    try? await Task.sleep(nanoseconds: 80_000_000)
                    jumpToBottom(proxy, settle: true)
                }
            }
            .onChange(of: scenePhase) { _, phase in
                // 回前台时只在本来就贴着底部的情况下跳，别把正在翻历史的用户拽走；
                // 截图流程要停在顶部展示气泡菜单，不做这次跳底
                if phase == .active, isNearBottom, !ScreenshotMode.openBubbleMenu {
                    jumpToBottom(proxy, settle: true)
                }
            }
            .task {
                // 等布局稳定再跳：恢复的对话第一次显示时容易停在最上面
                try? await Task.sleep(nanoseconds: 120_000_000)
                if ScreenshotMode.openBubbleMenu {
                    // 截图流程：停在顶部并展开第一条鲸回复的「复制 / 朗读」菜单
                    await MainActor.run {
                        activeBubbleMenuID = displayedMessages.first(where: { $0.role == .assistant })?.id
                    }
                    return
                }
                jumpToBottom(proxy, settle: true)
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
    }

    // MARK: - 背景

    private func newThread() {
        guard !isSending, !model.isThinking else { return }
        speaker.stop()
        inputFocused = false
        activeBubbleMenuID = nil
        pendingAssistantID = nil
        pendingAssistantBaseCount = nil
        continuingMessageID = nil
        router.updateAskContext(.empty)
        model.startNewConversation()
        Haptics.selection()
    }

    private func removeSource() {
        var context = router.askContext
        context.removeChip("item")
        context.removeChip("todo")
        context.itemImageURL = nil
        router.updateAskContext(context)
    }

    /// 只在用户明确点选历史会话时，恢复这段会话唯一关联的事项。新对话不继承历史。
    private func restoreHistoryContext(_ thread: UUID) {
        let groups = WorkGroup.collect(tasks: todos.items, entries: diary.entries)
        let topicID = model.conversations.current?.workTopicID
        let linked = groups.filter { group in
            group.id == topicID || group.messages.contains { $0.conversationID == thread }
        }
        guard linked.count == 1, let topic = linked.first?.topic else {
            router.updateAskContext(.empty)
            return
        }
        let source = model.messages.last { $0.workSource?.topic?.id == topic.id }?.workSource
        seededThread = thread
        router.updateAskContext(AskContext(tab: "问鲸", itemTitle: source?.title,
                                           itemURL: source?.url, workTopic: topic,
                                           itemDocumentID: source?.documentID, itemStoryID: source?.storyID))
    }

    @ViewBuilder
    private var threadContext: some View {
        let source = router.askContext.workSource
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if let topic = source?.topic {
                    Button {
                        inputFocused = false
                        workDetails = topic
                    } label: {
                        Label(topic.title, systemImage: "folder")
                            .lineLimit(1).frame(minHeight: 44)
                    }
                    if source?.hasReadingTarget != true {
                        Button(action: removeSource) {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary).frame(width: 44, height: 44)
                        }.accessibilityLabel("移除事项")
                    }
                }
                Spacer(minLength: 0)
                Button {
                    fillPrompt(WhaleReplyInteraction.example)
                } label: {
                    Label("试用一句话", systemImage: "sparkles")
                        .frame(minHeight: 44).lineLimit(1)
                }
                .disabled(model.isThinking || isSending)
            }
            .font(.subheadline.weight(.medium))

            if let source, source.hasReadingTarget || (source.title != nil && source.topic == nil) {
                HStack(spacing: 8) {
                    Button {
                        if let article = source.offlineArticle { sheet = .offline(article) }
                        else if let url = source.url { sheet = .reading(ReadingLink(url)) }
                        else if let id = source.documentID { sheet = .document(id) }
                    } label: {
                        HStack(spacing: 10) {
                            WhaleCover(index: router.askContext.itemStoryID ?? 0, url: router.askContext.itemImageURL)
                                .frame(width: 46, height: 46)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(source.url != nil || source.offlineArticle != nil ? "引用原文" : "当前参考")
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(source.title ?? source.url?.host ?? "资料")
                                    .font(.subheadline.weight(.medium)).foregroundStyle(.primary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!source.hasReadingTarget)
                    Button("移除", action: removeSource)
                        .font(.subheadline).frame(minWidth: 44, minHeight: 44)
                }
                .padding(10).whaleCard()
            }
        }
        .padding(.bottom, 6)
    }

    private func fillPrompt(_ text: String) {
        guard input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || input == text else {
            showChatToast("输入框中已有草稿，已为你保留")
            return
        }
        guard quotedSnippet == nil && composer.isEmpty else {
            showChatToast("请先发送或移除当前引用和附件")
            return
        }
        input = text
        inputFocused = true
    }

    private var chatBackground: some View {
        Color(uiColor: .systemGroupedBackground)
    }

    private var emptyHint: some View {
        VStack(spacing: 16) {
            WhaleConversationMark(size: compact ? 52 : 68)
                .shadow(color: .blue.opacity(0.13), radius: 8, y: 4)
            VStack(spacing: 7) {
                Text("想让我帮你做什么？").font(.title2.bold())
                Text(voiceEntryReady ? "待办和日记可以一起安排。" : "可在本机安排待办、写日记和查看进度。")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if !voiceEntryReady {
                    Button("配置 \(providerTitle) 开启在线问答") { sheet = .settings }
                        .font(.subheadline).frame(minHeight: 44)
                }
            }
            VStack(spacing: 0) {
                welcomeAction("实时对话", icon: "waveform", action: startCall)
                Divider().padding(.leading, 35)
                welcomeAction("试试同时写待办和日记", icon: "sparkles") {
                    fillPrompt(WhaleReplyInteraction.example)
                }
                Divider().padding(.leading, 35)
                welcomeAction(router.askContext.workTopic == nil ? "看看我的待办" : "这件事下一步做什么？", icon: "checklist") {
                    quickProgress(router.askContext.workTopic == nil ? "我的待办还剩哪些任务" : "这件事下一步做什么")
                }
                Divider().padding(.leading, 35)
                if router.askContext.itemURL != nil {
                    welcomeAction("总结这篇原文", icon: "doc.text") { fillPrompt("请总结当前原文，把可执行的建议单独列出来。") }
                } else {
                    welcomeAction("回顾本周已完成的事", icon: "calendar") { quickProgress("本周完成了哪些任务") }
                }
                Divider().padding(.leading, 35)
                welcomeAction("用语音记一篇日记", icon: "mic") {
                    inputFocused = false
                    sheet = .diaryVoice
                }
                .disabled(!voiceEntryReady)
            }
            .padding(.horizontal, 15).padding(.vertical, 3).whaleCard()
        }
        .padding(.vertical, compact ? 10 : 22)
        .frame(maxWidth: .infinity)
    }

    private func welcomeAction(_ label: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(Color.accentColor).frame(width: 23)
                Text(label).font(.body)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .frame(minHeight: 50).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func quickProgress(_ text: String) {
        guard !model.isThinking, !isSending, let thread = model.activeConversationID else { return }
        guard input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, composer.isEmpty, quotedSnippet == nil else {
            showChatToast("已有草稿，暂时不发送新问题")
            return
        }
        inputFocused = false
        let source = router.askContext.workSource
        let answer = WorkInbox.shared.progress(text, source: source, todos: todos, diary: diary)
        model.recordProgress(text, answer: answer, source: source, in: thread)
    }

    // MARK: - 消息气泡

    /// 一条渲染行：既有消息直接用 message.id；正在流式生成的鲸回复用稳定 pending id，
    /// 定稿后仍映射回同一个 id，保证流式与完成是同一个气泡、同一行。
    private typealias ChatRow = ChatRenderedRow

    private var chatRows: [ChatRow] {
        ChatStreamRowBuilder.rows(
            messages: displayedMessages,
            isThinking: model.isThinking,
            streamingText: model.streamingText,
            pendingAssistantID: pendingAssistantID,
            pendingAssistantBaseCount: pendingAssistantBaseCount,
            pendingAssistantDate: pendingAssistantDate,
            regeneratingMessageID: model.regeneratingMessageID,
            continuingMessageID: continuingMessageID,
            isDemo: ScreenshotMode.seedChatDemo
        )
    }

    private func messageRow(_ row: ChatRow) -> some View {
        let message = row.message
        let isUser = message.role == .user
        let canReply = !row.isStreaming && !isUser && QuoteReference.shouldOffer(message.text)
        let todoItems: [ActionableTodo] = (isUser || message.isInterrupted == true || row.isStreaming || message.isWorkReceipt)
            ? [] : todoCandidates(for: message)

        return VStack(alignment: isUser ? .trailing : .leading, spacing: 7) {
            if isUser {
                if let reference = WhaleReplyInteraction.quotedQuestion(message.text) {
                    Button {
                        jumpToQuote(reference.quote, before: message.id)
                    } label: {
                        Label("回复鲸 · " + QuoteReference.cardPreview(reference.quote), systemImage: "arrowshape.turn.up.left")
                            .font(.footnote).lineLimit(1)
                            .frame(maxWidth: bubbleMaxWidth, minHeight: 44, alignment: .trailing)
                    }
                    .foregroundStyle(.secondary)
                }
                bubbleView(row)
                    .frame(maxWidth: bubbleMaxWidth, alignment: .trailing)
                    .contextMenu {
                        if !ScreenshotMode.seedChatDemo {
                            Button("转待办", systemImage: "plus.circle") { saveMessageAsTodo(message) }
                            Button("写日记", systemImage: "square.and.pencil") { saveMessageToDiary(message) }
                        }
                        Button("复制", systemImage: "doc.on.doc") { copyBubbleText(message.text) }
                        Button("朗读", systemImage: "speaker.wave.2") { toggleReadBubble(message.text) }
                    }
            } else {
                HStack(spacing: 6) {
                    WhaleConversationMark(size: MistChatBubbleSpec.avatarSize)
                    Text("鲸").font(.subheadline.weight(.semibold))
                    Text(row.isStreaming ? statusLine : (message.modelLabel ?? (message.isWorkReceipt ? "本机记录" : "")))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack(alignment: .center, spacing: 0) {
                    bubbleView(row)
                        .frame(maxWidth: bubbleMaxWidth, alignment: .leading)
                        .modifier(WhaleSwipeToReply(enabled: canReply) { startQuote(message.text) })
                    if canReply {
                        Button { startQuote(message.text) } label: {
                            Image(systemName: "arrowshape.turn.up.left")
                                .font(.body.weight(.medium)).foregroundStyle(.secondary)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("引用这条回复")
                    }
                }
                if !row.isStreaming && !message.text.isEmpty {
                    workMenu(for: message)
                }
            }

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
            if !message.places.isEmpty { PlaceCardView(places: message.places) }
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
        .padding(.top, isUser ? 10 : 4)
        .zIndex(activeBubbleMenuID == row.id ? 10 : 0)
    }

    private func bubbleView(_ row: ChatRow) -> some View {
        let message = row.message
        let isUser = message.role == .user
        let p = Mist.palette(colorScheme)
        let shape = isUser
            ? MistChatBubbleSpec.userBubbleShape()
            : MistChatBubbleSpec.assistantBubbleShape()
        let fill = isUser
            ? MistChatBubbleSpec.userFill(colorScheme)
            : MistChatBubbleSpec.assistantFill(colorScheme)
        let foreground = isUser
            ? MistChatBubbleSpec.userText(colorScheme)
            : MistChatBubbleSpec.assistantText(colorScheme)
        let plainText = isUser ? (WhaleReplyInteraction.quotedQuestion(message.text)?.question ?? message.text) : message.text
        let displayText = row.isStreaming ? row.streamingText : plainText
        let bubbleText = row.isStreaming && !displayText.isEmpty ? displayText + "▍" : displayText
        let actionText = displayText
        let showsTyping = row.isStreaming && displayText.isEmpty && message.attachmentList.isEmpty
        let menuOpen = activeBubbleMenuID == row.id
        let contentWidth = max(80, bubbleMaxWidth - 26)

        return VStack(alignment: isUser ? .trailing : .leading, spacing: 6) {
            if !message.attachmentList.isEmpty {
                ChatAttachmentBubble(attachments: message.attachmentList) { attachment in
                    previewAttachment = attachment
                }
                .frame(maxWidth: 246, alignment: isUser ? .trailing : .leading)
            }

            if !bubbleText.isEmpty {
                MarkdownBubbleContent(
                    text: bubbleText,
                    isUser: isUser,
                    colorScheme: colorScheme,
                    contentMaxWidth: contentWidth,
                    onQuote: startQuote,
                    font: UIFont.systemFont(ofSize: bubbleFontSize),
                    lineSpacing: bubbleLineSpacing,
                    isInteractive: false,
                    allowsLinkInteraction: !isUser && !row.isStreaming,
                    textColor: UIColor(foreground),
                    linkColor: isUser ? UIColor(foreground) : UIColor(Theme.accentText)
                )
            } else if showsTyping {
                ChatTypingDots(color: isUser ? foreground.opacity(0.62) : p.textSecondary)
            }

            // 断流提示留在气泡内，不再挂独立状态条；点这一行继续生成
            if !isUser, message.isInterrupted == true, !row.isStreaming {
                interruptedInline(message, textColor: foreground)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, isUser ? 10 : 12)
        .background(shape.fill(fill))
        .overlay {
            if isUser {
                shape.strokeBorder(Color.clear, lineWidth: 0)
            } else {
                shape.strokeBorder(MistChatBubbleSpec.assistantBorder(colorScheme), lineWidth: 1)
            }
        }
        .shadow(color: .black.opacity(isUser ? 0 : 0.055), radius: 8, y: 3)
        .contentShape(shape)
        .onTapGesture {
            inputFocused = false
            activeBubbleMenuID = activeBubbleMenuID == row.id ? nil : row.id
        }
        .onLongPressGesture(minimumDuration: 0.30, maximumDistance: 24, perform: {
            inputFocused = false
            if !isUser { activeBubbleMenuID = row.id }
        })
        .overlay(alignment: isUser ? .topTrailing : .topLeading) {
            if menuOpen {
                ChatBubbleMenuBar { action in
                    switch action {
                    case .copy:
                        copyBubbleText(actionText)
                    case .read:
                        toggleReadBubble(actionText)
                    }
                }
                .offset(y: -52)
                .transition(.opacity)
            }
        }
        .accessibilityAction(named: Text("复制")) {
            copyBubbleText(actionText)
        }
        .accessibilityAction(named: Text("朗读")) {
            toggleReadBubble(actionText)
        }
    }

    @ViewBuilder
    private func interruptedInline(_ message: ChatMessage, textColor: Color) -> some View {
        Button {
            continueMessage(message)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 10, weight: .semibold))
                Text("连接中断，已保留前半段")
                    .font(MistType.sans(12, weight: .medium, relativeTo: .caption1))
                Spacer(minLength: 4)
                Text("继续生成")
                    .font(MistType.sans(12, weight: .semibold, relativeTo: .caption1))
                    .underline()
            }
            .foregroundStyle(textColor.opacity(0.82))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.isThinking || isSending)
        .opacity(model.isThinking || isSending ? 0.5 : 1)
        .accessibilityLabel("继续生成被中断的回答")
    }

    /// 复制：整条消息纯文本进系统粘贴板，并给 1.5 秒轻提示。
    private func copyBubbleText(_ text: String) {
        guard !text.isEmpty else { return }
        UIPasteboard.general.string = text
        Haptics.success()
        activeBubbleMenuID = nil
        showChatToast("已复制")
    }

    /// 朗读：沿用现有朗读链路（讯飞 x4_yezi 优先，SpeechSpeaker）；再点一次停止。
    private func toggleReadBubble(_ text: String) {
        guard !text.isEmpty else { return }
        if speaker.currentText == text,
           speaker.isSpeaking || speaker.isPreparing || speaker.isPaused {
            speaker.stop()
        } else {
            speaker.speak(text)
        }
        Haptics.selection()
        activeBubbleMenuID = nil
    }

    private func showChatToast(_ text: String) {
        bubbleToastTask?.cancel()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            bubbleToast = text
        }
        bubbleToastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                bubbleToast = nil
            }
        }
    }

    /// 这条回复里能抽出来的待办（抽不到就是空数组，卡片不出现）
    private func todoCandidates(for message: ChatMessage) -> [ActionableTodo] {
        guard !message.text.isEmpty else { return [] }
        return ActionableTodoExtractor.pendingItems(in: message.text)
    }

    /// 使用发起时的会话和消息，避免入库期间切页时把结果挂到另一条回答。
    private func keepAnswerInLibrary(_ message: ChatMessage) {
        guard let thread = model.activeConversationID else { return }
        let reference = WorkMessageRef(conversationID: thread, messageID: message.id)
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
            model.linkDocument(outcome.document.id, to: reference)
            showChatToast(outcome.receiptSummary)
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

    /// 气泡两动作深色小工具栏 + 指向气泡的小箭头（预览 bubble-menu：复制 / 朗读）。
    private struct ChatBubbleMenuBar: View {
        let onAction: (ChatBubbleAction) -> Void

        private let background = Color(red: 43.0 / 255.0, green: 47.0 / 255.0, blue: 54.0 / 255.0)

        var body: some View {
            HStack(spacing: 0) {
                ForEach(ChatBubbleAction.allCases) { action in
                    Button {
                        onAction(action)
                    } label: {
                        Text(action.rawValue)
                            .font(MistType.sans(13.5, weight: .medium, relativeTo: .footnote))
                            .foregroundStyle(Color(red: 243.0 / 255.0, green: 245.0 / 255.0, blue: 248.0 / 255.0))
                            .frame(minWidth: 58, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(action.rawValue)

                    if action != ChatBubbleAction.allCases.last {
                        Rectangle()
                            .fill(Color.white.opacity(0.12))
                            .frame(width: 1, height: 22)
                    }
                }
            }
            .padding(.horizontal, 2)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(background)
            )
            .overlay(alignment: .bottom) {
                BubbleMenuArrow()
                    .fill(background)
                    .frame(width: 12, height: 6)
                    .offset(y: 5)
            }
            .shadow(color: Color.black.opacity(0.35), radius: 12, x: 0, y: 8)
        }
    }

    private struct BubbleMenuArrow: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.closeSubpath()
            return path
        }
    }

    /// 思考中：气泡内原地三个小点，不做独立泳道。
    private struct ChatTypingDots: View {
        let color: Color
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var animating = false

        var body: some View {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { index in
                    let dotAnimation: Animation? = reduceMotion
                        ? nil
                        : .easeInOut(duration: 0.55)
                            .repeatForever(autoreverses: true)
                            .delay(Double(index) * 0.16)
                    Circle()
                        .fill(color.opacity(0.55))
                        .frame(width: 6, height: 6)
                        .offset(y: (!reduceMotion && animating) ? -3 : 0)
                        .animation(dotAnimation, value: animating)
                }
            }
            .frame(minWidth: 38, minHeight: 22)
            .onAppear { animating = true }
            .accessibilityLabel("正在思考")
        }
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

    /// 按天分隔：只写「今天 / 昨天 / 12月16日」。
    private func dayDivider(_ date: Date) -> some View {
        Text(dayText(date))
            .font(MistType.sans(11.5, weight: .medium, relativeTo: .caption1))
            .foregroundStyle(Mist.palette(colorScheme).textSecondary)
            .padding(.top, 6)
            .frame(maxWidth: .infinity)
    }

    /// 居中灰色小时间：仅在会话首条或与上一条间隔 ≥ 5 分钟（或跨天）时出现。
    private func timeDivider(_ date: Date) -> some View {
        Text(timeText(date))
            .font(MistType.sans(11.5, weight: .medium, relativeTo: .caption1))
            .foregroundStyle(Mist.palette(colorScheme).textSecondary)
            .padding(.top, 8)
            .padding(.bottom, 2)
            .frame(maxWidth: .infinity)
    }

    private func dayText(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "今天" }
        if calendar.isDateInYesterday(date) { return "昨天" }
        return Self.dayFormatter.string(from: date)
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
            VoiceInlineCallCard()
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
                QuoteChip(preview: QuoteReference.cardPreview(quotedSnippet), onJump: {
                    jumpToQuote(quotedSnippet, before: nil)
                }) {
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
                hasKey: hasKey,
                cloudChatAvailable: cloudChatAvailable,
                busy: isSending || model.isThinking,
                openTools: {
                    inputFocused = false
                    activeBubbleMenuID = nil
                    sheet = .addPanel
                },
                dictate: {
                    inputFocused = false
                    activeBubbleMenuID = nil
                    speaker.stop()
                    sheet = voiceEntryReady ? .voice : .settings
                },
                send: submitInput,
                stop: stopGenerating
            )
        }
        .frame(maxWidth: standalonePage ? .infinity : 760)
        .padding(.horizontal, 10)
        .padding(.top, 7)
        .padding(.bottom, 6 + bottomReservedHeight)
        .background {
            // 输入栏底色延伸进底部安全区，避免滚动内容从底部 home indicator 区域露出来
            chatNavBackground.ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Mist.palette(colorScheme).line)
                .frame(height: 0.5)
        }
    }

    private var retryTarget: ChatMessage? {
        guard !isSending, !model.isThinking, let id = model.failedReplyID,
              model.messages.last?.id == id else { return nil }
        return model.messages.last
    }

    /// 输入框上方只保留撤销条（4 秒）；「回到最新」大胶囊已按预览移除。
    private var transcriptTools: some View {
        VStack(spacing: Space.s) {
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

    // MARK: - 单段引用追问

    /// 长按气泡里的某一段 →「针对这段追问」：上方出引用卡，键盘自动聚焦
    private func startQuote(_ snippet: String) {
        let normalized = QuoteReference.normalized(snippet)
        guard QuoteReference.shouldOffer(normalized) else { return }
        withAnimation(.easeOut(duration: 0.18)) {
            quotedSnippet = normalized
        }
        activeBubbleMenuID = nil
        inputFocused = true
    }

    private func jumpToQuote(_ snippet: String, before id: UUID?) {
        guard let target = WhaleReplyInteraction.referencedID(for: snippet, in: displayedMessages, before: id) else {
            showChatToast("这条引用的原回答已不在当前会话")
            return
        }
        inputFocused = false
        targetMessageID = chatRows.first(where: { $0.message.id == target })?.id ?? target
    }

    /// 发送时把「引用原文 + 追问」拼成一段清晰的焦点
    private func composedInput(_ text: String) -> String {
        guard let quotedSnippet else { return text }
        return QuoteReference.prompt(question: text, quote: quotedSnippet)
    }

    // MARK: - 待办清单批量入库

    private func associatedTopics(for message: ChatMessage) -> [WorkTopic] {
        guard let thread = model.activeConversationID else { return [] }
        let reference = WorkMessageRef(conversationID: thread, messageID: message.id)
        let links = todos.items.compactMap(\.workLink) + diary.entries.compactMap(\.workLink)
        var topics = Set(links.filter { $0.message == reference }.compactMap(\.topic))
        if let topic = message.workSource?.topic, links.contains(where: { $0.topic?.id == topic.id }) {
            topics.insert(topic)
        }
        return topics.sorted { $0.title < $1.title }
    }

    private func workMenu(for message: ChatMessage) -> some View {
        let topics = associatedTopics(for: message)
        let saved = message.workSource?.documentID.map { documentID in
            KnowledgeLibrary.shared.documents.contains { $0.id == documentID }
        } ?? false
        return VStack(alignment: .leading, spacing: 3) {
            if message.workSource?.receiptID == nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 17) {
                        Button("转待办", systemImage: "plus.circle") { saveMessageAsTodo(message) }
                        Button("写日记", systemImage: "square.and.pencil") { saveMessageToDiary(message) }
                        if saved, let id = message.workSource?.documentID {
                            Button("已保存", systemImage: "bookmark.fill") { sheet = .document(id) }
                        } else {
                            Button("存资料", systemImage: "bookmark") { keepAnswerInLibrary(message) }
                        }
                        Menu {
                            Button("复制", systemImage: "doc.on.doc") { copyBubbleText(message.text) }
                            Button("朗读", systemImage: "speaker.wave.2") { toggleReadBubble(message.text) }
                            Button("导出", systemImage: "square.and.arrow.up") { sheet = .export(message) }
                            Button("删除消息", systemImage: "trash", role: .destructive) { deleteWithUndo(message) }
                        } label: {
                            Image(systemName: "ellipsis").frame(width: 44, height: 44)
                        }.accessibilityLabel("更多消息操作")
                    }
                    .buttonStyle(.borderless)
                    .font(.subheadline.weight(.medium))
                    .labelStyle(.titleAndIcon)
                    .frame(minHeight: 44)
                }
            }
            ForEach(topics) { topic in
                Button {
                    workDetails = topic
                } label: {
                    Label(topic.title, systemImage: "folder").lineLimit(1)
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                }
            }
            if message.id == displayedMessages.last?.id && !message.isWorkReceipt,
               message.workSource?.url != nil, voiceEntryReady {
                Button { fillPrompt("具体怎么开始？") } label: {
                    Label("具体怎么开始？", systemImage: "arrow.up.right")
                        .font(.subheadline.weight(.medium)).padding(.horizontal, 12)
                        .frame(minHeight: 44).background(Color.accentColor.opacity(0.08), in: Capsule())
                }
            }
        }
        .disabled(isSending || model.isThinking || model.activeConversationID == nil || ScreenshotMode.seedChatDemo)
    }

    private func prepareWork(from message: ChatMessage, titles: [String], journal: String = "") {
        guard let id = model.activeConversationID else { return }
        inputFocused = false
        activeBubbleMenuID = nil
        workDraft = WorkDraft(source: message.workSource,
                              message: WorkMessageRef(conversationID: id, messageID: message.id),
                              tasks: titles, journal: journal, journalOnly: titles.isEmpty)
    }

    private func didSaveWork(_ draft: WorkDraft, receipt: ActionReceipt, topic: WorkTopic) {
        let priorContext = router.askContext
        if let reference = draft.message {
            // 仅保留本地操作摘要。原始指令可能包含私密正文。
            if let note = draft.receiptMessage(receipt, topic: topic) {
                model.recordLocalWork(note, in: reference.conversationID)
            }
            if model.activeConversationID == reference.conversationID {
                var context = priorContext
                context.workTopic = topic
                context.itemTitle = draft.source?.title ?? topic.title
                context.itemURL = draft.source?.url
                if context.itemURL != priorContext.itemURL || context.itemTitle != priorContext.itemTitle {
                    context.itemImageURL = nil
                    context.itemStoryID = draft.source?.storyID
                    context.itemDocumentID = draft.source?.documentID
                }
                router.updateAskContext(context)
            }
        }
        Haptics.success()
        showUndo(receipt.summary) {
            Task { @MainActor in
                let result = await ActionReceiptStore.shared.undo(id: receipt.id, todos: todos, diary: diary)
                if let reference = draft.message,
                   ActionReceiptStore.shared.receipts.contains(where: { $0.id == receipt.id && $0.undone }),
                   model.activeConversationID == reference.conversationID {
                    if draft.fromComposer, let note = model.messages.first(where: { $0.id == reference.messageID }) {
                        model.delete(note)
                    }
                    if router.askContext.workTopic == topic { router.updateAskContext(priorContext) }
                }
                showChatToast(result ?? "撤销已过期")
            }
        }
    }

    private func commitTodos(_ picked: [ActionableTodo], from message: ChatMessage) {
        guard !picked.isEmpty else { return }
        prepareWork(from: message, titles: picked.map { ActionableTodoExtractor.todoTitle(for: $0) })
    }

    // MARK: - 换模型重答

    /// 保留原提问与附件上下文，直接换另一家提供商原地重新生成这一条
    private func regenerate(_ message: ChatMessage, with provider: AIProvider) {
        guard !isSending, !model.isThinking, regeneratingMessageID == nil else { return }
        activeBubbleMenuID = nil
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

    private func saveMessageToDiary(_ message: ChatMessage) {
        prepareWork(from: message, titles: [], journal: message.text)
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

    private func saveMessageAsTodo(_ message: ChatMessage) {
        let title = message.text.split(whereSeparator: \.isNewline).first.map { String($0.prefix(80)) } ?? ""
        prepareWork(from: message, titles: [title])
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
        guard ChatComposerBar.canSend(
            draft: model.draft,
            hasKey: hasKey,
            cloudChatAvailable: cloudChatAvailable,
            busy: isSending || model.isThinking
        ) else { return }
        Haptics.selection()
        if composer.isEmpty, model.draft.quote == nil, let thread = model.activeConversationID {
            let source = router.askContext.workSource
            if let intent = WorkIntentParser.command(input) {
                inputFocused = false
                workDraft = WorkDraft(intent: intent, source: source,
                                      reference: WorkMessageRef(conversationID: thread, messageID: UUID()))
                return
            }
            if WorkIntentParser.progressQuery(input) {
                inputFocused = false
                let answer = WorkInbox.shared.progress(input, source: source, todos: todos, diary: diary)
                model.recordProgress(input, answer: answer, source: source, in: thread)
                return
            }
        }
        let text = input
        let attachments = composer.readyItems
        input = ""
        inputFocused = false
        activeBubbleMenuID = nil
        send(text, attachments: attachments, fromDraft: true)
    }

    private func send(_ text: String, attachments: [ComposedAttachment] = [], fromDraft: Bool = false) {
        let draft = model.draft
        guard !isSending, !model.isThinking else {
            draft.append(text)
            shareNotice = "鲸还在回复，新问题已放进输入框。"
            return
        }
        activeBubbleMenuID = nil
        continuingMessageID = nil
        // 新回复的稳定占位行：思考 → 流式 → 定稿始终同一个 id / 同一个气泡
        pendingAssistantID = UUID()
        pendingAssistantBaseCount = model.messages.count
        pendingAssistantDate = Date()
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
            // 带附件的提问仍然留在本地管线——云端只是文本通道，
            // 读图片、读 PDF、写待办这些只在本机成立。
            if cloudConfig.preferCloudForChat, cloudConfig.isReady,
               attachments.isEmpty,
               !outgoing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let endpoint = cloudConfig.endpoint {
                do {
                    try await model.sendViaCloud(outgoing, client: CloudBridgeClient(endpoint: endpoint), workSource: router.askContext.workSource)
                    return
                } catch {
                    guard !Task.isCancelled, hasKey else {
                        draft.append(text)
                        if let quote { draft.quote = quote }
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
        activeBubbleMenuID = nil
        continuingMessageID = message.id
        model.sendTask = Task { @MainActor in
            defer {
                model.sendTask = nil
                if continuingMessageID == message.id { continuingMessageID = nil }
            }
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

    /// 贴底统一入口（流式增量默认只发 40ms 首滚，不取消结构性事件的 300ms 落定补滚）。
    ///
    /// 在 `.onChange` 里同步 `scrollTo` 时，刚追加的消息行还没进入布局、
    /// 键盘也还在收起，滚动会按上一帧的高度算，LazyVStack 对未测高的行只给估算值，
    /// 视口可能被滚出内容之外（真机反馈：发送后整屏只剩背景）。
    private func jumpToBottom(_ proxy: ScrollViewProxy) {
        jumpToBottom(proxy, settle: false)
    }

    /// 结构性事件传 settle: true：40ms 首滚 + 300ms 落定补滚，两路 Task 互不取消。
    private func jumpToBottom(_ proxy: ScrollViewProxy, settle: Bool) {
        bottomScrollTask?.cancel()
        bottomScrollTask = Task { @MainActor in
            await Task.yield()
            try? await Task.sleep(nanoseconds: 40_000_000)
            guard !Task.isCancelled else { return }
            proxy.scrollTo("bottom", anchor: .bottom)
        }
        guard settle else { return }
        bottomSettleTask?.cancel()
        bottomSettleGeneration += 1
        let generation = bottomSettleGeneration
        bottomSettleTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, bottomSettleGeneration == generation else { return }
            proxy.scrollTo("bottom", anchor: .bottom)
        }
    }

    /// 离开页面时取消全部在途贴底任务，避免对已销毁的 proxy 继续滚动
    private func cancelBottomScroll() {
        bottomScrollTask?.cancel()
        bottomScrollTask = nil
        bottomSettleTask?.cancel()
        bottomSettleTask = nil
        bottomSettleGeneration += 1
    }

    private func timeText(_ date: Date) -> String {
        Self.timeFormatter.string(from: date)
    }
}
