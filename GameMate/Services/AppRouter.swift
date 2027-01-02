import Foundation
import Observation

/// 底栏按 allCases 排列。问鲸以全屏打开，保留来源页和滚动位置。
enum AppTab: String, Hashable, CaseIterable, Identifiable {
    case home
    case discover
    case whale
    case actions
    case notes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "今天"
        case .discover: return "探索"
        case .whale: return "问鲸"
        case .actions: return "行动"
        case .notes: return "足迹"
        }
    }

    /// 未选中：线性图标
    var icon: String {
        switch self {
        case .home: return "sun.max"
        case .discover: return "square.grid.2x2"
        case .whale: return "text.bubble"
        case .actions: return "checkmark.square"
        case .notes: return "book.closed"
        }
    }

    /// 选中：同义填充图标
    var selectedIcon: String {
        switch self {
        case .home: return "sun.max.fill"
        case .discover: return "square.grid.2x2.fill"
        case .whale: return "text.bubble.fill"
        case .actions: return "checkmark.square.fill"
        case .notes: return "book.closed.fill"
        }
    }

    /// 兼容旧截图脚本的「足迹 › 待办」，新脚本可直接传 -startTab actions。
    static func launchTab(in arguments: [String]) -> AppTab? {
        guard let index = arguments.firstIndex(of: "-startTab"),
              index + 1 < arguments.count,
              let tab = AppTab(rawValue: arguments[index + 1]) else { return nil }
        if tab == .notes, let segment = arguments.firstIndex(of: "-startSegment"),
           segment + 1 < arguments.count, arguments[segment + 1] == "todo" {
            return .actions
        }
        return tab
    }
}

/// 打开 Ask 层时带的一句话和上下文
struct AskSeed: Identifiable, Equatable {
    let id = UUID()
    var prompt: String?
    /// true = 直接发出去；false = 只填进输入框
    var autoSend: Bool = false
    var context: AskContext = .empty
    /// 指定对话时先续接。未指定时，独立事项创建对话，普通提问沿用当前对话。
    var conversationID: UUID? = nil
}

/// 全局导航状态。工具可以让 App 切页，用户点页签也写这里，
/// 所以两边看到的是同一个「当前在哪」。
@MainActor
@Observable
final class AppRouter {
    static let shared = AppRouter()

    var tab: AppTab = .home

    // MARK: - 全屏 Ask 页面

    /// Ask 对话是否展开（全屏单页）
    private(set) var askPresented = false
    /// 这次打开要带给助手的上下文；关闭后仍保留，避免下次打开丢上下文
    private(set) var askContext: AskContext = .empty
    /// 打开时要发的话（一次性消费）
    var pendingAskSeed: AskSeed?
    var focusAskInput = false

    /// 助手让 App 打开股票页时，切到「今天」并弹出股票面板
    var pendingStockOpen = false
    /// 点任务结果通知后，切到今天并打开主动消息中心
    var pendingProactiveOpen = false
    /// 打开轻记录（深链 capture / 快捷动作）
    var pendingLightRecordOpen = false
    /// 点通知/菜单后打开记忆页
    var pendingMemoryOpen = false
    /// 快捷指令、消息卡片跳转后，由目标页定位并清空。
    var pendingWorkTodoID: UUID?
    var pendingDiaryEntryID: UUID?
    /// 每加一次表示「现在要打开全屏通话」，由根视图统一弹出
    var callRequest = 0
    var callContext: AskContext { voiceSession?.context ?? .empty }
    var voiceSession: VoiceCallWork?
    var voiceReport: VoiceCallRecord?
    /// 重复点击当前 Tab 时递增，页面据此滚回顶部
    var tabReselect = 0

    // MARK: - gamemate:// 深链动作（由 RootView / Dashboard 消费）
    //
    // 通知深链仍然走 pendingLightRecordOpen 等字段，这里只新增自己的标记，两边互不覆盖。


    // MARK: - Phase 3：简报收件箱 / 本地资料库
    //
    // 两条都由今天页承接，保留深链原有的返回路径。

    /// 简报通知 / `gamemate://inbox` 深链：由 `DashboardView` 消费后弹出收件箱
    var pendingBriefingOpen = false
    /// 资料库深链要打开的具体文档 id；nil 表示只打开资料库列表
    var pendingKnowledgeDocumentID: String?
    /// 是否要打开资料库页（设置页 / 我们页 / 工具深链都走这里）
    var pendingKnowledgeOpen = false

