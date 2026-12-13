import XCTest
@testable import GameMate

@MainActor
final class ProactiveBriefTests: XCTestCase {

    private func time(hour: Int) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) ?? Date()
    }

    /// 只在早上和晚上主动说话，中午和凌晨不打扰
    func testOnlyMorningAndEveningAreDue() {
        XCTAssertEqual(ProactiveBrief.dueSlot(now: time(hour: 7)), .morning)
        XCTAssertEqual(ProactiveBrief.dueSlot(now: time(hour: 21)), .evening)
        XCTAssertNil(ProactiveBrief.dueSlot(now: time(hour: 15)))
        XCTAssertNil(ProactiveBrief.dueSlot(now: time(hour: 3)))
    }

    /// 同一档同一天只发一次：换了日子才重新算
    func testDeliveryTokenIsPerDayPerSlot() {
        ProactiveBrief.resetDelivery()

        let morning = time(hour: 8)
        XCTAssertFalse(ProactiveBrief.hasDelivered(.morning, now: morning))

        ProactiveBrief.markDelivered(.morning, now: morning)
        XCTAssertTrue(ProactiveBrief.hasDelivered(.morning, now: morning))
        XCTAssertFalse(ProactiveBrief.hasDelivered(.evening, now: morning))

        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: morning) ?? morning
        XCTAssertFalse(ProactiveBrief.hasDelivered(.morning, now: tomorrow))

        ProactiveBrief.resetDelivery()
    }

    /// 「今天别打扰」只管今天，明天自动恢复
    func testMuteOnlyAppliesToToday() {
        ProactiveBrief.unmute()

        let morning = time(hour: 8)
        XCTAssertFalse(ProactiveBrief.isMutedToday(now: morning))

        ProactiveBrief.muteToday(now: morning)
        XCTAssertTrue(ProactiveBrief.isMutedToday(now: morning))

        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: morning) ?? morning
        XCTAssertFalse(ProactiveBrief.isMutedToday(now: tomorrow))

        ProactiveBrief.unmute()
        XCTAssertFalse(ProactiveBrief.isMutedToday(now: morning))
    }
}

extension ProactiveBriefTests {
    func testCustomBriefWindows() {
        let now = time(hour: 7)
        XCTAssertNil(ProactiveBrief.dueSlot(now: now, morningStart: 9))
        XCTAssertEqual(ProactiveBrief.dueSlot(now: time(hour: 9), morningStart: 9), .morning)
        XCTAssertEqual(ProactiveBrief.dueSlot(now: time(hour: 18), eveningStart: 18), .evening)
    }
}
