import Foundation

/// 仅 `-seedMistDemo` 截图流程使用的演示数据；正常运行永远不会走到这里。
enum MistDemoData {
    static var proactiveMessage: ProactiveMessage {
        ProactiveMessage(
            id: "mist-demo-proactive",
            title: "设计方案评审",
            detail: "今天 14:00",
            nextRun: Date().addingTimeInterval(3 * 3600),
            kind: .task
        )
    }

    /// 截图用的多只自选演示行情：今天页按顺序一一对应展示，不写入真实 StockStore。
    static let stockQuotes: [StockQuote] = [
        StockQuote(
            code: "sh600519",
            name: "贵州茅台",
            price: 1520.36,
            previousClose: 1485.30,
            open: 1490.00,
            high: 1532.00,
            low: 1488.00,
            change: 35.06,
            changePercent: 2.36,
            volume: 21500,
            turnover: 326000,
            time: "13:12"
        ),
        StockQuote(
            code: "sz002594",
            name: "比亚迪",
            price: 268.40,
            previousClose: 271.10,
            open: 270.80,
            high: 272.30,
            low: 267.50,
            change: -2.70,
            changePercent: -1.00,
            volume: 186000,
            turnover: 501000,
            time: "13:12"
        ),
        StockQuote(
            code: "sz300750",
            name: "宁德时代",
            price: 186.55,
            previousClose: 183.34,
            open: 184.00,
            high: 187.20,
            low: 183.50,
            change: 3.21,
            changePercent: 1.75,
            volume: 142000,
            turnover: 264000,
            time: "13:12"
        ),
        StockQuote(
            code: "sh600036",
            name: "招商银行",
            price: 35.62,
            previousClose: 35.50,
            open: 35.48,
            high: 35.70,
            low: 35.40,
            change: 0.12,
            changePercent: 0.34,
            volume: 95000,
            turnover: 33800,
            time: "13:12"
        )
    ]

    static var stockQuote: StockQuote { stockQuotes[0] }
}

/// 截图流程用的简报演示数据：只在 `-seedMistDemo` 且收件箱为空时写入两条今日简报。
@MainActor
enum MistDemoSeeder {
    static func seedIfRequested(
        inbox: BriefingInboxStore,
        todos: TodoStore? = nil,
        diary: DiaryStore? = nil
    ) {
        if ScreenshotMode.seedFootprintDemo {
            seedFootprint(todos: todos, diary: diary)
        }
        guard ScreenshotMode.seedMistDemo else { return }
        guard inbox.items.isEmpty else {
            // 每次截图启动把演示简报重置到确定的已读/未读状态，避免同模拟器多次启动互相串状态
            if ScreenshotMode.briefingReadDemo {
                inbox.markAllRead()
            } else {
                for item in inbox.items where item.isRead {
                    inbox.markRead(id: item.id, read: false)
                }
            }
            return
        }
        let now = Date()
        let gameId = UUID(uuidString: "22222222-2222-2222-2222-222222222222") ?? UUID()
        let aiId = UUID(uuidString: "11111111-1111-1111-1111-111111111111") ?? UUID()

        let game = BriefingItem(
            topicId: gameId,
            topicTitle: "独立游戏周刊",
            generatedAt: now.addingTimeInterval(-7200),
            summaryLine: "小体量游戏怎样引导第一局？",
            markdownBody: "把第一个目标放在视线中心，让第一次操作立刻产生反馈。第二关再引入新的限制。\n\n观察玩家第一次停顿的位置，可以发现哪些提示出现得太晚。",
            isRead: false
        )
        let ai = BriefingItem(
            topicId: aiId,
            topicTitle: "AI 产品观察",
            generatedAt: now.addingTimeInterval(-3600),
            summaryLine: "端侧模型能接手哪些日常任务？",
            markdownBody: "把一张行程截图转换成提醒，需要先认出时间和地点，再交给用户核对。文字识别能在本机完成，复杂的歧义才需要更强的模型。\n\n资料检索则适合先在本机找出相关段落，把原文页码和标题一起展示。遇到长篇对比，再交给云端处理。",
            isRead: false
        )
        inbox.add(game)
        inbox.add(ai)
        if ScreenshotMode.briefingReadDemo { inbox.markAllRead() }
    }

    private static func seedFootprint(todos: TodoStore?, diary: DiaryStore?) {
        let key = "gm.mistFootprintDemoSeed.v1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        let cal = Calendar.current
        let today = Date()
        if let todos {
            let titles = [
                ("整理产品调研笔记", 9, 30, true, 0),
                ("设计方案评审", 14, 0, false, 0),
                ("公园散步", 18, 30, false, 0),
                ("同步评审意见", 10, 0, false, 1)
            ]
            for (title, hour, minute, done, dayOffset) in titles {
                var item = TodoItem()
                item.title = title
                let day = cal.date(byAdding: .day, value: dayOffset, to: today) ?? today
                item.dueDate = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)
                item.createdAt = today.addingTimeInterval(-Double(dayOffset + 1) * 3600)
                item.isDone = done
                if done { item.completedAt = today.addingTimeInterval(-1800) }
                todos.add(item)
            }
        }
        if let diary {
            var first = DiaryEntry()
            first.text = "傍晚沿着河边走了一圈，发现桥下新开了一家书店。"
            first.date = today.addingTimeInterval(-3600 * 20)
            diary.add(first)
            var second = DiaryEntry()
            second.text = "把下午的方案重新梳理了一遍，留下三个需要验证的假设。"
            second.date = today.addingTimeInterval(-3600 * 44)
            diary.add(second)
        }
    }
}