    // MARK: - 系统分享扩展（Phase 2）
    //
    // 分享扩展把载荷写进 App Group 共享目录，再用 `gamemate://share?id=<uuid>` 拉起本 App；
    // 免签 / 无 App Group 时退化成 `gamemate://share?action=…&url=…&text=…` 的短链接。
    // 两条路径都由 `handleShare(_:)` 归一成同一个 `pendingSharePayload`，界面侧不用分类讨论。

    /// 待消费的分享载荷（全屏对话页打开后读取并清空）
    var pendingSharePayload: SharePayload?
    /// 与 `pendingSharePayload` 配套的图片原件：
    /// `ShareInboxStore.consume` 会连同共享目录里的图片一起删掉，
    /// 所以进聊天链路前先把字节读进内存，交给附件 composer 再释放。
    var pendingShareImageData: Data?
    /// 这条分享没读到内容时的一句实话，界面侧展示后可清空
    var pendingShareNotice: String?

    private static let lastTabKey = "app.lastTab"
    /// 「这次启动还没渲染出首帧」的标记，正常启动后由根视图清掉。
    /// 下次启动发现它还在 = 上一次崩在启动路径上（或被杀在半路），
    /// 这时把页签降级回「今天」，避免「装上就启动即闪退、怎么点都打不开」的死循环。
    private static let bootMarkerKey = "app.bootMarker"
    private static let launchCrashKey = "app.launchCrashCount"

    /// 上一次启动是不是没走到首帧就没了（诊断用）
    private(set) var recoveredFromLaunchCrash = false

    /// 创建不连接宿主窗口的独立路由，不修改上次启动的标签。
    init(startingAt tab: AppTab) { self.tab = tab }

    private init() {
        let defaults = UserDefaults.standard
        let recovered = defaults.string(forKey: Self.bootMarkerKey) != nil
        recoveredFromLaunchCrash = recovered
        defaults.set(UUID().uuidString, forKey: Self.bootMarkerKey)
        if recovered {
            defaults.set(defaults.integer(forKey: Self.launchCrashKey) + 1, forKey: Self.launchCrashKey)
        }

        let arguments = ProcessInfo.processInfo.arguments
        if let tab = AppTab.launchTab(in: arguments) {
            if tab == .whale {
                self.tab = .home
                askPresented = true
            } else {
                self.tab = tab
            }
        } else if recovered {
            // 上次启动没活到首帧：这次先落到「今天」，先把 App 救回来
            self.tab = .home
            defaults.removeObject(forKey: Self.lastTabKey)
        } else if let raw = defaults.string(forKey: Self.lastTabKey),
                  let saved = AppTab(rawValue: raw) {
            // 老版本可能存的是 "assistant" 或 "whale"，rawValue 解不出就回落到今天
            if saved == .whale {
                self.tab = .home
                askPresented = true
            } else {
                self.tab = saved
            }
        }

        // CI 截图用：直接展开 Ask 层
        if arguments.contains("-openAsk") {
            askPresented = true
        }
    }

