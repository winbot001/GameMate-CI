import XCTest
@testable import GameMate

/// 时段状态机：只判断时段与「要不要主动开口」，不携带任何内容压缩口径。
/// 内容完整性由 `ChatFullAnswerTests` 锁死。
final class AliveBrainTimeToneTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func date(_ hour: Int, _ minute: Int, day: Int = 11) -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = day
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components)!
    }

    func testPhaseBoundaries() {
        let tone = TimeTone.standard
        XCTAssertEqual(tone.phase(at: date(4, 59), calendar: calendar), .lateNight)
        XCTAssertEqual(tone.phase(at: date(5, 0), calendar: calendar), .dawn)
        XCTAssertEqual(tone.phase(at: date(9, 59), calendar: calendar), .dawn)
        XCTAssertEqual(tone.phase(at: date(10, 0), calendar: calendar), .day)
        XCTAssertEqual(tone.phase(at: date(18, 0), calendar: calendar), .evening)
        XCTAssertEqual(tone.phase(at: date(22, 59), calendar: calendar), .evening)
        XCTAssertEqual(tone.phase(at: date(23, 0), calendar: calendar), .lateNight)
        XCTAssertEqual(tone.phase(at: date(0, 30), calendar: calendar), .lateNight)
    }

    func testBoundaryHoursAreConfigurable() {
        let tone = TimeTone(dawnStartHour: 6, dayStartHour: 11, eveningStartHour: 19, lateNightStartHour: 22)
        XCTAssertEqual(tone.phase(at: date(5, 30), calendar: calendar), .lateNight)
        XCTAssertEqual(tone.phase(at: date(6, 0), calendar: calendar), .dawn)
        XCTAssertEqual(tone.phase(at: date(10, 59), calendar: calendar), .dawn)
        XCTAssertEqual(tone.phase(at: date(11, 0), calendar: calendar), .day)
        XCTAssertEqual(tone.phase(at: date(21, 59), calendar: calendar), .evening)
        XCTAssertEqual(tone.phase(at: date(22, 0), calendar: calendar), .lateNight)
    }

    /// 深夜只是「不主动开口」，不是「用户问了也不答」
    func testProfileOnlyGatesProactiveMessages() {
        let tone = TimeTone.standard
        XCTAssertFalse(tone.profile(at: date(23, 30), calendar: calendar).allowsProactive)
        XCTAssertFalse(tone.profile(at: date(3, 0), calendar: calendar).allowsProactive)
        XCTAssertTrue(tone.profile(at: date(6, 0), calendar: calendar).allowsProactive)
        XCTAssertTrue(tone.profile(at: date(14, 0), calendar: calendar).allowsProactive)
        XCTAssertTrue(tone.profile(at: date(20, 0), calendar: calendar).allowsProactive)
    }

    func testPromptFragmentNeverAsksForShorterAnswers() {
        // 时段已经不再向提示词注入任何语气/长度规则：只留 phase 与 allowsProactive。
        let tone = TimeTone.standard
        XCTAssertEqual(tone.profile(at: date(6, 0), calendar: calendar).phase, .dawn)
        XCTAssertEqual(tone.profile(at: date(23, 30), calendar: calendar).phase, .lateNight)
    }
}