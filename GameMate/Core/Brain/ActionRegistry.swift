import Foundation

/// 快捷动作能出现的入口。注册表按这个维度给各端取列表。
enum ActionScope: String, CaseIterable, Identifiable, Hashable {
    case chat
    case dock
    case today
    case siri
    case widget

    var id: String { rawValue }
}

/// 轻记录类型。Core 只描述执行语义，映射到 `QuickCaptureSheet.Kind` 由视图层负责。
enum ActionCaptureKind: String, Equatable, Hashable {
    case note
    case win
}

/// 执行入口标识。分发器只认这些标识，真正业务仍落在现有 Service。
enum ActionExecution: Equatable {
    case quickCapture(ActionCaptureKind)
    case toggleFocus
    case dailyWin
    case captureEntry
    case seedSkill
    case sendSkill
    case ask(prompt: String?, autoSend: Bool)
    case openTab(AppTab)
    case ritual
    case completeOneThing
    case endFocus
}

/// Dock 建议的文案模板。`{todo}` / `{todoShort}` / `{item}` / `{itemShort}` / `{detail}`
/// 在渲染时替换；`legacyID` 保留现有 Dock 建议 id，避免内部 id 变化影响既有测试与埋点。
struct ActionDockTemplate: Equatable {
    let legacyID: String
    let titleTemplate: String
    let promptTemplate: String
    let autoSend: Bool
}

/// 一条快捷动作的完整定义。
struct ActionDefinition: Identifiable, Equatable {
    let id: String
    let title: String
    let symbol: String
    let keywords: [String]
    let scopes: Set<ActionScope>
    /// 需要用户补充的参数说明；nil 表示点一下直接执行。
    let parameterHint: String?
    let execution: ActionExecution
    let dock: ActionDockTemplate?

    init(
        id: String,
        title: String,
        symbol: String,
        keywords: [String],
        scopes: Set<ActionScope>,
        parameterHint: String? = nil,
        execution: ActionExecution,
        dock: ActionDockTemplate? = nil
    ) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.keywords = keywords
        self.scopes = scopes
        self.parameterHint = parameterHint
        self.execution = execution
        self.dock = dock
    }
}

/// Dock 建议的页面选择：今天页有没有待办、探索页有没有正在看的条目。
enum ActionDockPage: Equatable {
    case home(hasTodo: Bool)
    case discover(hasItem: Bool)
    case notes
}

/// 所有快捷动作的单一来源：静态定义 + 按 id 精确查找 + 按 scope 取列表。
enum ActionRegistry {
    /// 命名空间：系统动作 `action.*`，技能 `skill.*`。
    enum ID {
        static let openToday = "action.openToday"
        static let openAsk = "action.openAsk"
        static let openFootprint = "action.openFootprint"
        static let openRitual = "action.openRitual"

        static let quickNote = "action.quickNote"
        static let focus25 = "action.focus25"
        static let dailyWin = "action.dailyWin"

        static let captureEntry = "action.captureEntry"
        static let completeOneThing = "action.completeOneThing"
        static let endFocus = "action.endFocus"

        static let dockNextTodo = "action.dock.nextTodo"
        static let dockPlanToday = "action.dock.planToday"
        static let dockCaptureStatus = "action.dock.captureStatus"
        static let dockTodaySteps = "action.dock.todaySteps"
        static let dockSummarizeItem = "action.dock.summarizeItem"
        static let dockItemWorth = "action.dock.itemWorth"
        static let dockFilterItemFeed = "action.dock.filterItemFeed"
        static let dockFilterPageFeed = "action.dock.filterPageFeed"
        static let dockGithubTrending = "action.dock.githubTrending"
        static let dockHotSearch = "action.dock.hotSearch"
        static let dockWeekReview = "action.dock.weekReview"
        static let dockDayFootprint = "action.dock.dayFootprint"
        static let dockCaptureDay = "action.dock.captureDay"

        static let skillPrefix = "skill."
    }

    static let all: [ActionDefinition] = systemActions + dockDefinitions + builtinSkillActions

    private static let index: [String: ActionDefinition] = {
        var result: [String: ActionDefinition] = [:]
        for action in all {
            result[action.id] = action
        }
        return result
    }()

    /// 按 id 精确查找；未知 id 返回 nil。
    static func definition(id: String) -> ActionDefinition? {
        index[id]
    }

