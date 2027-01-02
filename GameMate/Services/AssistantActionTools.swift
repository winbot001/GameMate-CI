import Foundation
import UserNotifications

/// 第三层补上的「手」：查行情、写日记、改待办、放音乐、切页面。
/// 和原有的十个工具一样注册成 AssistantTool，由 AssistantToolbox.all 汇总。
@MainActor
enum AssistantActionTools {
    static let all: [AssistantTool] = [
        stockTool, positionTool, diaryTool, todoTool,
        alarmTool, manageAlarmsTool, scheduleTool, manageSchedulesTool,
        undoTool, musicTool, screenTool
    ]

    // MARK: - 股票

    private static var stockTool: AssistantTool {
        AssistantTool(
            name: "get_stock",
            access: .read,
            spec: function(
                name: "get_stock",
                description: "查股票行情：大盘三大指数、某只股票的实时价格、用户的自选股、行业板块涨跌。用户问「大盘怎么样」「茅台多少」「我的自选」「哪个板块涨得好」时用它。股价、指数、涨跌幅一律用它，不要用 web_search。",
                properties: [
                    "kind": [
                        "type": "string",
                        "enum": ["indices", "quote", "watchlist", "sectors"],
                        "description": "indices 大盘，quote 个股，watchlist 自选股，sectors 板块"
                    ] as [String: Any],
                    "symbol": ["type": "string", "description": "kind=quote 时填股票名或代码，例如 贵州茅台、600519"] as [String: Any]
                ],
                required: ["kind"]
            ),
            confirmation: nil,
            run: { args, context in try await stock(args, suppressUI: context.suppressUI) }
        )
    }

