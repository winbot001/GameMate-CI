import XCTest
@testable import GameMate

/// 三层记忆：旧版扁平 JSON 迁移、7 天过期、置顶与分层默认值。
@MainActor
final class AssistantMemoryTests: XCTestCase {
    private let decoder = JSONDecoder()

    /// 旧版 v2 记忆没有 layer / expiresAt / pinned，必须无损读入并迁移为 longTerm
    func testLegacyFlatMemoryMigratesToLongTerm() throws {
        let json = """
        [{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","text":"用户常驻上海","kind":"preference","createdAt":760000000}]
        """
        let facts = try decoder.decode([AssistantMemoryFact].self, from: Data(json.utf8))

        XCTAssertEqual(facts.count, 1)
        XCTAssertEqual(facts[0].text, "用户常驻上海")
        XCTAssertEqual(facts[0].layer, .longTerm)
        XCTAssertNil(facts[0].expiresAt)
        XCTAssertFalse(facts[0].pinned)
    }

    /// 近期惦记缺 expiresAt 时按创建时间 + 7 天补齐
    func testRecentFocusGetsSevenDayExpiry() throws {
        let createdAt: Double = 760000000
        let json = """
        [{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","text":"最近在准备面试","kind":"event","createdAt":\(createdAt),"layer":"recentFocus"}]
        """
        let facts = try decoder.decode([AssistantMemoryFact].self, from: Data(json.utf8))
        let fact = try XCTUnwrap(facts.first)

        XCTAssertEqual(fact.layer, .recentFocus)
        // JSONDecoder 默认 .deferredToDate：JSON 里的日期是「距 2001 参考日期」的秒数
        let createdDate = Date(timeIntervalSinceReferenceDate: createdAt)
        let expected = createdDate.addingTimeInterval(7 * 24 * 3600)
        XCTAssertEqual(
            try XCTUnwrap(fact.expiresAt).timeIntervalSinceReferenceDate,
            expected.timeIntervalSinceReferenceDate,
            accuracy: 1
        )
    }

    /// 置顶的「近期惦记」不过期
    func testPinnedFactNeverExpires() {
        let fact = AssistantMemoryFact(
            text: "最近在做鲸重构",
            layer: .recentFocus,
            expiresAt: Date().addingTimeInterval(-3600),
            pinned: true
        )
        XCTAssertFalse(fact.isExpired)
    }

    /// 未置顶且已过期 → 淡出
    func testExpiredRecentFocusIsExpired() {
        let fact = AssistantMemoryFact(
            text: "过期的惦记",
            layer: .recentFocus,
            expiresAt: Date().addingTimeInterval(-60)
        )
        XCTAssertTrue(fact.isExpired)
    }

    /// 默认分层：偏好/人物 → 长期，事件 → 近期
    func testDefaultLayerMapping() {
        XCTAssertEqual(AssistantMemory.defaultLayer(for: .preference), .longTerm)
        XCTAssertEqual(AssistantMemory.defaultLayer(for: .person), .longTerm)
        XCTAssertEqual(AssistantMemory.defaultLayer(for: .event), .recentFocus)
    }

    /// 三层按顺序注入提示词，且带上层标题
    func testLayerTitlesAreStable() {
        XCTAssertEqual(AssistantMemoryFact.Layer.longTerm.title, "长期偏好")
        XCTAssertEqual(AssistantMemoryFact.Layer.recentFocus.title, "近期惦记")
        XCTAssertEqual(AssistantMemoryFact.Layer.patterns.title, "行为规律")
    }
}