    /// 当前页面该给哪 3 条 Dock 建议。文案渲染仍交给调用方。
    static func dockActions(for page: ActionDockPage) -> [ActionDefinition] {
        let ids: [String]
        switch page {
        case .home(hasTodo: true):
            ids = [ID.dockNextTodo, ID.dockCaptureStatus, ID.dockTodaySteps]
        case .home(hasTodo: false):
            ids = [ID.dockPlanToday, ID.dockCaptureStatus, ID.dockTodaySteps]
        case .discover(hasItem: true):
            ids = [ID.dockSummarizeItem, ID.dockItemWorth, ID.dockFilterItemFeed]
        case .discover(hasItem: false):
            ids = [ID.dockFilterPageFeed, ID.dockGithubTrending, ID.dockHotSearch]
        case .notes:
            ids = [ID.dockWeekReview, ID.dockDayFootprint, ID.dockCaptureDay]
        }
        return ids.compactMap { definition(id: $0) }
    }

    // MARK: - 技能映射

    /// 技能在注册表里的 id：沿用用户 id，只加 `skill.` 前缀，避免与系统动作撞名。
    static func skillID(for skill: QuickSkill) -> String {
        ID.skillPrefix + skill.id
    }

    /// 从 `skill.*` 还原用户 id；不是技能 id 时返回 nil。
    static func rawSkillID(from actionID: String) -> String? {
        guard actionID.hasPrefix(ID.skillPrefix) else { return nil }
        let raw = String(actionID.dropFirst(ID.skillPrefix.count))
        return raw.isEmpty ? nil : raw
    }

    /// 自定义技能按需生成定义；内置技能也走同一套映射。
    static func skillDefinition(for skill: QuickSkill) -> ActionDefinition {
        var keywords = [skill.name]
        let summary = skill.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !summary.isEmpty { keywords.append(summary) }
        return ActionDefinition(
            id: skillID(for: skill),
            title: skill.name,
            symbol: skill.symbol,
            keywords: keywords,
            scopes: [.chat],
            parameterHint: skill.needsSubject ? skill.placeholder : nil,
            execution: skill.needsSubject ? .seedSkill : .sendSkill
        )
    }

    // MARK: - 静态定义

    private static let systemActions: [ActionDefinition] = [
        ActionDefinition(
            id: ID.openToday,
            title: "打开今天",
            symbol: "sun.max.fill",
            keywords: ["今天", "首页"],
            scopes: [.chat, .widget],
            execution: .openTab(.home)
        ),
        ActionDefinition(
            id: ID.openAsk,
            title: "问鲸",
            symbol: "bubble.left.and.bubble.right.fill",
            keywords: ["问", "对话"],
            scopes: [.chat, .widget],
            execution: .ask(prompt: nil, autoSend: false)
        ),
        ActionDefinition(
            id: ID.openFootprint,
            title: "打开足迹",
            symbol: "book.closed.fill",
            keywords: ["足迹", "日记", "记录"],
            scopes: [.chat, .widget],
            execution: .openTab(.notes)
        ),
        ActionDefinition(
            id: ID.openRitual,
            title: "打开仪式",
            symbol: "sparkles",
            keywords: ["仪式", "早间", "晚间"],
            scopes: [.chat],
            execution: .ritual
        ),
        ActionDefinition(
            id: ID.quickNote,
            title: "记一笔",
            symbol: "square.and.pencil",
            keywords: ["记", "轻记录", "一笔"],
            scopes: [.today],
            execution: .quickCapture(.note)
        ),
        ActionDefinition(
            id: ID.focus25,
            title: "专注 25 分",
            symbol: "timer",
            keywords: ["专注", "计时", "25 分钟"],
            scopes: [.today],
            execution: .toggleFocus
        ),
        ActionDefinition(
            id: ID.dailyWin,
            title: "今日小胜",
            symbol: "flag.fill",
            keywords: ["小胜", "完成", "待办"],
            scopes: [.today],
            execution: .dailyWin
        ),
        ActionDefinition(
            id: ID.captureEntry,
            title: "记一句",
            symbol: "square.and.pencil",
            keywords: ["记", "速记", "微日记"],
            scopes: [.siri],
            parameterHint: "想记下的一句话",
            execution: .captureEntry
        ),
        ActionDefinition(
            id: ID.completeOneThing,
            title: "完成今天那件事",
            symbol: "checkmark.circle.fill",
            keywords: ["完成", "一件事", "小组件"],
            scopes: [.siri, .widget],
            execution: .completeOneThing
        ),
        ActionDefinition(
            id: ID.endFocus,
            title: "收起专注",
            symbol: "timer",
            keywords: ["专注", "收起", "小组件"],
            scopes: [.widget],
            execution: .endFocus
        )
    ]

