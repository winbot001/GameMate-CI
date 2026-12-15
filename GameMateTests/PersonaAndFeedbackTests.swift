import XCTest
@testable import GameMate

/// 主动消息静默窗口。
///
/// 说明：这里原来的「鲸的性格」两个滑块与「去 AI 腔宪法」已经整体删除——
/// 它们把大模型的回答压成「像微信聊天的一两句」，丢的正是用户要的内容。
/// 现在系统提示只保留身份 + 工具规则 + 本地上下文（断言在 `ChatFullAnswerTests`）。
@MainActor
final class PersonaAndFeedbackTests: XCTestCase {

    /// 深夜与刚专注完的降噪判定
    func testProactiveQuietWindows() {
        let calendar = Calendar.current
        guard let late = calendar.date(bySettingHour: 23, minute: 50, second: 0, of: Date()),
              let early = calendar.date(bySettingHour: 7, minute: 0, second: 0, of: Date()),
              let midday = calendar.date(bySettingHour: 14, minute: 0, second: 0, of: Date()) else {
            return XCTFail("构造时间失败")
        }

        XCTAssertTrue(ProactiveQuiet.isQuiet(at: late))
        XCTAssertFalse(ProactiveQuiet.isQuiet(at: early))
        XCTAssertFalse(ProactiveQuiet.isQuiet(at: midday))
        XCTAssertFalse(ProactiveQuiet.justFinishedFocus(now: midday))
    }
}