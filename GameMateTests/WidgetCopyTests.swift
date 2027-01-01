import XCTest
@testable import GameMate

final class WidgetCopyTests: XCTestCase {
    func testFourPeriodBoundaries() {
        XCTAssertEqual(WidgetTimePeriod.resolve(hour: 4), .lateNight)
        XCTAssertEqual(WidgetTimePeriod.resolve(hour: 5), .dawn)
        XCTAssertEqual(WidgetTimePeriod.resolve(hour: 9), .dawn)
        XCTAssertEqual(WidgetTimePeriod.resolve(hour: 10), .day)
        XCTAssertEqual(WidgetTimePeriod.resolve(hour: 17), .day)
        XCTAssertEqual(WidgetTimePeriod.resolve(hour: 18), .evening)
        XCTAssertEqual(WidgetTimePeriod.resolve(hour: 22), .evening)
        XCTAssertEqual(WidgetTimePeriod.resolve(hour: 23), .lateNight)
        XCTAssertEqual(WidgetTimePeriod.resolve(hour: 0), .lateNight)
        XCTAssertEqual(WidgetTimePeriod.resolve(hour: 24), .lateNight)
        XCTAssertEqual(WidgetTimePeriod.resolve(hour: -1), .lateNight)
    }

    func testPresenceLineForEveryPeriodIsNonEmpty() {
        for period in WidgetTimePeriod.allCases {
            let line = WidgetPresenceCopy.presenceLine(
                period: period,
                oneThing: "写周报",
                openLoop: "周末把书看完",
                eveningClosed: false,
                seed: 0
            )
            XCTAssertFalse(line.isEmpty, "\(period) 的存在感短句不能为空")
        }
    }

    func testLateNightCopyIsQuiet() {
        let line = WidgetPresenceCopy.presenceLine(
            period: .lateNight,
            oneThing: "写周报",
            openLoop: "周末把书看完",
            eveningClosed: false,
            seed: 3
        )
        XCTAssertTrue(line.contains("睡"), "深夜必须催睡，而不是打鸡血：\(line)")
        XCTAssertFalse(line.contains("加油"))
    }

    func testEveningClosedUsesClosedCopy() {
        let line = WidgetPresenceCopy.presenceLine(
            period: .day,
            oneThing: "写周报",
            openLoop: "",
            eveningClosed: true,
            seed: 0
        )
        XCTAssertTrue(line.contains("收好"))
    }

    func testInlineTextMatchesSpecExamples() {
        XCTAssertEqual(
            WidgetPresenceCopy.inlineText(period: .day, pendingTodoCount: 2, todaySteps: 4_820, eveningClosed: false),
            "鲸 · 还有 2 件事 · 4,820 步"
        )
        XCTAssertEqual(
            WidgetPresenceCopy.inlineText(period: .lateNight, pendingTodoCount: 2, todaySteps: 4_820, eveningClosed: false),
            "鲸 · 该睡了"
        )
        XCTAssertEqual(
            WidgetPresenceCopy.inlineText(period: .evening, pendingTodoCount: 0, todaySteps: 12_345, eveningClosed: false),
            "鲸 · 今天清空了 · 12,345 步"
        )
        XCTAssertEqual(
            WidgetPresenceCopy.inlineText(period: .day, pendingTodoCount: 3, todaySteps: 100, eveningClosed: true),
            "鲸 · 今天收好了"
        )
    }

    func testGroupedNumbers() {
        XCTAssertEqual(WidgetPresenceCopy.grouped(0), "0")
        XCTAssertEqual(WidgetPresenceCopy.grouped(999), "999")
        XCTAssertEqual(WidgetPresenceCopy.grouped(1_000), "1,000")
        XCTAssertEqual(WidgetPresenceCopy.grouped(4_820), "4,820")
        XCTAssertEqual(WidgetPresenceCopy.grouped(1_234_567), "1,234,567")
        XCTAssertEqual(WidgetPresenceCopy.grouped(-4_820), "-4,820")
    }

    func testRectangularFallsBackToOpenLoop() {
        let snapshot = WidgetSnapshot(openLoopTitle: "周末把书看完")
        XCTAssertTrue(WidgetPresenceCopy.rectangularTitle(snapshot, period: .day).contains("周末把书看完"))
        XCTAssertTrue(WidgetPresenceCopy.rectangularNote(snapshot, period: .day).contains("步"))
    }

    func testDaysTogetherCopy() {
        XCTAssertEqual(WidgetPresenceCopy.daysTogetherText(1), "认识第 1 天")
        XCTAssertEqual(WidgetPresenceCopy.daysTogetherText(12), "认识第 12 天")
        XCTAssertEqual(WidgetPresenceCopy.offPhoneText(0), "还没放下手机")
        XCTAssertEqual(WidgetPresenceCopy.offPhoneText(36), "放下手机 36 分钟")
    }
}