    private static let dockDefinitions: [ActionDefinition] = [
        ActionDefinition(
            id: ID.dockNextTodo,
            title: "先做下一件待办",
            symbol: "checklist",
            keywords: ["待办", "下一步"],
            scopes: [.dock],
            execution: .ask(prompt: nil, autoSend: true),
            dock: ActionDockTemplate(
                legacyID: "home-next",
                titleTemplate: "先做「{todoShort}」",
                promptTemplate: "帮我把「{todo}」拆成两步，先告诉我第一步现在就能做什么。",
                autoSend: true
            )
        ),
        ActionDefinition(
            id: ID.dockPlanToday,
            title: "帮我安排今天",
            symbol: "calendar.badge.clock",
            keywords: ["今天", "安排"],
            scopes: [.dock],
            execution: .ask(prompt: nil, autoSend: true),
            dock: ActionDockTemplate(
                legacyID: "home-plan",
                titleTemplate: "帮我安排今天",
                promptTemplate: "帮我安排今天，先给最重要的一两件事。",
                autoSend: true
            )
        ),
        ActionDefinition(
            id: ID.dockCaptureStatus,
            title: "记一笔今天的状态",
            symbol: "square.and.pencil",
            keywords: ["记", "状态", "今天"],
            scopes: [.dock],
            execution: .ask(prompt: nil, autoSend: false),
            dock: ActionDockTemplate(
                legacyID: "home-capture",
                titleTemplate: "记一笔今天的状态",
                promptTemplate: "我想记一笔今天的状态，先问我一句。",
                autoSend: false
            )
        ),
        ActionDefinition(
            id: ID.dockTodaySteps,
            title: "今天走了多少",
            symbol: "figure.walk",
            keywords: ["步数", "今天", "活动"],
            scopes: [.dock],
            execution: .ask(prompt: nil, autoSend: true),
            dock: ActionDockTemplate(
                legacyID: "home-activity",
                titleTemplate: "今天走了多少",
                promptTemplate: "我今天走了多少？现在适合起来走走吗？",
                autoSend: true
            )
        ),
        ActionDefinition(
            id: ID.dockSummarizeItem,
            title: "总结正在看的条目",
            symbol: "doc.text",
            keywords: ["总结", "条目", "探索"],
            scopes: [.dock],
            execution: .ask(prompt: nil, autoSend: true),
            dock: ActionDockTemplate(
                legacyID: "discover-summary",
                titleTemplate: "总结「{itemShort}」",
                promptTemplate: "帮我总结一下「{item}」的重点，三句话以内。",
                autoSend: true
            )
        ),
        ActionDefinition(
            id: ID.dockItemWorth,
            title: "这条值得看吗",
            symbol: "eye",
            keywords: ["值得", "判断", "探索"],
            scopes: [.dock],
            execution: .ask(prompt: nil, autoSend: true),
            dock: ActionDockTemplate(
                legacyID: "discover-worth",
                titleTemplate: "这条值得看吗",
                promptTemplate: "「{item}」值得我花时间看吗？给我一个明确判断。",
                autoSend: true
            )
        ),
        ActionDefinition(
            id: ID.dockFilterItemFeed,
            title: "帮我筛今天的资讯",
            symbol: "sparkles",
            keywords: ["筛选", "资讯", "兴趣"],
            scopes: [.dock],
            execution: .ask(prompt: nil, autoSend: true),
            dock: ActionDockTemplate(
                legacyID: "discover-filter",
                titleTemplate: "帮我筛今天的资讯",
                promptTemplate: "按我的兴趣筛一下今天的资讯，只留 3 条最值得看的。",
                autoSend: true
            )
        ),
        ActionDefinition(
            id: ID.dockFilterPageFeed,
            title: "帮我筛 3 条最值得看的",
            symbol: "sparkles",
            keywords: ["筛选", "资讯", "兴趣"],
            scopes: [.dock],
            execution: .ask(prompt: nil, autoSend: true),
            dock: ActionDockTemplate(
                legacyID: "discover-filter",
                titleTemplate: "帮我筛 3 条最值得看的",
                promptTemplate: "按我的兴趣筛一下今天的{detail}，只留 3 条最值得看的，并说明为什么。",
                autoSend: true
            )
        ),
        ActionDefinition(
            id: ID.dockGithubTrending,
            title: "今天 GitHub 有什么值得看",
            symbol: "chevron.left.forwardslash.chevron.right",
            keywords: ["GitHub", "Trending", "项目"],
            scopes: [.dock],
            execution: .ask(prompt: nil, autoSend: true),
            dock: ActionDockTemplate(
                legacyID: "discover-github",
                titleTemplate: "今天 GitHub 有什么值得看",
                promptTemplate: "今天 GitHub Trending 里有什么和我相关的项目？挑两个说重点。",
                autoSend: true
            )
        ),
        ActionDefinition(
            id: ID.dockHotSearch,
            title: "热搜里有什么和我相关",
            symbol: "flame",
            keywords: ["热搜", "微博", "知乎"],
            scopes: [.dock],
            execution: .ask(prompt: nil, autoSend: true),
            dock: ActionDockTemplate(
                legacyID: "discover-hot",
                titleTemplate: "热搜里有什么和我相关",
                promptTemplate: "今天的微博和知乎热搜里，有什么和我相关的？挑一条说。",
                autoSend: true
            )
        ),
        ActionDefinition(
            id: ID.dockWeekReview,
            title: "总结这周的进展",
            symbol: "chart.bar",
            keywords: ["周", "总结", "进展"],
            scopes: [.dock],
            execution: .ask(prompt: nil, autoSend: true),
            dock: ActionDockTemplate(
                legacyID: "notes-week",
                titleTemplate: "总结这周的进展",
                promptTemplate: "总结一下我这周的待办和日记，告诉我进展和卡住的地方。",
                autoSend: true
            )
        ),
        ActionDefinition(
            id: ID.dockDayFootprint,
            title: "整理今天的足迹",
            symbol: "figure.walk",
            keywords: ["今天", "足迹", "轨迹"],
            scopes: [.dock],
            execution: .ask(prompt: nil, autoSend: true),
            dock: ActionDockTemplate(
                legacyID: "notes-day",
                titleTemplate: "整理今天的{detail}",
                promptTemplate: "把我今天的轨迹整理成三句话，重点说活动、专注和未完成的事。",
                autoSend: true
            )
        ),
        ActionDefinition(
            id: ID.dockCaptureDay,
            title: "记一笔今天",
            symbol: "square.and.pencil",
            keywords: ["记", "今天", "足迹"],
            scopes: [.dock],
            execution: .ask(prompt: nil, autoSend: false),
            dock: ActionDockTemplate(
                legacyID: "notes-capture",
                titleTemplate: "记一笔今天",
                promptTemplate: "我想记一笔今天，先问我一句。",
                autoSend: false
            )
        )
    ]

