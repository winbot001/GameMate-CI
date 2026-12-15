import XCTest
@testable import GameMate

final class DailyQuotesTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        calendar.locale = Locale(identifier: "zh_CN")
        return calendar
    }

    private func time(_ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: hour, minute: minute)) ?? Date()
    }

    /// 半小时一档：10:29 和 10:00 是同一档，10:30 进入下一档
    func testSlotChangesEveryThirtyMinutes() {
        let first = DailyQuotes.slotIndex(now: time(10, 0), calendar: calendar)
        let same = DailyQuotes.slotIndex(now: time(10, 29), calendar: calendar)
        let next = DailyQuotes.slotIndex(now: time(10, 30), calendar: calendar)

        XCTAssertEqual(first, same)
        XCTAssertEqual(next, first + 1)
    }

    func testNextChangeIsTheNextBoundary() {
        let next = DailyQuotes.nextChange(now: time(10, 7))
        // 用同一个时区读回来：模拟器可能是 UTC，直接按本地时区断言会挂
        let components = calendar.dateComponents([.hour, .minute], from: next)

        XCTAssertEqual(components.hour, 10)
        XCTAssertEqual(components.minute, 30)
    }

    func testConsecutiveSlotsShowDifferentQuotes() {
        XCTAssertNotEqual(
            DailyQuotes.quote(now: time(10, 29)).id,
            DailyQuotes.quote(now: time(10, 30)).id
        )
    }

    /// 一天 48 个时段不能出现重复，否则半小时一换就没意义
    func testOneDayHasNoRepeatedQuotes() {
        var seen = Set<String>()
        let start = time(0, 0)

        for slot in 0..<DailyQuotes.slotsPerDay {
            let date = start.addingTimeInterval(TimeInterval(slot * DailyQuotes.slotMinutes * 60))
            seen.insert(DailyQuotes.quote(now: date).id)
        }

        XCTAssertEqual(seen.count, DailyQuotes.slotsPerDay)
    }

    /// 文库至少要能撑满一天
    func testLibraryCoversAWholeDay() {
        XCTAssertGreaterThan(DailyQuotes.all.count, DailyQuotes.slotsPerDay)
    }

    /// 1440 句的文库要真的从资源里读出来；退回兜底说明资源没打进包
    func testLibraryComesFromResource() {
        XCTAssertGreaterThanOrEqual(DailyQuotes.all.count, 1400)
    }

    /// 醍醐灌顶切到名人名句后，文库必须有足够多、带出处、不重复的名句。
    func testFamousQuoteCategoryIsRichAndAttributed() {
        let famous = DailyQuotes.all.filter { $0.category == .famousQuotes }
        XCTAssertGreaterThanOrEqual(famous.count, 100)
        XCTAssertTrue(famous.allSatisfy { !$0.text.isEmpty && !$0.source.isEmpty })
        XCTAssertTrue(famous.allSatisfy { $0.text.count >= 6 })
        XCTAssertEqual(Set(famous.map(\.id)).count, famous.count)
    }

    /// 全系统统一叫「鲸」：核心固定文案不允许残留旧称呼。
    func testBrandCopyHasNoLegacyName() {
        XCTAssertEqual(Brand.name, "鲸")
        var samples = Brand.coreCopy
        samples.append(TodaySummaryComposer.summary(snapshot: nil, period: .day))
        samples.append(WidgetPresenceCopy.inlineText(
            period: .day,
            pendingTodoCount: 2,
            todaySteps: 4820,
            eveningClosed: false
        ))
        samples.append(WidgetPresenceCopy.rectangularNote(
            WidgetSnapshot(pendingTodoCount: 1, todaySteps: 3000),
            period: .day
        ))
        // 用 Unicode 拼出旧称呼，避免仓库里再次出现这两个字。
        let legacyName = "\u{9CB8}\u{9C7C}"
        XCTAssertFalse(samples.contains { $0.contains(legacyName) })
    }
}
