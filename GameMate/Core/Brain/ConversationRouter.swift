import Foundation

/// 进入对话的来源。只做标注，不参与业务判断；新增入口只加不删。
enum AskSource: String, Hashable {
    case dock
    case askLayer
    case siri
    case widget
    case deepLink
    case action
    case share
}

/// 用户此刻正在看的对象。
/// 字段与 `AskContext` 一一对应，不新造第二套上下文；空字段表示这一类没有。
struct AskReferent: Equatable {
    var itemTitle: String?
    var itemSubtitle: String?
    var itemURL: URL?
    var symbol: String?
    var stockName: String?
    var todoTitle: String?
    var musicTitle: String?
    var activitySummary: String?

    static func article(_ title: String, subtitle: String? = nil, url: URL? = nil) -> AskReferent {
        AskReferent(itemTitle: title, itemSubtitle: subtitle, itemURL: url)
    }

    static func stock(symbol: String, name: String? = nil) -> AskReferent {
        AskReferent(symbol: symbol, stockName: name)
    }

    static func todo(_ title: String) -> AskReferent {
        AskReferent(todoTitle: title)
    }

    static func song(_ title: String) -> AskReferent {
        AskReferent(musicTitle: title)
    }

    static func activity(_ summary: String) -> AskReferent {
        AskReferent(activitySummary: summary)
    }

    /// 从现有页面上下文取回 referent；整页没有正在看的对象时返回 nil。
    static func from(_ context: AskContext) -> AskReferent? {
        let referent = AskReferent(
            itemTitle: context.itemTitle,
            itemSubtitle: context.itemSubtitle,
            itemURL: context.itemURL,
            symbol: context.symbol,
            stockName: context.stockName,
            todoTitle: context.todoTitle,
            musicTitle: context.musicTitle,
            activitySummary: context.activitySummary
        )
        return referent.isEmpty ? nil : referent
    }

    var isEmpty: Bool {
        itemTitle == nil && itemSubtitle == nil && itemURL == nil
            && symbol == nil && stockName == nil && todoTitle == nil
            && musicTitle == nil && activitySummary == nil
    }

    func apply(to context: inout AskContext) {
        if let itemTitle { context.itemTitle = itemTitle }
        if let itemSubtitle { context.itemSubtitle = itemSubtitle }
        if let itemURL { context.itemURL = itemURL }
        if let symbol { context.symbol = symbol }
        if let stockName { context.stockName = stockName }
        if let todoTitle { context.todoTitle = todoTitle }
        if let musicTitle { context.musicTitle = musicTitle }
        if let activitySummary { context.activitySummary = activitySummary }
    }
}

/// 所有「进入对话」入口的统一请求。入口适配器只负责填这张表，
/// 页面上下文与提示词拼装统一落在 `ConversationRouter`。
struct AskRequest: Equatable {
    var prompt: String?
    var autoSend: Bool
    var source: AskSource
    var page: AppTab?
    var pageDetail: String?
    var referent: AskReferent?
    var conversationID: UUID?
    var metadata: [String: String]

    init(
        prompt: String? = nil,
        autoSend: Bool = false,
        source: AskSource,
        page: AppTab? = nil,
        pageDetail: String? = nil,
        referent: AskReferent? = nil,
        conversationID: UUID? = nil,
        metadata: [String: String] = [:]
    ) {
        self.prompt = prompt
        self.autoSend = autoSend
        self.source = source
        self.page = page
        self.pageDetail = pageDetail
        self.referent = referent
        self.conversationID = conversationID
        self.metadata = metadata
    }