    private static let builtinSkillActions: [ActionDefinition] = [
        skillAction(
            rawID: "builtin.github-deep-read",
            title: "深读 GitHub 仓库",
            symbol: "shippingbox.fill",
            keywords: ["GitHub", "仓库", "深读"],
            needsSubject: true,
            placeholder: "owner/repo 或 GitHub 链接"
        ),
        skillAction(
            rawID: "builtin.footprint-review",
            title: "今日足迹复盘",
            symbol: "figure.walk",
            keywords: ["足迹", "复盘", "步数"],
            needsSubject: false,
            placeholder: nil
        ),
        skillAction(
            rawID: "builtin.market-brief",
            title: "查行情与相关资讯",
            symbol: "chart.line.uptrend.xyaxis",
            keywords: ["行情", "股票", "资讯"],
            needsSubject: true,
            placeholder: "股票名、代码或板块"
        ),
        skillAction(
            rawID: "builtin.text-to-todos",
            title: "文字拆成待办",
            symbol: "checklist",
            keywords: ["文字", "待办", "拆分"],
            needsSubject: true,
            placeholder: "粘贴一段文字"
        ),
        skillAction(
            rawID: "builtin.game-review",
            title: "游戏评测与史低",
            symbol: "gamecontroller.fill",
            keywords: ["游戏", "评测", "史低"],
            needsSubject: true,
            placeholder: "游戏名"
        ),
        skillAction(
            rawID: "builtin.tech-compare",
            title: "技术方案对比",
            symbol: "square.split.2x2.fill",
            keywords: ["技术", "方案", "对比"],
            needsSubject: true,
            placeholder: "两个或多个方案，用逗号分隔"
        )
    ]

    private static func skillAction(
        rawID: String,
        title: String,
        symbol: String,
        keywords: [String],
        needsSubject: Bool,
        placeholder: String?
    ) -> ActionDefinition {
        ActionDefinition(
            id: ID.skillPrefix + rawID,
            title: title,
            symbol: symbol,
            keywords: keywords,
            scopes: [.chat],
            parameterHint: needsSubject ? placeholder : nil,
            execution: needsSubject ? .seedSkill : .sendSkill
        )
    }
}

/// Dock 建议的模板渲染：只做占位替换与 14 字截断，不引入第二套文案。
enum ActionTemplate {
    static func render(
        _ template: String,
        todo: String? = nil,
        item: String? = nil,
        detail: String? = nil
    ) -> String {
        var text = template
        if let todo {
            text = text.replacingOccurrences(of: "{todoShort}", with: shorten(todo))
            text = text.replacingOccurrences(of: "{todo}", with: todo)
        }
        if let item {
            text = text.replacingOccurrences(of: "{itemShort}", with: shorten(item))
            text = text.replacingOccurrences(of: "{item}", with: item)
        }
        if let detail {
            text = text.replacingOccurrences(of: "{detail}", with: detail)
        }
        return text
    }

    static func shorten(_ text: String, limit: Int = 14) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > limit ? String(trimmed.prefix(limit)) + "…" : trimmed
    }

    /// 占位符是否都已替换；没有替换完的模板不往 UI 上送。
    static func isResolved(_ text: String) -> Bool {
        !text.contains("{") && !text.contains("}")
    }
}