    /// 首帧渲染完成后调用：清掉启动标记，下次启动照常恢复上次页签
    func markLaunchCompleted() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Self.bootMarkerKey)
        defaults.removeObject(forKey: Self.launchCrashKey)
    }

    /// 记下用户停在哪一页，下次启动直接回来
    func rememberTab() {
        UserDefaults.standard.set(tab.rawValue, forKey: Self.lastTabKey)
    }

    func requestCall(context: AskContext? = nil) {
        if let active = voiceSession {
            active.isMinimized = false
            callRequest += 1
            return
        }
        // 请求和会话同步建立，避免挂断后收到了迟到的视图更新而创建空通话。
        voiceSession = VoiceCallWork(context: context ?? askContext)
        callRequest += 1
    }

    func finishCall() {
        voiceSession = nil
    }

    func openAsk(prompt: String? = nil, context: AskContext? = nil, autoSend: Bool = false) {
        if let context { askContext = context }
        if let prompt {
            pendingAskSeed = AskSeed(prompt: prompt, autoSend: autoSend, context: context ?? askContext)
        }
        askPresented = true
    }

    func openAsk(seed: AskSeed) {
        askContext = seed.context
        pendingAskSeed = seed
        askPresented = true
    }

    func closeAsk() {
        focusAskInput = false
        askPresented = false
        pendingAskSeed = nil
        if askContext.workSource != nil {
            askContext.removeChip("item")
            askContext.removeChip("todo")
        }
    }

    /// 上下文 chip 被点删时改这里，下次提问就只带剩下的
    func updateAskContext(_ context: AskContext) {
        askContext = context
    }

    /// 当前所见页面：鲸全屏对话打开时，底栏选中「鲸」，底层仍保留原页面
    var activeTab: AppTab {
        askPresented ? .whale : tab
    }

    /// 切到某个一级页面；切到「鲸」等价于打开全屏对话
    func select(_ tab: AppTab) {
        if tab == .whale {
            if askPresented {
                tabReselect += 1
            } else {
                openAsk()
            }
            return
        }
        if askPresented {
            closeAsk()
        }
        if self.tab == tab {
            tabReselect += 1
        } else {
            self.tab = tab
            rememberTab()
        }
    }

    // MARK: - 深链

    /// 统一入口：`gamemate://today|ask|capture|actions|footprint|ritual|memory|action/<id>`
    /// 以及实时活动用的 `complete-one-thing` / `end-focus`。
    /// 返回 false 时调用方什么都不做，坏链接不会把用户带离当前页面。
    @discardableResult
    func handle(_ url: URL) -> Bool {
        // `gamemate-cloud://pair…` 先分流：它要是能解析成配对信息就直接落地，
        // 不往下走原有的 `gamemate://` 路由表（那里没有它，也不该有）。
        if handleCloudPairing(url) { return true }

        // `gamemate://share…` 先在这里分流：它既可能是一条只带 id 的短链接
        // （内容在共享目录里），也可能是把短文本/URL 编进参数的无 App Group 兜底链接。
        if SharePayloadLink.isShareLink(url) {
            return handleShare(url)
        }

        guard let route = GameMateDeepLink.route(for: url) else { return false }

        switch route {
        case .today:
            select(.home)

        case .ask:
            select(.home)
            if let request = AskRequest.deepLink(url, context: askContext) {
                ConversationRouter.open(request)
            }

        case .capture:
            select(.home)
            pendingLightRecordOpen = true

        case .footprint:
            select(.notes)

        case .actions:
            select(.actions)

        case .ritual:
            // 旧仪式深链安全回退到今天
            select(.home)

        case .memory:
            // 深链入口统一落到今天页，再由根视图弹出记忆中心。
            select(.home)
            pendingMemoryOpen = true

        case .action(let id):
            let result = ActionDispatcher.dispatch(
                id: id,
                context: ActionContext(tab: tab, origin: .chat)
            )
            apply(result)

        case .completeOneThing, .endFocus:
            // 实时活动已下线：旧深链安全回退到今天
            select(.home)

        case .inbox:
            // 简报收件箱：落在今天页，由页内承接后弹出全屏收件箱
            select(.home)
            pendingBriefingOpen = true

        case .knowledge(let documentID):
            select(.home)
            pendingKnowledgeDocumentID = documentID
            pendingKnowledgeOpen = true
        }
        return true
    }

    /// 把分发器的统一结果落回现有导航字段；未知 id 的 no-op 什么也不做。
    private func apply(_ result: ActionDispatchResult) {
        switch result {
        case .completed, .failed, .noop:
            break

        case .openPage(let page):
            switch page {
            case .tab(let target):
                select(target)
            case .ask(let prompt, let autoSend):
                select(.home)
                ConversationRouter.open(AskRequest.action(
                    prompt: prompt,
                    autoSend: autoSend,
                    context: askContext
                ))
            }

        case .needsInput(let input):
            switch input {
            case .quickCapture:
                select(.home)
                pendingLightRecordOpen = true
            case .seedPrompt(let text):
                select(.home)
                ConversationRouter.open(AskRequest.action(
                    prompt: text,
                    autoSend: false,
                    context: askContext
                ))
            }
        }
    }

    /// 工具 / 界面想让资料库弹出来（不带具体文档）
    func openKnowledgeBase(documentID: String? = nil) {
        pendingKnowledgeDocumentID = documentID
        pendingKnowledgeOpen = true
    }

    /// 通知或深链要让收件箱弹出来
    func openBriefingInbox() {
        pendingBriefingOpen = true
    }

    // MARK: - Phase 4：云端引擎配对深链
    //
    // `gamemate-cloud://pair?v=1&host=…&port=…&token=…&sha256=…`
    // 以及兼容写法 `gamemate://cloud-pair?…`（沿用已有 scheme，不新增路由表条目）。
    // 这里只做「解析 → 存进 Keychain + 本地配置 → 留一句提示」，
    // 不主动联网、不改任何现有导航字段，坏链接原样返回 false。

    /// 配对落地后留给界面的一句提示（`AssistantView` 消费后置空）
    var pendingCloudNotice: String?

    @discardableResult
    func handleCloudPairing(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased() ?? ""
        let host = url.host?.lowercased() ?? ""
        let path = url.path.lowercased()

        let isPrimary = scheme == CloudPairingParser.scheme
            && (host.isEmpty || host == "pair")
        let isAlternate = scheme == CloudPairingParser.alternateScheme
            && (host == CloudPairingParser.alternateHost
                || path.hasSuffix(CloudPairingParser.alternatePathSuffix))
        guard isPrimary || isAlternate else { return false }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return false
        }

        switch CloudPairingParser.parse(components: components) {
        case .success(let pairing):
            let config = CloudBridgeConfig.shared
            guard config.apply(pairing) else {
                pendingCloudNotice = "凭据没能存进钥匙串，去设置里手动填一次。"
                return true
            }
            pendingCloudNotice = "云端引擎已配对：\(pairing.endpointText)"
            return true

        case .failure(let error):
            // 链接确实是想配对，只是内容不对：说清楚原因，别让用户以为没反应
            if error != .notAPairingLink {
                pendingCloudNotice = error.userMessage
                return true
            }
            return false
        }
    }

    // MARK: - 分享扩展

    /// 消费一条 `gamemate://share…`：读共享目录（有就删，只消费一次），
    /// 读不到再退回链接里的内容参数；两者都没有只打开对话页 + 一句实话，绝不白屏。
    @discardableResult
    func handleShare(_ url: URL) -> Bool {
        guard SharePayloadLink.isShareLink(url) else { return false }

        var payload: SharePayload?
        var inlineImageData: Data?
        if let id = SharePayloadLink.payloadID(from: url) {
            let inbox = ShareInboxStore.appGroup()
            // 先读出图片字节，再 consume：consume 会把 JSON 和图片原件一起删掉。
            if let pending = inbox.load(id: id), let imagePath = pending.imageRelativePath {
                inlineImageData = inbox.imageData(for: imagePath)
            }
            payload = inbox.consume(id: id)
            // 顺手清掉一天前的残留，扩展被杀在半路也不会永久留垃圾
            inbox.prune()
        }
        if payload == nil {
            payload = SharePayloadLink.payload(from: url)
        }

        // Phase 3：「存进资料库」是本地动作，不进对话、不发给模型。
        // 写库成功后由 `KnowledgeLibrary` 落一条 4 秒可撤销收据，用户当场能撤回。
        if let payload, payload.action == .keepInLibrary {
            let library = KnowledgeLibrary.shared
            // 资料库写盘已经离开主线程：这里先返回 true（深链已消费），
            // 等后台入库完成后再更新提示，界面不会被磁盘 I/O 卡住。
            Task { @MainActor in
                if let outcome = await library.importSharePayload(payload) {
                    if !outcome.isNew {
                        ActionReceiptStore.shared.record(
                            action: "knowledge.add",
                            target: outcome.document.title,
                            summary: outcome.receiptSummary,
                            undoable: false
                        )
                    }
                    pendingShareNotice = nil
                } else {
                    pendingShareNotice = library.lastError ?? "这条分享没能存进资料库，可以复制链接后直接粘进对话。"
                    select(.home)
                    openAsk()
                }
            }
            return true
        }

        // 先放图片副本，再放载荷：界面按 `pendingSharePayload` 的 id 触发消费，
        // 触发时图片数据已经就位。
        pendingShareImageData = payload == nil ? nil : inlineImageData
        pendingSharePayload = payload
        if payload == nil {
            pendingShareNotice = "这条分享没读到内容，可以复制链接后直接粘进对话。"
        }

        // 全屏对话页是分享的唯一落点：自动打开，用户不用再找一遍入口
        select(.home)
        openAsk()
        return true
    }
}
