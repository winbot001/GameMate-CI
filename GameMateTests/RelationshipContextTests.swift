import XCTest
@testable import GameMate

/// 活人感 3.0 · 关系上下文
@MainActor
final class RelationshipContextTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "RelationshipContextTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func date(_ day: Int, _ hour: Int = 12) -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = day
        components.hour = hour
        return calendar.date(from: components)!
    }

    func testFirstLaunchIsInitializedWithoutBlocking() {
        let now = date(11)
        XCTAssertEqual(RelationshipContext.daysKnown(now: now, defaults: defaults, calendar: calendar), 1)
        XCTAssertNotNil(defaults.object(forKey: RelationshipContext.firstLaunchKey))
    }

    func testDaysKnownCountsFirstDayAsOne() {
        defaults.set(date(1), forKey: RelationshipContext.firstLaunchKey)
        XCTAssertEqual(RelationshipContext.daysKnown(now: date(1), defaults: defaults, calendar: calendar), 1)
        XCTAssertEqual(RelationshipContext.daysKnown(now: date(11), defaults: defaults, calendar: calendar), 11)
    }

    func testRecentInteractionCountOnlyCountsLastSevenDaysOfUserMessages() {
        let now = date(11)
        let messages = [
            ChatMessage(role: .user, text: "今天聊两句", date: now),
            ChatMessage(role: .assistant, text: "好", date: now),
            ChatMessage(role: .user, text: "两天前", date: now.addingTimeInterval(-2 * 24 * 3600)),
            ChatMessage(role: .user, text: "九天前", date: now.addingTimeInterval(-9 * 24 * 3600))
        ]
        XCTAssertEqual(
            RelationshipContext.recentInteractionCount(messages: messages, now: now, calendar: calendar),
            2
        )
    }

    func testPromptInjectsRelationshipFactsWithoutChangingMemory() {
        defaults.set(date(1), forKey: RelationshipContext.firstLaunchKey)
        let messages = [ChatMessage(role: .user, text: "在吗", date: date(11))]
        let prompt = RelationshipContext.promptFragment(
            now: date(11),
            messages: messages,
            openLoopCount: 2,
            defaults: defaults,
            calendar: calendar
        )
        XCTAssertTrue(prompt.contains("认识第 11 天"))
        XCTAssertTrue(prompt.contains("最近 7 天聊了 1 次"))
        XCTAssertTrue(prompt.contains("2 件没聊完的事"))
        XCTAssertTrue(prompt.contains("不用刻意提"))
    }
}