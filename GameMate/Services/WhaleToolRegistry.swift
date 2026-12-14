import Foundation

/// 鲸的标准工具注册表。
///
/// 把 App 内部已有的核心能力统一封装成 OpenAI 兼容的 `tools`：一份 schema、一个执行体、
/// 一个单工具超时、一套统一的错误 JSON。任何一家模型（DeepSeek / 智谱）或者纯文本降级
/// 都能走同一条路：支持 tool calling 就发 `specs`，不支持就什么都不发，绝不报错崩掉。
///
/// 这里只做「注册 + 分发 + 兜底」；真正的数据来自 GitHubService / WeatherService /
/// StockService / NewsService / ExperienceStore 等既有服务，不另造数据。
@MainActor
enum WhaleToolRegistry {
    /// 一次注册项：名字、过程卡上的标题、超时、schema、执行体
    struct Tool {
        let name: String
        let displayTitle: String
        let timeout: TimeInterval
        let spec: [String: Any]
        let run: @MainActor ([String: Any], ToolContext) async -> String
    }

    /// 单工具默认超时：12 秒。查得再久也不让对话卡死
    static let defaultTimeout: TimeInterval = 12

    /// 单轮最多几步「模型 → 工具 → 模型」，防死循环
    static let maxRounds = 5

    /// 9 个标准工具。前 3 个复用既有实现，其余是这一批新增的能力。
    /// Phase 3 追加第 10 个：`search_knowledge_base`（本机资料库检索）。
    static let all: [Tool] = [
        Tool(
            name: "web_search",
            displayTitle: "联网核实",
            timeout: 15,
            // 描述沿用 AssistantToolbox 里已经调好的那一份，避免两处口径漂移
            spec: AssistantToolbox.spec(named: "web_search"),
            run: { args, context in
                await AssistantToolbox.runExisting("web_search", args, context: context)
            }
        ),
        Tool(
            name: "github_repo_brief",
            displayTitle: "读取 GitHub README",
            timeout: 15,
            spec: function(
                name: "github_repo_brief",
                description: """
                查一个 GitHub 仓库的实据：仓库全名、地址、简介、主要语言、星数、标签、最近推送，以及 README 开头。
                用户给出仓库名 / owner/repo / 仓库链接，或者要你「深读」「介绍一下」某个开源项目时用它，别只看简介就下结论。
                查到的仓库会自动记为可点击来源。
                """,
                properties: [
                    "repo": ["type": "string", "description": "仓库名、owner/repo 或 GitHub 链接"] as [String: Any]
                ],
                required: ["repo"]
            ),
            run: { args, _ in await repoBrief(args) }
        ),
        Tool(
            name: "get_weather",
            displayTitle: "查天气",
            timeout: 12,
            spec: AssistantToolbox.spec(named: "get_weather"),
            run: { args, context in
                await AssistantToolbox.runExisting("get_weather", args, context: context)
            }
        ),
        Tool(
            name: "get_stock_quote",
            displayTitle: "查行情",
            timeout: 12,
            spec: function(
                name: "get_stock_quote",
                description: """
                查股票行情：大盘指数、某只股票的实时价格与涨跌幅、用户自选股、行业板块。
                股价、指数、涨跌幅一律用它，不要用 web_search 查行情。
                """,
                properties: [
                    "kind": [
                        "type": "string",
                        "enum": ["indices", "quote", "watchlist", "sectors"],
                        "description": "indices 大盘，quote 个股，watchlist 自选股，sectors 板块"
                    ] as [String: Any],
                    "symbol": ["type": "string", "description": "kind=quote 时填股票名或代码，例如 贵州茅台、600519"] as [String: Any]
                ],
                required: []
            ),
            run: { args, context in await stockQuote(args, context: context) }
        ),
        Tool(
            name: "get_discover_feed",
            displayTitle: "查探索页今日内容",
            timeout: 15,
            spec: function(
                name: "get_discover_feed",
                description: """
                查探索页的今日内容：GitHub 每日涨星 Top 10、游戏 / 大模型资讯、Steam 畅销榜、微博 / 知乎热榜、App Store 榜单。
                用户问「今天有什么值得看」「涨星最多的是哪些」「榜单前面是谁」时用它。
                """,
                properties: [
                    "kind": [
                        "type": "string",
                        "enum": ["github", "games", "llm", "steam", "weibo", "zhihu", "appFree", "appGrossing"],
                        "description": "要查哪一路内容"
                    ] as [String: Any],
                    "limit": ["type": "integer", "description": "条数，默认 10"] as [String: Any]
                ],
                required: ["kind"]
            ),
            run: { args, context in await discoverFeed(args, context: context) }
        ),
        Tool(
            name: "get_footprint_summary",
            displayTitle: "查今日步数与足迹",
            timeout: 12,
            spec: function(
                name: "get_footprint_summary",
                description: """
                查用户真实的本机数据：今天与近 N 天的步数、运动 / 骑行时长、久坐与放下手机时长、专注时长、
                未闭环话题数量、待办（今天到期 / 逾期）和最近写了几篇微日记。
                用户问「我今天走了多少步」「最近状态怎么样」「帮我复盘今天」时用它。
                只能读到多少就说多少，绝不编造数字。
                """,
                properties: [
                    "days": ["type": "integer", "description": "回溯天数，默认 7，最大 30"] as [String: Any]
                ],
                required: []
            ),
            run: { args, context in await footprintSummary(args, context: context) }
        ),
        Tool(
            name: "manage_todos",
            displayTitle: "查今日待办",
            timeout: 10,
            spec: function(
                name: "manage_todos",
                description: """
                看待办或新增、完成待办：
                - list / today：今天要做的和逾期的
                - overdue：只看逾期的
                - all：全部未完成
                - add：新增一条（可带截止时间，自然语言也行）
                - complete：按标题关键词把某条标记完成
                用户说「把这段存成待办」时可以省略 title，系统会取上一条回答。
                """,
                properties: [
                    "action": [
                        "type": "string",
                        "enum": ["list", "today", "overdue", "all", "add", "complete"]
                    ] as [String: Any],
                    "title": ["type": "string", "description": "add 时必填，待办内容"] as [String: Any],
                    "due": ["type": "string", "description": "add 的截止时间：明天下午三点、周五、2026-11-29 20:00"] as [String: Any],
                    "query": ["type": "string", "description": "complete 时用：待办标题或关键词"] as [String: Any]
                ],
                required: ["action"]
            ),
            run: { args, context in await manageTodos(args, context: context) }
        ),
        Tool(
            name: "manage_diary",
            displayTitle: "查近期微日记",
            timeout: 10,
            spec: function(
                name: "manage_diary",
                description: """
                看最近的微日记，或者追加一条轻记录到今天。
                - list：读最近 N 天（默认 7，最大 30）
                - add：把 text 写进今天（今天已写过就接在后面）
                只读时不要编造内容，也不要把原文整段念出来；写入会留 4 秒可撤销收据。
                """,
                properties: [
                    "action": ["type": "string", "enum": ["list", "add"]] as [String: Any],
                    "days": ["type": "integer", "description": "list 时读最近多少天"] as [String: Any],
                    "text": ["type": "string", "description": "add 时要写的正文"] as [String: Any]
                ],
                required: ["action"]
            ),
            run: { args, context in await manageDiary(args, context: context) }
        ),
        Tool(
            name: "save_user_rule",
            displayTitle: "记住这条规则",
            timeout: 8,
            spec: function(
                name: "save_user_rule",
                description: """
                保存一条用户明确立下的长期输出规矩，例如「以后介绍开源项目先写能不能在 Windows 运行和安装命令」。
                只在用户说了「以后都这样」「记住我喜欢…」「每次都先…」这类长期偏好时用；
                一次性的请求不要存成规则。保存成功会出现在「我的规则」里，可随时关掉。
                """,
                properties: [
                    "content": ["type": "string", "description": "一句话规矩，写成可执行的偏好"] as [String: Any]
                ],
                required: ["content"]
            ),
            run: { args, _ in saveUserRule(args) }
        ),
        Tool(
            name: "search_knowledge_base",
            displayTitle: "查我的资料库",
            timeout: 10,
            spec: function(
                name: "search_knowledge_base",
                description: """
                检索用户**本机资料库**里已经收进来的 PDF、网页、对话回答、笔记与简报，返回原文片段与出处。
                用户问「我之前收的那份 PDF 里怎么写的」「我存的资料里提过什么」「那份简报第几条说过…」时用它。
                命中的片段会带文档标题、日期、页码与来源链接；一条都没命中就直说资料库里没有，不要改用编造的内容回答。
                关键词用用户原话里的名词，中文短词（着色器 / 早睡 / 史低）和英文仓库名（awesome-gamedev）都能搜。
                """,
                properties: [
                    "query": ["type": "string", "description": "要检索的关键词，用用户原话里的名词"] as [String: Any],
                    "limit": ["type": "integer", "description": "返回条数，默认 5，最大 20"] as [String: Any]
                ],
                required: ["query"]
            ),
            run: { args, _ in await searchKnowledgeBase(args) }
        )
    ]

