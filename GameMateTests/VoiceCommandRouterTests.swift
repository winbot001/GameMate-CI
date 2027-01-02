import XCTest
@testable import GameMate

final class VoiceCommandRouterTests: XCTestCase {
    func testRoutesNaturalCommands() {
        let commands = [
            "明天七点叫我",
            "明早喊我起床",
            "看看我的待办",
            "今天有什么安排",
            "声音小一点",
            "帮我查下明天天气",
            "茅台多少钱",
            "把刚才说的记到日记",
            "每周三晚上复盘",
            "取消刚才那个",
            "帮我订个明早八点的闹钟"
        ]

        for command in commands {
            XCTAssertTrue(VoiceCommandRouter.shouldRoute(command), "应该识别为指令：\(command)")
        }
    }

    func testLeavesCasualChatAlone() {
        let chats = [
            "今天心情不错",
            "给我讲个笑话",
            "明天见",
            "你觉得这部电影怎么样",
            "这道题怎么做",
            "我待会再想想"
        ]

        for chat in chats {
            XCTAssertFalse(VoiceCommandRouter.shouldRoute(chat), "不该当成指令：\(chat)")
        }
    }

    func testTimePlusRequestIsCommand() {
        XCTAssertTrue(VoiceCommandRouter.shouldRoute("帮我定个明早七点的"))
        XCTAssertFalse(VoiceCommandRouter.shouldRoute("帮我讲一段历史"))
    }
}