    /// 空串 / 纯空白按「只打开对话」处理。
    var normalizedPrompt: String? {
        guard let prompt else { return nil }
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 由请求拼出页面上下文；什么都没带时返回 nil，保持 `AppRouter` 里的旧上下文。
    var resolvedContext: AskContext? {
        guard page != nil || referent != nil else { return nil }
        var context = AskContext(tab: page?.title ?? "", pageDetail: pageDetail)
        referent?.apply(to: &context)
        return context
    }

    // MARK: - 入口适配器（全部保持现有行为）

    /// Dock 轻点：只打开并聚焦输入框。
    static func dockTap(context: AskContext) -> AskRequest {
        request(source: .dock, prompt: nil, autoSend: false, context: context)
    }

    /// Dock 建议 / 快捷技能：autoSend 沿用现有值。
    static func dockSuggestion(prompt: String?, autoSend: Bool, context: AskContext) -> AskRequest {
        request(source: .dock, prompt: prompt, autoSend: autoSend, context: context)
    }

    /// Siri `AskWhaleIntent`：带了问题就直接发，没带只打开输入框。
    static func siri(prompt: String?, context: AskContext) -> AskRequest {
        let normalized = prompt?.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = (normalized?.isEmpty == false) ? normalized : nil
        return request(
            source: .siri,
            prompt: text,
            autoSend: text != nil,
            context: context,
            metadata: ["channel": "siri"]
        )
    }

    /// `gamemate://ask` 深链：`?prompt=` 缺省时只打开对话；
    /// `?source=widget` 是新增字段，老链接不受影响。
    static func deepLink(_ url: URL, context: AskContext) -> AskRequest? {
        guard let route = GameMateDeepLink.route(for: url),
              case .ask(let prompt) = route else { return nil }
        return request(
            source: source(from: url),
            prompt: prompt,
            autoSend: false,
            context: context,
            metadata: ["url": url.absoluteString]
        )
    }

    /// 通知 / 工具动作等直接打开对话的入口。
    static func action(prompt: String?, autoSend: Bool, context: AskContext) -> AskRequest {
        request(source: .action, prompt: prompt, autoSend: autoSend, context: context)
    }

    /// 页面内「问鲸」卡片：带页面上下文打开 Ask 层。
    static func pageEntry(prompt: String?, autoSend: Bool, context: AskContext) -> AskRequest {
        request(source: .askLayer, prompt: prompt, autoSend: autoSend, context: context)
    }

    /// 已打开的 Ask 层里执行快捷技能：只补 prompt / autoSend，不再开新页面。
    static func quickSkill(prompt: String?, autoSend: Bool) -> AskRequest {
        AskRequest(prompt: prompt, autoSend: autoSend, source: .askLayer)
    }

    /// 通知点击（简报）等无深链参数的内部门口：保持当前上下文不动。
    static func notification(_ channel: String) -> AskRequest {
        AskRequest(source: .deepLink, metadata: ["channel": channel])
    }

    // MARK: - 私有

    private static func request(
        source: AskSource,
        prompt: String?,
        autoSend: Bool,
        context: AskContext,
        metadata: [String: String] = [:]
    ) -> AskRequest {
        AskRequest(
            prompt: prompt,
            autoSend: autoSend,
            source: source,
            page: AppTab(title: context.tab),
            pageDetail: context.pageDetail,
            referent: AskReferent.from(context),
            metadata: metadata
        )
    }

    /// 深链里的 `source` 只认已知来源；缺省/未知都按普通深链处理。
    private static func source(from url: URL) -> AskSource {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let item = components.queryItems?.first(where: { $0.name.lowercased() == "source" }),
              let value = item.value else { return .deepLink }
        return AskSource(rawValue: value.lowercased()) ?? .deepLink
    }
}

extension AppTab {
    init?(title: String) {
        if title == "鲸" {
            self = .whale
            return
        }
        guard let tab = Self.allCases.first(where: { $0.title == title }) else { return nil }
        self = tab
    }
}

/// 对话的唯一入口：请求 → AskContext → 现有 Ask 层 / AssistantViewModel。
/// 这里不重写会话、提示词或工具逻辑，只把「打开对话」统一成一条路。
@MainActor
enum ConversationRouter {
    static func open(_ request: AskRequest) {
        let router = AppRouter.shared
        let context = request.resolvedContext
        let prompt = request.normalizedPrompt

        // 续接指定会话时走 Seed，让 Ask 层消费后切换；其余保持原有 openAsk 语义：
        // 有 context 才覆盖页面上下文，没 context 就沿用当前上下文。
        if let conversationID = request.conversationID {
            router.openAsk(seed: AskSeed(
                prompt: prompt,
                autoSend: request.autoSend,
                context: context ?? router.askContext,
                conversationID: conversationID
            ))
        } else {
            router.openAsk(prompt: prompt, context: context, autoSend: request.autoSend)
        }
    }
}