    /// 发给模型的 10 份 schema
    static var specs: [[String: Any]] { all.map(\.spec) }

    /// 合并进请求：既有注册表是权威（连语音模式的过滤也保留），
    /// 本表只补它还没有的能力，同名绝不重复发两份。
    static func mergedSpecs(_ base: [[String: Any]]) -> [[String: Any]] {
        let baseNames = Set(base.compactMap { functionName($0) })
        let extras = all.filter { tool in
            !baseNames.contains(tool.name)
                && !AssistantToolbox.all.contains(where: { $0.name == tool.name })
        }
        return base + extras.map(\.spec)
    }

    static func functionName(_ spec: [String: Any]) -> String? {
        (spec["function"] as? [String: Any])?["name"] as? String
    }

    static func tool(named name: String) -> Tool? {
        all.first { $0.name == name }
    }

    static func handles(_ name: String) -> Bool {
        tool(named: name) != nil
    }

    /// 统一入口：找注册项 → 单工具超时 → 错误压成 JSON 交回模型
    static func run(name: String, arguments: [String: Any], context: ToolContext) async -> String {
        guard let tool = tool(named: name) else {
            return ToolRunner.errorJSON(tool: name, message: "没有这个工具")
        }
        return await runWithTimeout(toolName: tool.name, timeout: tool.timeout) {
            await tool.run(arguments, context)
        }
    }