    private static func stock(_ args: [String: Any], suppressUI: Bool = false) async throws -> String {
        switch (args["kind"] as? String) ?? "indices" {
        case "indices":
            let quotes = try await StockService.quotes(for: StockService.indexCodes)
            addCard(title: "大盘", quotes: quotes, suppressUI: suppressUI)
            return quoteJSON(quotes)

        case "watchlist":
            let codes = StockStore.shared.codes
            guard !codes.isEmpty else { return json(["note": "自选里还没有股票"]) }
            let quotes = try await StockService.quotes(for: codes)
            addCard(title: "自选股", quotes: quotes, suppressUI: suppressUI)
            return quoteJSON(quotes)

        case "sectors":
            let sectors = try await StockService.sectors()
            let rows: [[String: Any]] = sectors.prefix(8).map { sector in
                [
                    "name": sector.name,
                    "change_percent": (sector.changePercent * 100).rounded() / 100,
                    "leader": sector.leaderName
                ]
            }
            return json(["sectors": rows])

        case "quote":
            let symbol = ((args["symbol"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !symbol.isEmpty else { return json(["error": "要告诉我股票名或代码"]) }

            var code = StockService.normalize(symbol)
            if code == nil, let hit = try await StockService.search(symbol).first {
                code = hit.code
            }
            guard let code else { return json(["error": "没找到这只股票"]) }

            let quotes = try await StockService.quotes(for: [code])
            if let first = quotes.first {
                // 走势拿不到就不画线，不影响报价本身
                let trend = (try? await StockService.trend(code: first.code)) ?? []
                addCard(title: first.name, quotes: [first], trend: trend, suppressUI: suppressUI)
            }
            return quoteJSON(quotes)

        default:
            return json(["error": "kind 只能是 indices / quote / watchlist / sectors"])
        }
    }

    private static func addCard(
        title: String,
        quotes: [StockQuote],
        trend: [Double]? = nil,
        suppressUI: Bool = false
    ) {
        guard !quotes.isEmpty, !suppressUI else { return }

        let store = StockStore.shared
        let rows = quotes.map { quote -> StockCardRow in
            var note: String?
            var noteChange = 0.0

            if let position = store.position(for: quote.code),
               position.shares > 0, position.cost > 0 {
                let profit = (quote.price - position.cost) * position.shares
                let percent = (quote.price / position.cost - 1) * 100

                note = "成本 \(String(format: "%.2f", position.cost)) · 盈亏 "
                    + String(format: "%+.2f", profit)
                    + "（" + String(format: "%+.1f", percent) + "%）"
                noteChange = percent
            }

            return StockCardRow(
                name: quote.name,
                price: quote.priceText,
                percent: quote.percentText,
                change: quote.change,
                note: note,
                noteChange: noteChange
            )
        }

        CardRegistry.add(.stock(StockCard(
            title: title,
            rows: rows,
            footnote: quotes.first?.time,
            trend: trend
        )))
    }

    private static func quoteJSON(_ quotes: [StockQuote]) -> String {
        let rows: [[String: Any]] = quotes.map { quote in
            [
                "name": quote.name,
                "code": quote.code,
                "price": quote.priceText,
                "change": quote.changeText,
                "percent": quote.percentText,
                "time": quote.time
            ]
        }
        return json(["quotes": rows])
    }

    // MARK: - 持仓

    private static var positionTool: AssistantTool {
        AssistantTool(
            name: "manage_position",
            access: .write,
            spec: function(
                name: "manage_position",
                description: "记录或清除用户持有某只股票的成本价和股数。用户说「我 100 股茅台成本 1500」时直接记下来；说「把某只从持仓里删掉」属于破坏性操作，会先确认。",
                properties: [
                    "action": ["type": "string", "enum": ["set", "clear"]] as [String: Any],
                    "symbol": ["type": "string", "description": "股票名或代码"] as [String: Any],
                    "shares": ["type": "number", "description": "股数，set 时必填"] as [String: Any],
                    "cost": ["type": "number", "description": "每股成本价，set 时必填"] as [String: Any]
                ],
                required: ["action", "symbol"]
            ),
            confirmation: { args in
                let symbol = ((args["symbol"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !symbol.isEmpty else { return nil }
                return "把「\(symbol)」从持仓里删掉？"
            },
            run: { args, _ in try await managePosition(args) },
            dynamicAccess: { args in
                ((args["action"] as? String) ?? "set") == "clear" ? .destructive : .write
            }
        )
    }

    private static func managePosition(_ args: [String: Any]) async throws -> String {
        let symbol = ((args["symbol"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !symbol.isEmpty else { return json(["error": "要告诉我哪只股票"]) }

        var code = StockService.normalize(symbol)
        if code == nil, let hit = try await StockService.search(symbol).first {
            code = hit.code
        }
        guard let code else { return json(["error": "没找到这只股票"]) }

        let store = StockStore.shared
        let previous = store.position(for: code)

        switch (args["action"] as? String) ?? "set" {
        case "clear":
            store.removePosition(for: code)
            ActionReceiptStore.shared.record(
                action: "position.clear",
                target: code,
                summary: "把「\(symbol)」移出持仓",
                before: previous.map { "\(Int($0.shares)) 股 · 成本 \(String(format: "%.2f", $0.cost))" },
                payload: .restorePosition(code: code, previous: previous)
            )
            return json(["cleared": symbol, "code": code])

        case "set":
            guard let shares = number(args["shares"]), let cost = number(args["cost"]),
                  shares > 0, cost > 0 else {
                return json(["error": "股数和成本价都要给，且要大于 0"])
            }
            store.setPosition(StockPosition(shares: shares, cost: cost), for: code)
            ActionReceiptStore.shared.record(
                action: "position.set",
                target: code,
                summary: "记下持有「\(symbol)」\(Int(shares)) 股",
                before: previous.map { "\(Int($0.shares)) 股 · 成本 \(String(format: "%.2f", $0.cost))" },
                after: "\(Int(shares)) 股 · 成本 \(String(format: "%.2f", cost))",
                payload: .restorePosition(code: code, previous: previous)
            )
            return json([
                "saved": true,
                "code": code,
                "shares": shares,
                "cost": cost
            ])

        default:
            return json(["error": "action 只能是 set / clear"])
        }
    }

    /// JSON 里的数字可能是 Int 也可能是 Double
    private static func number(_ value: Any?) -> Double? {
        if let double = value as? Double { return double }
        if let int = value as? Int { return Double(int) }
        if let text = value as? String { return Double(text) }
        return nil
    }

    // MARK: - 写日记

    private static var diaryTool: AssistantTool {
        AssistantTool(
            name: "write_diary",
            access: .write,
            spec: function(
                name: "write_diary",
                description: "把一段话写进今天的日记。用户说「帮我记一下今天…」「把这段/刚才的回答写进日记」时用它；用户没有给出具体内容时，text 可以留空，系统会取上一条助手回答。写操作会直接执行并给出可撤销的收据。",
                properties: [
                    "text": ["type": "string", "description": "日记正文；第一行会当作标题，可以写成「标题\\n正文」"] as [String: Any]
                ],
                required: ["text"]
            ),
            confirmation: nil,
            run: { args, context in writeDiary(args, diary: context.diary, link: context.workLink) }
        )
    }

    private static func writeDiary(_ args: [String: Any], diary: DiaryStore, link: WorkLink?) -> String {
        let text = ((args["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return json(["error": "内容为空"]) }

        // 只向独立日记追加。不同事项和不同来源消息不能因为同一天就被合并。
        let calendar = Calendar.current
        if link == nil, var today = diary.sorted.first(where: { $0.workLink == nil && calendar.isDateInToday($0.date) }) {
            let original = today
            today.text = today.text + "\n\n" + text
            diary.update(today)
            VoiceUndo.shared.record(.restoreDiary(original), label: "写日记")
            ActionReceiptStore.shared.record(
                action: "diary.append",
                target: today.title,
                summary: "在今天的日记里补了一段",
                before: String(original.text.prefix(40)),
                after: String(today.text.prefix(40)),
                payload: .restoreDiary(original)
            )
            return json([
                "written": true,
                "appended": true,
                "title": today.title
            ])
        }

        var entry = DiaryEntry()
        entry.text = text
        entry.workLink = link
        diary.add(entry)
        VoiceUndo.shared.record(.removeDiary(entry.id), label: "写日记")
        // 写完日记顺手提炼一条记忆（自带节流，静默失败）
        MemoryExtractor.afterDiary(entry)
        ActionReceiptStore.shared.record(
            action: "diary.write",
            target: entry.title,
            summary: "写了今天的日记「\(entry.title)」",
            payload: .removeDiary(entry.id)
        )
        CardRegistry.add(.diary(DiaryCard(
            title: entry.title,
            detail: "已写进足迹",
            entryID: entry.id
        )))

        return json([
            "written": true,
            "appended": false,
            "title": entry.title,
            "total_entries": diary.entries.count
        ])
    }

    // MARK: - 改待办

    private static var todoTool: AssistantTool {
        AssistantTool(
            name: "update_todo",
            access: .write,
            spec: function(
                name: "update_todo",
                description: "改一条已有的待办：标记完成、改时间、删除。用户说「周报做完了」「把买牛奶改到明天下午」「删掉那条」时用它。完成和改期会直接执行并给出可撤销收据；删除属于破坏性操作，会先确认。先用 manage_todos 的 list 确认标题，query 给标题里的关键词；命中多条时工具会返回候选，这时要问用户是哪一条。",
                properties: [
                    "action": [
                        "type": "string",
                        "enum": ["complete", "reschedule", "delete"],
                        "description": "complete 完成，reschedule 改时间，delete 删除"
                    ] as [String: Any],
                    "query": ["type": "string", "description": "待办标题里的关键词，能唯一定位就行"] as [String: Any],
                    "due": ["type": "string", "description": "reschedule 时填新时间，自然语言也行：明天下午三点、周五、2026-11-29 20:00"] as [String: Any]
                ],
                required: ["action", "query"]
            ),
            confirmation: { args in
                let query = ((args["query"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !query.isEmpty else { return nil }
                switch (args["action"] as? String) ?? "" {
                case "delete": return "要删除待办「\(query)」吗？删除后仍可在「助手动作」里撤销。"
                case "complete": return "把「\(query)」标记为完成？"
                case "reschedule":
                    let due = (args["due"] as? String) ?? ""
                    return due.isEmpty ? nil : "把「\(query)」改到 \(due)？"
                default: return nil
                }
            },
            run: { args, context in updateTodo(args, todos: context.todos, source: context.workLink?.source) },
            dynamicAccess: { args in
                (args["action"] as? String) == "delete" ? .destructive : .write
            }
        )
    }

    private static func updateTodo(_ args: [String: Any], todos: TodoStore, source: WorkSource?) -> String {
        let action = (args["action"] as? String) ?? ""
        let query = ((args["query"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return json(["error": "要告诉我哪一条待办"]) }

        let active = WorkLink.scoped(todos.active, to: source, link: \.workLink)
        let matches = TodoLookup.matches(query, in: active)
        guard !matches.isEmpty else {
            return json(["error": "没找到包含「\(query)」的待办"])
        }
        // 命中多条时不要替用户挑：改错一条比多问一句贵得多
        guard matches.count == 1 else {
            let candidates: [[String: Any]] = matches.prefix(5).map { item in
                [
                    "title": item.title,
                    "due": item.dueDate.map { dayTime($0) } ?? ""
                ]
            }
            return json([
                "error": "有多条待办都含有「\(query)」，先问清楚是哪一条，不要猜",
                "candidates": candidates
            ])
        }

        let item = matches[0]
        let original = item
        let originalIndex = todos.items.firstIndex(where: { $0.id == item.id }) ?? 0

        switch action {
        case "complete":
            if !item.isDone {
                todos.toggle(item)
                VoiceUndo.shared.record(
                    .restoreTodo(original, index: originalIndex),
                    label: "完成待办「\(item.title)」"
                )
                ActionReceiptStore.shared.record(
                    action: "todo.complete",
                    target: item.title,
                    summary: "完成了「\(item.title)」",
                    payload: .restoreTodo(original, index: originalIndex)
                )
            }
            CardRegistry.add(.todo(TodoCard(title: item.title, detail: nil, state: .completed, todoID: item.id)))
            return json(["completed": item.title])

        case "reschedule":
            guard let raw = args["due"] as? String,
                  let date = NaturalDate.parse(raw) else {
                return json(["error": "没看懂这个时间，换个说法试试，比如「明天下午三点」"])
            }
            var updated = item
            updated.dueDate = date
            todos.update(updated)
            VoiceUndo.shared.record(
                .restoreTodo(original, index: originalIndex),
                label: "改期待办「\(item.title)」"
            )
            ActionReceiptStore.shared.record(
                action: "todo.reschedule",
                target: item.title,
                summary: "把「\(item.title)」改到 \(dayTime(date))",
                before: original.dueDate.map { dayTime($0) },
                after: dayTime(date),
                payload: .restoreTodo(original, index: originalIndex)
            )
            CardRegistry.add(.todo(TodoCard(
                title: item.title,
                detail: "改到 \(dayTime(date))",
                state: .rescheduled,
                todoID: item.id
            )))
            return json([
                "rescheduled": item.title,
                "due": dayTime(date)
            ])

        case "delete":
            todos.remove(id: item.id)
            VoiceUndo.shared.record(
                .restoreTodo(original, index: originalIndex),
                label: "删除待办「\(item.title)」"
            )
            ActionReceiptStore.shared.record(
                action: "todo.delete",
                target: item.title,
                summary: "删除了待办「\(item.title)」",
                before: original.title,
                payload: .restoreTodo(original, index: originalIndex)
            )
            CardRegistry.add(.todo(TodoCard(title: item.title, detail: nil, state: .deleted, todoID: nil)))
            return json(["deleted": item.title])

        default:
            return json(["error": "action 只能是 complete / reschedule / delete"])
        }
    }

    private static func dayTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter.string(from: date)
    }

    // MARK: - 闹钟与定时任务

    private static var alarmTool: AssistantTool {
        AssistantTool(
            name: "set_alarm",
            access: .write,
            spec: function(
                name: "set_alarm",
                description: "设置一次性闹钟/提醒。用户说「设个闹钟」「明天七点叫我」「提醒我半小时后…」时用它，时间用自然语言。会直接排上，并给一条可撤销的收据。",
                properties: [
                    "time": ["type": "string", "description": "响铃时间，自然语言，如「明天早上七点」「半小时后」"] as [String: Any],
                    "label": ["type": "string", "description": "闹钟说明，可选"] as [String: Any]
                ],
                required: ["time"]
            ),
            confirmation: nil,
            run: { args, _ in await setAlarm(args) }
        )
    }

    private static func setAlarm(_ args: [String: Any]) async -> String {
        guard let raw = (args["time"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let date = alarmDate(from: raw) else {
            return json(["error": "没看懂这个时间，换个说法试试，比如「明天早上七点」"])
        }
        let label = (args["label"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let identifier = await AlarmScheduler.schedule(at: date, label: label) else {
            return json(["error": "没有通知权限，去系统设置里允许「鲸」发送通知"])
        }
        ActionReceiptStore.shared.record(
            action: "alarm.set",
            target: label.isEmpty ? "闹钟" : label,
            summary: "设了 \(dayTime(date)) 的闹钟\(label.isEmpty ? "" : "（\(label)）")",
            payload: .cancelAlarm(identifier)
        )
        return json([
            "alarm": "set",
            "at": dayTime(date),
            "label": label
        ])
    }

    private static var manageAlarmsTool: AssistantTool {
        AssistantTool(
            name: "manage_alarms",
            access: .write,
            spec: function(
                name: "manage_alarms",
                description: "查看或取消还没响的闹钟。用户问「我有哪些闹钟」用 list；说「取消闹钟」「把闹钟关了」用 cancel。取消是破坏性操作，会先确认。",
                properties: [
                    "action": [
                        "type": "string",
                        "enum": ["list", "cancel"]
                    ] as [String: Any]
                ],
                required: ["action"]
            ),
            confirmation: { args in
                guard (args["action"] as? String) == "cancel" else { return nil }
                return "要取消所有还没响的闹钟吗？"
            },
            run: { args, _ in await manageAlarms(args) },
            dynamicAccess: { args in
                (args["action"] as? String) == "cancel" ? .destructive : .read
            }
        )
    }

    private static func manageAlarms(_ args: [String: Any]) async -> String {
        switch (args["action"] as? String) ?? "list" {
        case "list":
            let alarms = await AlarmScheduler.pending()
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = "M月d日 HH:mm"
            let rows: [[String: Any]] = alarms.map { alarm in
                [
                    "label": alarm.body,
                    "time": alarm.date.map { formatter.string(from: $0) } ?? ""
                ]
            }
            return json(["alarms": rows, "count": rows.count])

        case "cancel":
            let count = await AlarmScheduler.cancelAll()
            if count > 0 {
                ActionReceiptStore.shared.record(
                    action: "alarm.cancel",
                    target: "闹钟",
                    summary: "取消了 \(count) 个闹钟",
                    undoable: false,
                    payload: .none
                )
            }
            return json(["cancelled": count])

        default:
            return json(["error": "action 只能是 list / cancel"])
        }
    }

    /// 「半小时后」「二十分钟后」这类相对时间 NaturalDate 不认，单独补一下
    private static func alarmDate(from raw: String) -> Date? {
        if let date = NaturalDate.parse(raw) { return date }

        let text = raw.replacingOccurrences(of: " ", with: "")
        let now = Date()
        if text.contains("半小时后") || text.contains("半个小时后") {
            return now.addingTimeInterval(1800)
        }

        let pattern = try? NSRegularExpression(pattern: #"([0-9一二两三四五六七八九十]+)个?(分钟|小时)后"#)
        let ns = raw as NSString
        guard let match = pattern?.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        let token = ns.substring(with: match.range(at: 1))
        let unit = ns.substring(with: match.range(at: 2))
        let values: [String: Double] = [
            "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5,
            "六": 6, "七": 7, "八": 8, "九": 9, "十": 10,
            "十一": 11, "十二": 12, "十五": 15, "二十": 20, "三十": 30
        ]
        guard let amount = Double(token) ?? values[token] else { return nil }
        let seconds = unit == "小时" ? amount * 3600 : amount * 60
        return now.addingTimeInterval(seconds)
    }

    private static var scheduleTool: AssistantTool {
        AssistantTool(
            name: "schedule_task",
            access: .write,
            spec: function(
                name: "schedule_task",
                description: "创建定时任务：在每天或每周固定时间让助手执行一段指令。用户说「每天早上推荐新闻」「晚上复盘一天」「每周一提醒我…」时用它。prompt 写要执行的指令，schedule 写「每天 08:00」或「每周一 20:30」。会直接创建，并给一条可撤销的收据。",
                properties: [
                    "prompt": ["type": "string", "description": "到点后要执行的指令，比如「推荐今天值得看的 AI 新闻」"] as [String: Any],
                    "schedule": ["type": "string", "description": "执行时间，如「每天 08:00」「每天早晨」「每周一 20:30」「工作日 09:00」"] as [String: Any]
                ],
                required: ["prompt", "schedule"]
            ),
            confirmation: nil,
            run: { args, _ in await scheduleTask(args) }
        )
    }

    private static func scheduleTask(_ args: [String: Any]) async -> String {
        let prompt = (args["prompt"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let schedule = (args["schedule"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return json(["error": "要告诉我到点后做什么"]) }
        guard let parsed = parseSchedule(schedule) else {
            return json(["error": "没看懂时间，试试「每天 08:00」或「每周一 20:30」"])
        }

        let center = UNUserNotificationCenter.current()
        let settings = await withCheckedContinuation { continuation in
            center.getNotificationSettings { continuation.resume(returning: $0) }
        }
        var notificationsAllowed = settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional
        if settings.authorizationStatus == .notDetermined {
            notificationsAllowed = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        }

        let created = ScheduledTaskStore.shared.add(
            prompt: prompt,
            hour: parsed.hour,
            minute: parsed.minute,
            weekdays: parsed.weekdays
        )
        if let created {
            VoiceUndo.shared.record(.removeSchedule(created.id), label: "定时任务「\(prompt)」")
            ActionReceiptStore.shared.record(
                action: "schedule.create",
                target: prompt,
                summary: "创建定时任务「\(prompt)」\(String(format: "%02d:%02d", parsed.hour, parsed.minute))",
                payload: .removeSchedule(created.id)
            )
        }

        let time = String(format: "%02d:%02d", parsed.hour, parsed.minute)
        return json([
            "scheduled": true,
            "prompt": prompt,
            "time": time,
            "weekdays": parsed.weekdays ?? [],
            "notifications": notificationsAllowed
        ])
    }

    private static func parseSchedule(_ raw: String) -> (hour: Int, minute: Int, weekdays: [Int]?)? {
        var weekdays: [Int]?
        if raw.contains("每天") {
            weekdays = nil
        } else if raw.contains("工作日") {
            weekdays = [2, 3, 4, 5, 6]
        } else if raw.contains("每周") {
            let names: [Character: Int] = ["一": 2, "二": 3, "三": 4, "四": 5, "五": 6, "六": 7, "日": 1, "天": 1]
            var days: [Int] = []
            for character in raw {
                if let day = names[character] { days.append(day) }
            }
            weekdays = days.isEmpty ? nil : Array(Set(days)).sorted()
        }

        let cleaned = raw
            .replacingOccurrences(of: "每一天", with: "")
            .replacingOccurrences(of: "每天", with: "")
            .replacingOccurrences(of: "工作日", with: "")
            .replacingOccurrences(of: "每周", with: "")

        if let date = NaturalDate.parse(cleaned) {
            let components = Calendar.current.dateComponents([.hour, .minute], from: date)
            if let hour = components.hour, let minute = components.minute {
                return (hour, minute, weekdays)
            }
        }

        // 只说了「每天早上」没说几点：给个合理默认
        let defaults: [(String, Int)] = [
            ("凌晨", 5), ("早晨", 8), ("早上", 8), ("上午", 9),
            ("中午", 12), ("下午", 15), ("傍晚", 18), ("晚上", 20), ("睡前", 22)
        ]
        if let match = defaults.first(where: { raw.contains($0.0) }) {
            return (match.1, 0, weekdays)
        }

        let text = raw as NSString
        let pattern = try? NSRegularExpression(pattern: #"(\d{1,2})\s*[:：点]\s*(\d{1,2})?"#)
        if let match = pattern?.firstMatch(in: raw, range: NSRange(location: 0, length: text.length)) {
            let hour = Int(text.substring(with: match.range(at: 1))) ?? 8
            let minuteRange = match.range(at: 2)
            let minute = minuteRange.location == NSNotFound ? 0 : (Int(text.substring(with: minuteRange)) ?? 0)
            var adjusted = hour
            if (raw.contains("下午") || raw.contains("晚上")) && hour < 12 { adjusted += 12 }
            return (min(23, adjusted), min(59, minute), weekdays)
        }

        return nil
    }

    private static var manageSchedulesTool: AssistantTool {
        AssistantTool(
            name: "manage_scheduled_tasks",
            access: .write,
            spec: function(
                name: "manage_scheduled_tasks",
                description: "查看或删除定时任务。用户问「我有哪些定时任务」用 list；说「取消每天晚上复盘」「删掉早上的新闻」用 delete，并在 query 里填要删的任务关键词。删除是破坏性操作，会先确认。",
                properties: [
                    "action": [
                        "type": "string",
                        "enum": ["list", "delete"]
                    ] as [String: Any],
                    "query": ["type": "string", "description": "delete 时填任务关键词，比如「复盘」「新闻」"] as [String: Any]
                ],
                required: ["action"]
            ),
            confirmation: { args in
                guard (args["action"] as? String) == "delete" else { return nil }
                let query = (args["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !query.isEmpty else { return nil }
                let count = ScheduledTaskStore.shared.tasks.filter {
                    $0.prompt.localizedCaseInsensitiveContains(query)
                }.count
                guard count > 0 else { return nil }
                return "要删除 \(count) 个定时任务吗？删除后仍可在「助手动作」里撤销。"
            },
            run: { args, _ in manageSchedules(args) },
            dynamicAccess: { args in
                (args["action"] as? String) == "delete" ? .destructive : .read
            }
        )
    }

    private static func manageSchedules(_ args: [String: Any]) -> String {
        let store = ScheduledTaskStore.shared
        switch (args["action"] as? String) ?? "list" {
        case "list":
            let rows: [[String: Any]] = store.tasks.map { task in
                ["prompt": task.prompt, "schedule": store.describe(task)]
            }
            return json(["tasks": rows, "count": rows.count])

        case "delete":
            let query = (args["query"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return json(["error": "要告诉我是哪条定时任务"]) }
            let matches = store.tasks.filter { $0.prompt.localizedCaseInsensitiveContains(query) }
            guard !matches.isEmpty else { return json(["error": "没找到包含「\(query)」的定时任务"]) }
            for task in matches { store.remove(id: task.id) }
            VoiceUndo.shared.record(
                .restoreSchedules(matches),
                label: "删除 \(matches.count) 个定时任务"
            )
            ActionReceiptStore.shared.record(
                action: "schedule.delete",
                target: matches.map(\.prompt).joined(separator: "、"),
                summary: "删除了 \(matches.count) 个定时任务",
                payload: .restoreSchedules(matches)
            )
            return json(["deleted": matches.map(\.prompt)])

        default:
            return json(["error": "action 只能是 list / delete"])
        }
    }

    // MARK: - 撤销

    private static var undoTool: AssistantTool {
        AssistantTool(
            name: "undo_last_action",
            access: .write,
            spec: function(
                name: "undo_last_action",
                description: "撤销刚刚执行的一次写操作（加待办、改待办、写日记、创建或删除定时任务）。用户说「撤销」「刚才那个不要了」时用它。",
                properties: [:],
                required: []
            ),
            confirmation: nil,
            run: { _, context in
                guard let result = VoiceUndo.shared.undo(todos: context.todos, diary: context.diary) else {
                    return json(["error": "没有可以撤销的操作"])
                }
                return json(["undone": result])
            }
        )
    }

    // MARK: - 音乐

    private static var musicTool: AssistantTool {
        AssistantTool(
            name: "control_music",
            access: .read,
            spec: function(
                name: "control_music",
                description: "控制正在播放的音乐：暂停/继续、下一首、上一首、停止。用户说「暂停」「换一首」「现在放的是什么」时用它。没有载入音乐时如实说，让用户先去音乐页选一首。",
                properties: [
                    "action": [
                        "type": "string",
                        "enum": ["playPause", "next", "previous", "stop", "status"]
                    ] as [String: Any]
                ],
                required: ["action"]
            ),
            confirmation: nil,
            run: { args, _ in controlMusic(args) }
        )
    }

    private static func controlMusic(_ args: [String: Any]) -> String {
        let player = AudioPlayerService.shared
        let action = (args["action"] as? String) ?? "status"

        guard player.source != .none else {
            return json(["error": "还没有载入音乐，先去音乐页选一首"])
        }

        switch action {
        case "playPause": player.togglePlayPause()
        case "next": player.next()
        case "previous": player.previous()
        case "stop": player.stop()
        case "status": break
        default: return json(["error": "action 只能是 playPause / next / previous / stop / status"])
        }

        // 深海鲸 2.0：音乐控制也出卡，卡上直接有播放/暂停
        CardRegistry.add(.music(MusicCard(
            title: player.title.isEmpty ? "正在播放" : player.title,
            subtitle: player.subtitle,
            isPlaying: player.isPlaying
        )))

        return json([
            "title": player.title,
            "subtitle": player.subtitle,
            "is_playing": player.isPlaying
        ])
    }

    // MARK: - 切页面

    private static var screenTool: AssistantTool {
        AssistantTool(
            name: "open_screen",
            access: .read,
            spec: function(
                name: "open_screen",
                description: "按用户要求打开今天、探索、行动与待办（actions）、足迹与日记（notes）、股票、实时语音或问鲸（assistant）。只切换页面。",
                properties: [
                    "screen": [
                        "type": "string",
                        "enum": ["home", "discover", "actions", "notes", "assistant", "call", "stock"],
                        "description": "要去哪个页面"
                    ] as [String: Any]
                ],
                required: ["screen"]
            ),
            confirmation: nil,
            run: { args, _ in openScreen(args) }
        )
    }

    private static func openScreen(_ args: [String: Any]) -> String {
        let router = AppRouter.shared

        switch ((args["screen"] as? String) ?? "").lowercased() {
        case "home": router.select(.home)
        case "discover": router.select(.discover)
        case "actions": router.select(.actions)
        case "notes": router.select(.notes)
        case "assistant": ConversationRouter.open(.action(prompt: nil, autoSend: false, context: router.askContext))
        case "call": router.requestCall()
        case "stock":
            router.select(.home)
            router.pendingStockOpen = true
        default:
            return json(["error": "screen 只能是 home / discover / actions / notes / assistant / call / stock"])
        }

        return json(["opened": router.tab.rawValue])
    }

    // MARK: - 描述与编码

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

    private static func json(_ object: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else {
            return "{\"error\":\"结果编码失败\"}"
        }
        return text
    }
}

/// 按标题找待办。单独抽出来，是为了能单测「命中多条」这条规则
enum TodoLookup {
    static func matches(_ query: String, in items: [TodoItem]) -> [TodoItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return items.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
    }
}
