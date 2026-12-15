import XCTest
@testable import GameMate

final class ChatMessageTests: XCTestCase {
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    /// 老版本只存了 text，读进来要变成一段文字，别把历史丢掉
    func testLegacyMessageDecodesIntoTextPart() throws {
        let json = """
        [{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","role":"user","text":"你好","date":760000000}]
        """
        let messages = try decoder.decode([ChatMessage].self, from: Data(json.utf8))

        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0].text, "你好")
        XCTAssertEqual(messages[0].parts.count, 1)
        XCTAssertTrue(messages[0].places.isEmpty)
        XCTAssertTrue(messages[0].sources.isEmpty)
    }

    /// 卡片跟着消息一起落盘，重启后还能读出来
    func testPartsRoundTrip() throws {
        let message = ChatMessage(role: .assistant, parts: [
            .text("星巴克步行 6 分钟"),
            .places([
                ChatPlace(
                    id: "p1",
                    name: "星巴克（网商路店）",
                    address: "网商路 399 号",
                    latitude: 30.18,
                    longitude: 120.19,
                    distanceMeters: 420
                )
            ]),
            .sources([ChatSource(title: "大众点评", url: URL(string: "https://example.com/a")!)])
        ])

        let data = try encoder.encode([message])
        let restored = try decoder.decode([ChatMessage].self, from: data)

        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(restored[0].text, "星巴克步行 6 分钟")
        XCTAssertEqual(restored[0].places.first?.name, "星巴克（网商路店）")
        XCTAssertEqual(restored[0].places.first?.distanceMeters, 420)
        XCTAssertEqual(restored[0].sources.first?.title, "大众点评")
    }

    /// 只有文字时不要凭空造出空卡片片段
    func testTextOnlyMessageHasNoCards() {
        let message = ChatMessage(role: .assistant, text: "好的")

        XCTAssertEqual(message.parts.count, 1)
        XCTAssertEqual(message.text, "好的")
        XCTAssertTrue(message.places.isEmpty)
        XCTAssertTrue(message.sources.isEmpty)
    }

    /// 将来新增的片段类型，老版本读不懂时跳过它，别把整段对话读没
    func testUnknownPartIsSkipped() throws {
        let json = """
        [{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","role":"assistant","date":760000000,"parts":[
          {"type":"hologram","payload":"x"},
          {"type":"text","text":"还在"}
        ]}]
        """

        let messages = try decoder.decode([ChatMessage].self, from: Data(json.utf8))

        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0].text, "还在")
        XCTAssertEqual(messages[0].parts.count, 1)
    }

    /// 行情卡跟着消息落盘，重启后还能画出来
    func testCardsRoundTrip() throws {
        let message = ChatMessage(role: .assistant, parts: [
            .text("大盘这样"),
            .cards([
                .stock(StockCard(
                    title: "大盘",
                    rows: [
                        StockCardRow(name: "上证指数", price: "3606.49", percent: "+3.73%", change: 129.7)
                    ],
                    footnote: "14:32"
                ))
            ])
        ])

        let data = try encoder.encode([message])
        let restored = try decoder.decode([ChatMessage].self, from: data)

        let card = try XCTUnwrap(restored.first?.cards.first)
        guard case .stock(let stock) = card else {
            return XCTFail("卡片类型丢了")
        }
        XCTAssertEqual(stock.title, "大盘")
        XCTAssertEqual(stock.rows.first?.name, "上证指数")
        XCTAssertEqual(stock.rows.first?.price, "3606.49")
    }
}
