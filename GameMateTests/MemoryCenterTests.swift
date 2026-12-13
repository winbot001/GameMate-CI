import XCTest
@testable import GameMate

/// 鲸的记忆中心：四个分区、关系摘要、隐藏项不计数。
final class MemoryCenterTests: XCTestCase {
    func testFourSectionsInOrder() {
        XCTAssertEqual(
            MemoryCenterSection.allCases,
            [.us, .firsts, .oddities, .memory]
        )
    }

    func testEverySectionMapsToItsOwnDestination() {
        let destinations = MemoryCenterSection.allCases.map(\.destination)
        XCTAssertEqual(destinations.count, MemoryCenterDestination.allCases.count)
        XCTAssertEqual(Set(destinations), Set(MemoryCenterDestination.allCases))

        for section in MemoryCenterSection.allCases {
            XCTAssertEqual(section.destination.rawValue, section.rawValue)
        }
    }

    func testSectionTitles() {
        XCTAssertEqual(MemoryCenterSection.us.title, "我们")
        XCTAssertEqual(MemoryCenterSection.firsts.title, "第一次收藏册")
        XCTAssertEqual(MemoryCenterSection.oddities.title, "怪事册")
        XCTAssertEqual(MemoryCenterSection.memory.title, "记忆")
    }

    func testSummaryLineStatesDaysAndCount() {
        let summary = MemoryCenterModel.summary(daysKnown: 12, memoryCount: 3)
        XCTAssertEqual(summary.line, "认识第 12 天 · 记住 3 条")
    }

    func testSummaryClampsInvalidNumbers() {
        XCTAssertEqual(
            MemoryCenterModel.summary(daysKnown: 0, memoryCount: -2).line,
            "认识第 1 天 · 记住 0 条"
        )
    }

    func testSectionSubtitles() {
        XCTAssertEqual(
            MemoryCenterSection.us.subtitle(daysKnown: 12, firstCount: 1, oddityCount: 2, memoryCount: 3),
            "认识第 12 天"
        )
        XCTAssertEqual(
            MemoryCenterSection.firsts.subtitle(daysKnown: 12, firstCount: 1, oddityCount: 2, memoryCount: 3),
            "1 条"
        )
        XCTAssertEqual(
            MemoryCenterSection.oddities.subtitle(daysKnown: 12, firstCount: 1, oddityCount: 2, memoryCount: 3),
            "2 条"
        )
        XCTAssertEqual(
            MemoryCenterSection.memory.subtitle(daysKnown: 12, firstCount: 1, oddityCount: 2, memoryCount: 3),
            "3 条"
        )
    }

    @MainActor
    func testMemoryHubHidesHiddenFactsFromTheCenter() {
        AssistantMemory.clear()
        defer { AssistantMemory.clear() }

        let now = Date()
        _ = AssistantMemory.merge([
            AssistantMemoryFact(
                text: "用户常驻上海",
                kind: .preference,
                createdAt: now,
                key: "city",
                updatedAt: now,
                layer: .longTerm
            ),
            AssistantMemoryFact(
                text: "少看 AI 新闻",
                kind: .event,
                createdAt: now,
                key: "dislike:ai-news",
                updatedAt: now,
                layer: .patterns
            )
        ])

        let urls = (0..<3).map { _ in
            FileManager.default.temporaryDirectory
                .appendingPathComponent("memory-center-\(UUID().uuidString).json")
        }
        defer { urls.forEach { try? FileManager.default.removeItem(at: $0) } }

        let hub = MemoryHub(
            fileURL: urls[0],
            rules: UserRuleStore(fileURL: urls[1]),
            openLoops: OpenLoopStore(fileURL: urls[2])
        )
        let facts = hub.memoryFacts(now: now)

        XCTAssertEqual(facts.count, 1)
        XCTAssertEqual(facts.first?.text, "用户常驻上海")
    }
}