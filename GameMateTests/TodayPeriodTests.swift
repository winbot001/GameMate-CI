import XCTest
import UIKit
@testable import GameMate

/// 今天页多时段背景：时段划分边界（清晨 05:00–10:59 / 白天 11:00–16:59 /
/// 傍晚·夜晚 17:00–04:59）、下一次切换点、素材命名约定、缺图时的降级配色，
/// 以及今天页跨段 / 回前台刷新和素材优先的接线护栏。
final class TodayPeriodTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? TimeZone(secondsFromGMT: 8 * 3600)!
        calendar.locale = Locale(identifier: "zh_CN")
        return calendar
    }

    private func date(_ hour: Int, _ minute: Int, _ second: Int = 0, day: Int = 19) -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        return calendar.date(from: components)!
    }

    // MARK: - 时段边界

    func testPeriodBoundaries() {
        let schedule = TodayPeriodSchedule.self
        XCTAssertEqual(schedule.period(at: date(0, 0), calendar: calendar), .evening, "00:00 属于傍晚/夜晚")
        XCTAssertEqual(schedule.period(at: date(4, 59, 59), calendar: calendar), .evening, "04:59:59 仍属于夜晚")
        XCTAssertEqual(schedule.period(at: date(5, 0), calendar: calendar), .morning, "05:00 切到清晨")
        XCTAssertEqual(schedule.period(at: date(10, 59, 59), calendar: calendar), .morning, "10:59:59 仍是清晨")
        XCTAssertEqual(schedule.period(at: date(11, 0), calendar: calendar), .noon, "11:00 切到白天")
        XCTAssertEqual(schedule.period(at: date(16, 59, 59), calendar: calendar), .noon, "16:59:59 仍是白天")
        XCTAssertEqual(schedule.period(at: date(17, 0), calendar: calendar), .evening, "17:00 切到傍晚/夜晚")
        XCTAssertEqual(schedule.period(at: date(23, 59, 59), calendar: calendar), .evening, "23:59:59 属于傍晚/夜晚")
    }

    func testPeriodCoversEveryHourOfDay() {
        let expected: [TodayPeriod] = (0..<24).map { hour in
            if hour < 5 { return .evening }
            if hour < 11 { return .morning }
            if hour < 17 { return .noon }
            return .evening
        }
        for hour in 0..<24 {
            XCTAssertEqual(
                TodayPeriodSchedule.period(at: date(hour, 0), calendar: calendar),
                expected[hour],
                "\(hour):00 时段不符"
            )
            XCTAssertEqual(
                TodayPeriodSchedule.period(at: date(hour, 59, 59), calendar: calendar),
                expected[hour],
                "\(hour):59:59 时段不符"
            )
        }
    }

    func testPeriodUsesProvidedLocalCalendar() {
        // 同一时刻：UTC 04:30 仍是夜晚，上海本地 12:30 已是白天
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let instant = utc.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 4, minute: 30))!
        XCTAssertEqual(TodayPeriodSchedule.period(at: instant, calendar: utc), .evening)
        XCTAssertEqual(TodayPeriodSchedule.period(at: instant, calendar: calendar), .noon)
    }

    // MARK: - 下一次切换点

    func testNextBoundary() {
        let schedule = TodayPeriodSchedule.self
        XCTAssertEqual(schedule.nextBoundary(after: date(4, 59), calendar: calendar), date(5, 0))
        XCTAssertEqual(schedule.nextBoundary(after: date(5, 0), calendar: calendar), date(11, 0), "刚好在边界上时取下一个边界")
        XCTAssertEqual(schedule.nextBoundary(after: date(10, 59, 59), calendar: calendar), date(11, 0))
        XCTAssertEqual(schedule.nextBoundary(after: date(11, 0), calendar: calendar), date(17, 0))
        XCTAssertEqual(schedule.nextBoundary(after: date(16, 59, 59), calendar: calendar), date(17, 0))
        XCTAssertEqual(schedule.nextBoundary(after: date(17, 0), calendar: calendar), date(5, 0, day: 20), "17:00 之后跨到次日 05:00")
        XCTAssertEqual(schedule.nextBoundary(after: date(23, 30), calendar: calendar), date(5, 0, day: 20))
        XCTAssertEqual(schedule.nextBoundary(after: date(0, 10), calendar: calendar), date(5, 0), "凌晨 00:10 的下一边界是当天 05:00")
    }

    // MARK: - 启动参数覆盖

    func testLaunchOverride() {
        XCTAssertNil(TodayPeriodSchedule.launchOverride(arguments: ["GameMate"]))
        XCTAssertNil(TodayPeriodSchedule.launchOverride(arguments: ["GameMate", "-todayPeriod"]))
        XCTAssertNil(TodayPeriodSchedule.launchOverride(arguments: ["GameMate", "-todayPeriod", "midnight"]))
        XCTAssertEqual(TodayPeriodSchedule.launchOverride(arguments: ["GameMate", "-todayPeriod", "morning"]), .morning)
        XCTAssertEqual(TodayPeriodSchedule.launchOverride(arguments: ["GameMate", "-todayPeriod", "noon"]), .noon)
        XCTAssertEqual(TodayPeriodSchedule.launchOverride(arguments: ["GameMate", "-todayPeriod", "Evening"]), .evening)
    }

    func testEffectivePeriodHonorsOverride() {
        XCTAssertEqual(TodayPeriodSchedule.effectivePeriod(at: date(14, 0), calendar: calendar), .noon)
        XCTAssertEqual(
            TodayPeriodSchedule.effectivePeriod(at: date(14, 0), calendar: calendar, override: .morning),
            .morning
        )
    }

    // MARK: - 素材命名约定

    func testAssetNamesFollowConvention() {
        XCTAssertEqual(TodayPeriod.morning.assetName, "TodayMorning")
        XCTAssertEqual(TodayPeriod.noon.assetName, "TodayNoon")
        XCTAssertEqual(TodayPeriod.evening.assetName, "TodayEvening")
        XCTAssertEqual(Set(TodayPeriod.allCases.map(\.assetName)).count, TodayPeriod.allCases.count)
        XCTAssertFalse(TodayPeriod.morning.title.isEmpty)
    }

    // MARK: - 缺图时的降级配色

    func testFallbackTonesDifferByPeriodAndScheme() {
        let morningLight = TodayBackdropTone.tone(for: .morning, dark: false)
        let noonLight = TodayBackdropTone.tone(for: .noon, dark: false)
        let eveningLight = TodayBackdropTone.tone(for: .evening, dark: false)
        let morningDark = TodayBackdropTone.tone(for: .morning, dark: true)
        let noonDark = TodayBackdropTone.tone(for: .noon, dark: true)
        let eveningDark = TodayBackdropTone.tone(for: .evening, dark: true)

        XCTAssertEqual(Set([morningLight, noonLight, eveningLight].map { hex($0.sky[0]) }).count, 3, "浅色三个时段天空不同")
        XCTAssertEqual(Set([morningDark, noonDark, eveningDark].map { hex($0.sky[0]) }).count, 3, "深色三个时段天空不同")

        // 中午太阳最高，傍晚低于清晨
        XCTAssertLessThan(noonLight.sunCenter.y, eveningLight.sunCenter.y)
        XCTAssertLessThan(eveningLight.sunCenter.y, morningLight.sunCenter.y)
        XCTAssertNotEqual(hex(noonLight.lake[0]), hex(eveningLight.lake[0]))

        // 未指定时段时保持原 Mist 山景配色，其他页面不受影响
        let legacyLight = TodayBackdropTone.tone(for: nil, dark: false)
        XCTAssertEqual(hex(legacyLight.sky[0]), 0xB5D7E5)
        XCTAssertEqual(TodayBackdropTone.skyLocations, [0, 0.5, 1])
        XCTAssertEqual(legacyLight.sunCenter, CGPoint(x: 752, y: 474))
    }

    func testRendererCachesPerPeriod() {
        let morning = MistBackdropRenderer.image(style: .front, dark: false, period: .morning)
        let morningAgain = MistBackdropRenderer.image(style: .front, dark: false, period: .morning)
        let noon = MistBackdropRenderer.image(style: .front, dark: true, period: .noon)
        XCTAssertTrue(morning === morningAgain, "同一时段复用缓存位图")
        XCTAssertFalse(morning === noon, "不同时段 / 明暗分开缓存")
        XCTAssertEqual(morning.size, CGSize(width: 804, height: 1748))
    }

    // MARK: - 整图素材是否真的放进了资源目录

    /// 6 张整图都已编入 App 资源目录：每个时段浅色 / 深色都能按 assetName 命中，
    /// 且深色版本与浅色版本确实是两张不同的图（appearances 生效）。
    func testBackdropAssetsLoadForEveryPeriodAndScheme() throws {
        for period in TodayPeriod.allCases {
            let light = try XCTUnwrap(TodayPeriodAsset.image(for: period, dark: false), "缺 \(period.assetName) 浅色整图")
            let dark = try XCTUnwrap(TodayPeriodAsset.image(for: period, dark: true), "缺 \(period.assetName) 深色整图")
            XCTAssertEqual(light.size, CGSize(width: 1206, height: 2622), "\(period.assetName) 浅色尺寸")
            XCTAssertEqual(dark.size, CGSize(width: 1206, height: 2622), "\(period.assetName) 深色尺寸")
            let lightData = try XCTUnwrap(light.pngData())
            let darkData = try XCTUnwrap(dark.pngData())
            XCTAssertNotEqual(lightData, darkData, "\(period.assetName) 深色应与浅色不同")
        }
        // 三个时段的浅色整图互不相同
        let firstBytes = try TodayPeriod.allCases.map { period in
            try XCTUnwrap(TodayPeriodAsset.image(for: period, dark: false)?.pngData())
        }
        XCTAssertEqual(Set(firstBytes).count, TodayPeriod.allCases.count, "三个时段应各有一张不同的整图")
    }

    func testBackdropAssetFoldersAndContentsAreWellFormed() throws {
        let assets = repoRoot().appendingPathComponent("GameMate/Assets.xcassets")
        for period in TodayPeriod.allCases {
            let folder = assets.appendingPathComponent("\(period.assetName).imageset")
            let contents = try Data(contentsOf: folder.appendingPathComponent("Contents.json"))
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: contents) as? [String: Any])
            let images = try XCTUnwrap(json["images"] as? [[String: Any]])
            XCTAssertEqual(images.count, 2, "\(period.assetName) 应有浅色 + 深色两张")
            let light = images.first { $0["appearances"] == nil }
            let dark = images.first { ($0["appearances"] as? [[String: String]])?.first?["value"] == "dark" }
            XCTAssertNotNil(light?["filename"], "\(period.assetName) 缺浅色 filename")
            XCTAssertNotNil(dark?["filename"], "\(period.assetName) 缺深色 filename")
            for item in images {
                XCTAssertEqual(item["idiom"] as? String, "universal")
                let filename = try XCTUnwrap(item["filename"] as? String)
                let file = folder.appendingPathComponent(filename)
                let bytes = try Data(contentsOf: file)
                // PNG 魔数 + IHDR 尺寸 1206 × 2622，单张 < 1.5 MB
                XCTAssertEqual(Array(bytes.prefix(8)), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A], "\(filename) 不是 PNG")
                let width = Int(bytes[16]) << 24 | Int(bytes[17]) << 16 | Int(bytes[18]) << 8 | Int(bytes[19])
                let height = Int(bytes[20]) << 24 | Int(bytes[21]) << 16 | Int(bytes[22]) << 8 | Int(bytes[23])
                XCTAssertEqual(width, 1206, "\(filename) 宽度")
                XCTAssertEqual(height, 2622, "\(filename) 高度")
                XCTAssertLessThan(bytes.count, 1_500_000, "\(filename) 体积应小于 1.5 MB")
            }
        }
    }

    // MARK: - 视图接线护栏

    @MainActor
    func testTodayViewRefreshesBackdropOnPeriodChange() throws {
        let home = try codeOnly("GameMate/Views/MistHomeView.swift")
        XCTAssertTrue(home.contains("MistBackdrop(style: .front, period: todayPeriod)"))
        XCTAssertTrue(home.contains("TodayPeriodSchedule.effectivePeriod"))
        XCTAssertTrue(home.contains("TodayPeriodSchedule.nextBoundary"))
        XCTAssertTrue(home.contains(".task(id: scenePhase)"))
        XCTAssertTrue(home.contains("onChange(of: scenePhase)"))
        XCTAssertTrue(home.contains("refreshTodayPeriod()"))

        let theme = try codeOnly("GameMate/Core/MistTheme.swift")
        XCTAssertTrue(theme.contains("TodayPeriodAsset.image(for: period, dark: dark)"), "有整图素材时优先用素材")
        XCTAssertTrue(theme.contains("TodayBackdropTone.tone(for: period, dark: dark)"), "缺图时回退时段配色")
        XCTAssertTrue(theme.contains("tone.washTop"), "降级方案带时段色调遮罩")
    }

    private func hex(_ color: UIColor) -> UInt32 {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(color.getRed(&r, green: &g, blue: &b, alpha: &a))
        return (UInt32((r * 255).rounded()) << 16)
            | (UInt32((g * 255).rounded()) << 8)
            | UInt32((b * 255).rounded())
    }

    private func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func codeOnly(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix("//") && !$0.hasPrefix("/*") && !$0.hasPrefix("*") }
            .joined(separator: "\n")
    }
}
