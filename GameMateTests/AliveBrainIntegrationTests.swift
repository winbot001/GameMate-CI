import XCTest
@testable import GameMate

/// 活人感 3.0 合体：关系天数、分条停顿、深夜边界。
@MainActor
final class AliveBrainIntegrationTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func date(day: Int, hour: Int = 12, minute: Int = 0) -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = day
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components)!
    }

    func testRelationshipUsesInjectedFirstLaunch() {
        let first = date(day: 1)
        let now = date(day: 11)
        XCTAssertEqual(
            RelationshipContext.daysKnown(now: now, calendar: calendar, firstLaunchAt: first),
            11
        )

        let prompt = RelationshipContext.promptFragment(
            now: now,
            messages: [],
            openLoopCount: 3,
            firstLaunchAt: first,
            calendar: calendar
        )
        XCTAssertTrue(prompt.contains("认识第 11 天"))
        XCTAssertTrue(prompt.contains("3 件没聊完的事"))
    }

    func testLateNightMatchesQuietAndToneBoundary() {
        XCTAssertEqual(
            TimeTone.standard.profile(at: date(day: 11, hour: 23, minute: 30)).phase,
            .lateNight
        )
        XCTAssertEqual(
            TimeTone.standard.profile(at: date(day: 11, hour: 4, minute: 59)).phase,
            .lateNight
        )
        XCTAssertEqual(
            TimeTone.standard.profile(at: date(day: 11, hour: 6, minute: 0)).phase,
            .dawn
        )
    }

    /// 一条回复就是一个气泡：不再按句拆段、不再逐条上屏
    func testAssistantReplyStaysInOneBubble() {
        let message = ChatMessage(
            role: .assistant,
            text: "先做最小版本。等跑通了，再补动画和音效。"
        )
        XCTAssertEqual(ChatBubblePresentation.segments(for: message.text), [message.text])
    }
}