    /// 超时保护：到点就取消并把「超时」作为结构化错误交回模型，
    /// 模型可以据此换策略或者直接说没查到，对话不会卡死。
    static func runWithTimeout(
        toolName: String,
        timeout: TimeInterval,
        operation: @escaping @MainActor () async -> String
    ) async -> String {
        guard timeout > 0 else { return await operation() }
        guard timeout.isFinite else { return await operation() }

        let deadline = Deadline()
        let work = Task { @MainActor in
            await operation()
        }
        let timer = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            deadline.fired = true
            work.cancel()
        }
        defer { timer.cancel() }

        let result = await work.value
        guard !deadline.fired else {
            let limitText = timeout >= 1
                ? "\(Int(timeout.rounded())) 秒"
                : "\(max(1, Int((timeout * 1000).rounded()))) 毫秒"
            return ToolRunner.errorJSON(
                tool: toolName,
                message: "这次查得太久了（超过 \(limitText)），先停一下"
            )
        }
        return result
    }

    private final class Deadline {
        var fired = false
    }

    // MARK: - 过程卡文案

    /// 过程卡标题：「读取 GitHub README」「查今日步数与足迹」「查行情」
    static func displayTitle(for name: String) -> String {
        if let tool = tool(named: name) { return tool.displayTitle }

        switch name {
        case "get_stock": return "查行情"
        case "get_news": return "看资讯"
        case "get_rankings": return "拉榜单"
        case "fetch_url": return "读网页正文"
        case "read_diary": return "查近期微日记"
        case "write_diary": return "写今日微日记"
        case "update_todo": return "改待办"
        case "search_nearby": return "找附近"
        case "get_my_location": return "定位当前位置"
        case "remember": return "记住一条信息"
        case "plan_day": return "排今日日程"
        case "get_activity_status": return "查今日活动"
        case "manage_position": return "更新持仓"
        case "set_alarm": return "设闹钟"
        case "manage_alarms": return "管闹钟"
        case "schedule_task": return "建定时任务"
        case "manage_scheduled_tasks": return "管定时任务"
        case "undo_last_action": return "撤销上一步"
        case "control_music": return "调音乐"
        case "open_screen": return "打开页面"
        default: return AssistantStatusCopy.label(for: name)
        }
    }

    /// 过程卡上的入参摘要：只留一句能看懂的关键词，不把整段 JSON 摊出来
    static func querySummary(for name: String, arguments: [String: Any]) -> String {
        func text(_ keys: [String]) -> String {
            for key in keys {
                if let value = arguments[key] as? String {
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        return trimmed.count > 40 ? String(trimmed.prefix(40)) + "…" : trimmed
                    }
                }
            }
            return ""
        }

        switch name {
        case "web_search":
            return text(["query"])
        case "github_repo_brief":
            return text(["repo", "term", "query"])
        case "get_weather":
            return text(["city"])
        case "get_stock_quote", "get_stock":
            let symbol = text(["symbol", "code", "query"])
            let kind = text(["kind"])
            if !symbol.isEmpty { return symbol }
            return kind.isEmpty ? "自选股" : kind
        case "get_discover_feed", "get_rankings", "get_news":
            return text(["kind"])
        case "get_footprint_summary":
            let days = (arguments["days"] as? Int) ?? 7
            return "近 \(days) 天"
        case "manage_todos", "update_todo":
            let action = text(["action"])
            let detail = text(["title", "query"])
            return detail.isEmpty ? action : "\(action) · \(detail)"
        case "manage_diary", "read_diary", "write_diary":
            let action = text(["action"])
            let detail = text(["text"])
            if !detail.isEmpty { return detail }
            return action.isEmpty ? "最近 7 天" : action
        case "save_user_rule":
            return text(["content", "rule"])
        case "search_knowledge_base":
            return text(["query", "q", "term"])
        case "fetch_url":
            return text(["url"])
        case "search_nearby":
            return text(["query"])
        default:
            return ""
        }
    }

    /// 工具结果的成败：只看顶层 `error` 字段；降级统一用 `fallback` / `degraded` 标记
    static func status(forResult result: String) -> ChatToolTrace.Status {
        guard let data = result.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .success
        }
        if object["error"] != nil { return .failed }
        if (object["fallback"] as? Bool) == true || (object["degraded"] as? Bool) == true {
            return .fallback
        }
        return .success
    }

    /// 结果的一句话摘要，过程卡展开后每条工具后面那一行
    static func resultBrief(forResult result: String) -> String {
        guard let data = result.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return "已完成"
        }
        if let error = object["error"] as? String { return "失败：" + error }
        // note 只是补充说明：有命中条数时优先报「N 条」，别让长句盖过统计
        if let note = object["note"] as? String, !note.isEmpty,
           (object["count"] as? Int ?? 0) == 0 {
            return note
        }

        if let items = object["items"] as? [[String: Any]] {
            return "\(items.count) 条"
        }
        if let count = object["count"] as? Int {
            return "\(count) 条"
        }
        if let steps = object["steps"] as? Int {
            return "\(steps) 步"
        }
        if let saved = object["saved"] as? String {
            return "已保存：" + saved
        }
        if let remembered = object["remembered"] as? String {
            return "已记住：" + remembered
        }
        if let added = object["added"] as? String {
            return "已新增：" + added
        }
        if let written = object["written"] as? Bool, written {
            return "已写入"
        }
        return "已完成"
    }

    // MARK: - 工具实现

    private static func repoBrief(_ args: [String: Any]) async -> String {
        let raw = (args["repo"] as? String)
            ?? (args["term"] as? String)
            ?? (args["query"] as? String)
            ?? ""
        let term = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else {
            return json(["error": "要查哪个仓库？给我 owner/repo 或项目名"])
        }

        guard let detail = await GitHubService.repoDetail(matching: term) else {
            return json(["error": "GitHub 上没搜到「\(term)」，可以换成 owner/repo 或先联网搜一下"])
        }

        if let urlString = detail.url, let url = URL(string: urlString) {
            SourceRegistry.add(title: detail.fullName, url: url, snippet: detail.description)
        }

        var payload: [String: Any] = [
            "full_name": detail.fullName,
            "stars": detail.stars,
            "language": detail.language,
            "description": detail.description,
            "archived": detail.archived
        ]
        if let url = detail.url { payload["url"] = url }
        if !detail.topics.isEmpty { payload["topics"] = detail.topics }
        if let pushed = detail.pushedAt { payload["pushed_at"] = pushed }
        if let readme = detail.readme {
            payload["readme_excerpt"] = String(readme.prefix(1500))
        } else {
            payload["note"] = "没有读到 README，只能按简介和元信息判断"
        }
        return json(payload)
    }

    private static func stockQuote(_ args: [String: Any], context: ToolContext) async -> String {
        var mapped = args
        if mapped["kind"] == nil {
            let symbol = (mapped["symbol"] as? String)
                ?? (mapped["code"] as? String)
                ?? (mapped["query"] as? String)
            if let symbol, !symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                mapped["kind"] = "quote"
                mapped["symbol"] = symbol
            } else {
                mapped["kind"] = "watchlist"
            }
        }
        return await AssistantToolbox.runExisting("get_stock", mapped, context: context)
    }

    private static func discoverFeed(_ args: [String: Any], context: ToolContext) async -> String {
        let kind = ((args["kind"] as? String) ?? "github").trimmingCharacters(in: .whitespacesAndNewlines)
        let limit = min(max((args["limit"] as? Int) ?? 10, 1), 20)

        switch kind {
        case "games", "llm", "nvidia":
            return await AssistantToolbox.runExisting(
                "get_news",
                ["kind": kind, "limit": limit],
                context: context
            )
        default:
            let result = await AssistantToolbox.runExisting(
                "get_rankings",
                ["kind": kind, "limit": limit],
                context: context
            )
            harvestGitHubSources(from: result)
            return result
        }
    }

    /// GitHub 榜的每一条都能直接点开，顺手登记成来源
    private static func harvestGitHubSources(from result: String) {
        guard let data = result.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let items = object["items"] as? [[String: Any]] else {
            return
        }
        for item in items {
            guard let name = item["name"] as? String, name.contains("/") else { continue }
            guard let url = URL(string: "https://github.com/\(name)") else { continue }
            let brief = (item["description"] as? String) ?? ""
            SourceRegistry.add(title: name, url: url, snippet: brief)
        }
    }

    private static func footprintSummary(_ args: [String: Any], context: ToolContext) async -> String {
        var payload: [String: Any] = [:]

        // 今天的活动数据来自既有的只读工具，保证口径只有一份
        let activity = await AssistantToolbox.runExisting("get_activity_status", [:], context: context)
        if let data = activity.data(using: .utf8),
           let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            payload = object
        }

        // 计步器 / 运动时长：有权限才拿得到，拿不到就不写这几个键
        if let steps = await AliveActivityReader.todaySteps() {
            payload["pedometer_steps"] = steps
        }
        if let workout = await AliveActivityReader.todayWorkoutSeconds() {
            payload["pedometer_workout_minutes"] = Int(workout / 60)
        }

        let calendar = Calendar.current
        let window = min(max((args["days"] as? Int) ?? 7, 1), 30)
        let start = calendar.startOfDay(
            for: calendar.date(byAdding: .day, value: -(window - 1), to: Date()) ?? Date()
        )

        var days: [[String: Any]] = []
        for day in ExperienceStore.shared.allDays {
            guard let date = ExperienceCalendar.date(fromDayKey: day.dayKey), date >= start else { continue }
            days.append([
                "day": day.dayKey,
                "steps": day.steps,
                "workout_minutes": Int(day.workoutSeconds / 60),
                "focus_minutes": Int(day.focusSeconds / 60),
                "opens": day.opens,
                "completed_todos": day.completedTodos,
                "diary_written": day.diaryWritten
            ])
        }
        days.sort { lhs, rhs in
            ((lhs["day"] as? String) ?? "") < ((rhs["day"] as? String) ?? "")
        }
        payload["recent_days"] = days

        let todos = context.todos
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date()))
            ?? Date()
        payload["active_todos"] = todos.active.count
        payload["todos_overdue"] = todos.active.filter { $0.isOverdue }.count
        payload["todos_due_today"] = todos.active.filter { item in
            guard let due = item.dueDate else { return false }
            return due < endOfToday
        }.count
        payload["open_loops"] = OpenLoopStore.shared.openCount()

        let diaryCount = context.diary.entries.filter { $0.date >= start }.count
        payload["diary_entries"] = diaryCount
        payload["diary_entries_note"] = diaryCount == 0
            ? "近 \(window) 天没有写微日记"
            : "近 \(window) 天写了 \(diaryCount) 篇微日记"

        if (payload["steps"] as? Int ?? 0) == 0 && (payload["pedometer_steps"] as? Int ?? 0) == 0 {
            payload["note"] = "今天还没读到步数：可能是没有运动与健身权限，或者今天还没开始走"
        }

        return json(payload)
    }

    private static func manageTodos(_ args: [String: Any], context: ToolContext) async -> String {
        let action = ((args["action"] as? String) ?? "list").lowercased()
        let todos = context.todos

        if action == "add" {
            return await AssistantToolbox.runExisting("manage_todos", args, context: context)
        }

        if action == "complete" {
            let query = ((args["query"] as? String) ?? (args["title"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else {
                return json(["error": "要完成哪一条？给个标题或关键词"])
            }
            return await AssistantToolbox.runExisting(
                "update_todo",
                ["action": "complete", "query": query],
                context: context
            )
        }

        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: Date())
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? Date()

        let selected: [TodoItem]
        switch action {
        case "overdue":
            selected = todos.active.filter { $0.isOverdue }
        case "all":
            selected = todos.active
        default:
            // list / today：今天到期、已逾期、以及没定时间的
            selected = todos.active.filter { item in
                guard let due = item.dueDate else { return true }
                return due < endOfToday
            }
        }

        let items: [[String: Any]] = selected.prefix(12).map { item in
            var entry: [String: Any] = [
                "title": item.title,
                "priority": item.priority.label,
                "overdue": item.isOverdue
            ]
            if let due = item.dueDate { entry["due"] = Format.relative(due) }
            if !item.notes.isEmpty { entry["notes"] = String(item.notes.prefix(120)) }
            return entry
        }

        return json([
            "action": action,
            "active_count": todos.active.count,
            "overdue_count": todos.active.filter { $0.isOverdue }.count,
            "count": items.count,
            "items": items
        ])
    }

    private static func manageDiary(_ args: [String: Any], context: ToolContext) async -> String {
        let action = ((args["action"] as? String) ?? "list").lowercased()
        if action == "add" {
            var payload = args
            if payload["text"] == nil {
                payload["text"] = args["content"]
            }
            return await AssistantToolbox.runExisting("write_diary", payload, context: context)
        }
        return await AssistantToolbox.runExisting("read_diary", args, context: context)
    }

    private static func saveUserRule(_ args: [String: Any]) -> String {
        let raw = (args["content"] as? String) ?? (args["rule"] as? String) ?? ""
        let content = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else {
            return json(["error": "规则是空的，没法记"])
        }

        let hub = MemoryHub.shared
        guard let rule = hub.remember(content, layer: .rule, source: "tool") else {
            return json(["error": "这条规则已经记过了，或者规则太多（上限 \(UserRuleStore.maxRules) 条）"])
        }

        ActionReceiptStore.shared.record(
            action: "rule.add",
            target: rule.text,
            summary: "记住规则：\(rule.text)",
            payload: .removeUserRule(rule.id)
        )

        return json([
            "saved": rule.text,
            "enabled": true,
            "total": hub.rules.count
        ])
    }

    // MARK: - 本机资料库检索（Phase 3）

    /// `search_knowledge_base`：把命中片段交回模型，并把每条出处登记成可点来源。
    ///
    /// 出处登记用 `gamemate://knowledge?id=…` 这种稳定的站内链接：
    /// 用户点「资料库 · 《xxx.pdf》第 4 页」就能回到那份文档的切片预览，
    /// 没有外链的资料（本机 PDF / 对话回答）也有精确出处可点。
    private static func searchKnowledgeBase(_ args: [String: Any]) async -> String {
        let raw = (args["query"] as? String) ?? (args["q"] as? String) ?? ""
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return json(["error": "要搜什么？给我一个关键词，比如「着色器」或某个仓库名"])
        }
        let limit = min(max((args["limit"] as? Int) ?? 5, 1), 20)

        let hits = await MemoryHub.shared.searchKnowledge(query: query, limit: limit)

        guard !hits.isEmpty else {
            let stats = await MemoryHub.shared.knowledgeStatistics()
            let note: String
            if stats.isEmpty {
                note = "资料库里还是空的：可以先把 PDF、网页或一条回答「收进资料库」再来问"
            } else {
                note = "资料库里没有和「\(query)」相关的片段，可以换个词再试"
            }
            return json([
                "query": query,
                "count": 0,
                "items": [],
                "note": note
            ])
        }

        var items: [[String: Any]] = []
        for hit in hits {
            // 每条命中都登记成可点来源：气泡里的「来源」列表就是这些
            SourceRegistry.add(
                title: hit.citationTitle,
                url: GameMateDeepLink.knowledgeURL(documentID: hit.docID),
                snippet: hit.snippet
            )

            var entry: [String: Any] = [
                "doc_title": hit.docTitle,
                "date": Format.zhDay(hit.createdAt),
                "source_kind": hit.sourceKind.title,
                "text": hit.snippet,
                "citation": hit.citationTitle
            ]
            if let page = hit.pageNumber { entry["page"] = page }
            if let url = hit.sourceURL { entry["url"] = url }
            items.append(entry)
        }

        var payload: [String: Any] = [
            "query": query,
            "count": items.count,
            "items": items
        ]
        if !hits.contains(where: { $0.sourceURL != nil }) {
            // 全是本机资料：告诉模型链接是站内引用，别说成"网页链接"
            payload["note"] = "这些是本机资料库里的片段，出处用站内「资料库」引用"
        }
        return json(payload)
    }

    // MARK: - schema 与编码

    private static func function(
        name: String,
        description: String,
        properties: [String: [String: Any]],
        required: [String] = []
    ) -> [String: Any] {
        let parameters: [String: Any] = [
            "type": "object",
            "properties": properties,
            "required": required
        ]
        let body: [String: Any] = [
            "name": name,
            "description": description,
            "parameters": parameters
        ]
        return [
            "type": "function",
            "function": body
        ]
    }

    static func json(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }
}