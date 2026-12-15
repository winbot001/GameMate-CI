import XCTest
@testable import GameMate

/// P3 入口收口：今天页保留醒目的「醍醐灌顶」和一个「鲸的记忆」入口。
final class ConvergenceP3EntryTests: XCTestCase {
    private func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    /// 只检查会编译的代码行；注释里会解释「为什么删掉」，不该被当成违规。
    private func codeOnly(_ relativePath: String) throws -> String {
        let url = repoRoot().appendingPathComponent(relativePath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("源码不在预期的检出路径：\(url.path)")
        }
        let source = try String(contentsOf: url, encoding: .utf8)
        return source
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix("//") && !$0.hasPrefix("/*") && !$0.hasPrefix("*") }
            .joined(separator: "\n")
    }

    private func count(_ needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

    // MARK: - 今天页

    func testTodayPageRemovedDailyMomentAndQuickActions() throws {
        let dashboard = try codeOnly("GameMate/Views/DashboardView.swift")

        for banned in [
            "DailyMomentCard(",
            "DailyMomentEngine",
            "今日一刻",
            "AnswerQuickActions",
            "FocusIslandControl"
        ] {
            XCTAssertFalse(dashboard.contains(banned), "今天页不该再出现 \(banned)")
        }
    }

    func testTodayPageHasExactlyOneMemoryEntry() throws {
        let dashboard = try codeOnly("GameMate/Views/DashboardView.swift")

        XCTAssertEqual(count("MemoryCenterEntryRow", in: dashboard), 1)
        XCTAssertFalse(dashboard.contains("MemoryView()"))
        XCTAssertFalse(dashboard.contains("FirstTimesSheet("))
        XCTAssertFalse(dashboard.contains("FirstTimesHintRow"))
    }

    func testTodayPageRestoresProminentDailyQuote() throws {
        let dashboard = try codeOnly("GameMate/Views/DashboardView.swift")

        XCTAssertTrue(dashboard.contains("QuotePassageView("))
        XCTAssertTrue(dashboard.contains("醍醐灌顶"))
        XCTAssertTrue(dashboard.contains("sheet = .library"))

        for banned in ["DailyQuizCardView", "dailySection", "dailyPlaySection"] {
            XCTAssertFalse(dashboard.contains(banned), "今天页不该再出现旧入口 \(banned)")
        }
    }

    // MARK: - 体验区

    func testExperiencePageMergesShelfIntoOneMemoryEntry() throws {
        let notes = try codeOnly("GameMate/Views/NotesView.swift")

        XCTAssertEqual(count("MemoryCenterEntryRow", in: notes), 1)
        XCTAssertFalse(notes.contains("ExperienceShelf"))
        XCTAssertFalse(notes.contains("MemoryView()"))
        XCTAssertFalse(notes.contains("FirstTimesSheet("))
        XCTAssertFalse(notes.contains("OdditiesSheet("))
        XCTAssertFalse(notes.contains("UsSheet("))
    }

    // MARK: - 记忆中心

    func testMemoryCenterRoutesAllFourSections() throws {
        let center = try codeOnly("GameMate/Views/Experience/MemoryCenterView.swift")

        for destination in [
            "UsSheet()",
            "FirstTimesSheet(",
            "OdditiesSheet(",
            "MemoryView()"
        ] {
            XCTAssertTrue(center.contains(destination), "记忆中心缺少 \(destination)")
        }
        XCTAssertTrue(center.contains("case .us:"))
        XCTAssertTrue(center.contains("case .firsts:"))
        XCTAssertTrue(center.contains("case .oddities:"))
        XCTAssertTrue(center.contains("case .memory:"))
    }

    func testMemoryCenterNeverShowsHiddenFacts() throws {
        let center = try codeOnly("GameMate/Views/Experience/MemoryCenterView.swift")
        XCTAssertTrue(center.contains("memoryFacts()"))
        XCTAssertFalse(center.contains("includeHidden: true"))
    }

    // MARK: - 内容页保留

    func testContentPagesAndDataAreStillPresent() {
        let root = repoRoot()
        for path in [
            "GameMate/Views/QuoteLibraryView.swift",
            "GameMate/Views/QuotePassageView.swift",
            "GameMate/Views/MemoryView.swift",
            "GameMate/Core/Experience/DailyPlayEngine.swift",
            "GameMate/Core/Experience/FirstTimesEngine.swift",
            "GameMate/Core/Experience/OddityEngine.swift",
            "GameMate/Core/Brain/MemoryHub.swift"
        ] {
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path),
                "\(path) 是内容页 / 数据层，不该被删"
            )
        }
    }
}