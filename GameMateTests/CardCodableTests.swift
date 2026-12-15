import XCTest
@testable import GameMate

/// 10 类卡片的编解码：老消息（只有 4 类）要能读，新卡片要能落盘再读出来
final class CardCodableTests: XCTestCase {
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    func testAllTenCardTypesRoundTrip() throws {
        let cards: [ChatCard] = [
            .weather(WeatherCard(city: "上海", temperature: 12, condition: "多云", high: 15, low: 8)),
            .stock(StockCard(title: "大盘", rows: [StockCardRow(name: "上证指数", price: "3200", percent: "+1.0%", change: 1)] , footnote: nil)),
            .todo(TodoCard(title: "交周报", detail: nil, state: .added)),
            .diary(DiaryCard(title: "今天", detail: "已写进足迹")),
            .news(NewsCard(title: "标题", source: "GameSpot", summary: "摘要", link: URL(string: "https://example.com/a"))),
            .ranking(RankingCard(title: "App Store 免费榜", kind: "appFree", rows: [
                RankingCardRow(rank: 1, name: "某游戏", subtitle: "某厂商")
            ])),
            .github(GitHubCard(title: "GitHub Trending", rows: [
                GitHubCardRow(fullName: "llama.cpp", language: "C++", stars: "62.1k", todayStars: "+812")
            ])),
            .music(MusicCard(title: "晴空", subtitle: "本地文件", isPlaying: true)),
            .place(PlaceCard(name: "我的位置", address: "上海市", latitude: 31.2, longitude: 121.4)),
            .plan(PlanCard(title: "今天的安排", intro: "先处理逾期的", items: [
                PlanItem(title: "晨跑", start: Date(timeIntervalSince1970: 760000000), priority: 1)
            ]))
        ]

        let data = try encoder.encode(cards)
        let restored = try decoder.decode([ChatCard].self, from: data)

        XCTAssertEqual(restored.count, 10)
        guard case .plan(let plan) = restored[9] else {
            return XCTFail("plan 卡片丢了")
        }
        XCTAssertEqual(plan.items.first?.title, "晨跑")
        guard case .github(let github) = restored[6] else {
            return XCTFail("github 卡片丢了")
        }
        XCTAssertEqual(github.rows.first?.fullName, "llama.cpp")
    }

    /// 旧版本消息里只有 4 类卡片，读新代码不能崩
    func testLegacyFourCardTypesStillDecode() throws {
        let json = """
        {"type":"weather","weather":{"city":"上海","temperature":12,"condition":"多云","high":15,"low":8}}
        """
        let card = try decoder.decode(ChatCard.self, from: Data(json.utf8))
        guard case .weather(let weather) = card else {
            return XCTFail("天气卡没读出来")
        }
        XCTAssertEqual(weather.city, "上海")
    }

    /// 收据缺字段时用默认值，不丢整条日志
    func testReceiptDecodesWithMissingFields() throws {
        let json = """
        {"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","summary":"新建待办「买伞」"}
        """
        let receipt = try decoder.decode(ActionReceipt.self, from: Data(json.utf8))
        XCTAssertEqual(receipt.summary, "新建待办「买伞」")
        XCTAssertEqual(receipt.action, "")
        XCTAssertFalse(receipt.undoable)
        XCTAssertFalse(receipt.undone)
        XCTAssertNil(receipt.payload)
    }

    /// 批量写入的撤销负载要能落盘再读回来（PlanCard 的「全部写入」）
    func testReceiptBatchUndoPayloadRoundTrip() throws {
        let ids = [UUID(), UUID()]
        let receipt = ActionReceipt(
            action: "plan.apply",
            target: "今天的安排",
            summary: "写入 2 项日程",
            undoable: true,
            payload: .removeTodos(ids)
        )

        let data = try encoder.encode(receipt)
        let restored = try decoder.decode(ActionReceipt.self, from: data)

        guard case .removeTodos(let restoredIDs)? = restored.payload else {
            return XCTFail("撤销负载丢了")
        }
        XCTAssertEqual(restoredIDs, ids)
        XCTAssertTrue(restored.undoable)
    }
    /// 新增收据负载（记忆、持仓、闹钟）也要能落盘再读回来
    func testReceiptUndoNewPayloadsRoundTrip() throws {
        let memory = ActionReceipt(
            action: "memory.dislike",
            target: "GameSpot",
            summary: "少看「GameSpot」这类",
            undoable: true,
            payload: .removeMemory(UUID())
        )
        let position = ActionReceipt(
            action: "position.clear",
            target: "600519",
            summary: "把「贵州茅台」移出持仓",
            payload: .restorePosition(code: "600519", previous: StockPosition(shares: 100, cost: 1500))
        )
        let alarm = ActionReceipt(
            action: "alarm.set",
            target: "起床",
            summary: "设了 07:00 的闹钟",
            payload: .cancelAlarm("alarm-test")
        )

        let data = try encoder.encode([memory, position, alarm])
        let restored = try decoder.decode([ActionReceipt].self, from: data)

        XCTAssertEqual(restored.count, 3)
        guard case .removeMemory(let memoryID)? = restored[0].payload else {
            return XCTFail("记忆撤销负载丢了")
        }
        XCTAssertNotNil(memoryID)
        guard case .restorePosition(let code, let previous)? = restored[1].payload else {
            return XCTFail("持仓撤销负载丢了")
        }
        XCTAssertEqual(code, "600519")
        XCTAssertEqual(previous?.shares, 100)
        guard case .cancelAlarm(let identifier)? = restored[2].payload else {
            return XCTFail("闹钟撤销负载丢了")
        }
        XCTAssertEqual(identifier, "alarm-test")
    }
}