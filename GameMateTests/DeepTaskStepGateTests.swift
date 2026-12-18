import XCTest
@testable import GameMate

/// Phase 3.5 · 阶段 3 的确定性质检（Step Gate）与改词策略
@MainActor
final class DeepTaskStepGateTests: XCTestCase {

    func testPassesWithTwoMeaningfulFacts() {
        let outcome = DeepTaskToolOutcome(facts: ["官方价格是 20 美元", "社区有 8200 颗星"])
        XCTAssertTrue(DeepTaskStepGate.inspect(outcome).passed)
    }

    func testFailsOnToolError() {
        let verdict = DeepTaskStepGate.inspect(.failure("没有配置 Tavily Key"))
        XCTAssertFalse(verdict.passed)
        XCTAssertTrue(verdict.reason.contains("Tavily"))
    }

    func testFailsWhenNoFacts() {
        let verdict = DeepTaskStepGate.inspect(DeepTaskToolOutcome(sources: [ChatSourceLink(title: "a", url: "https://a.com")]))
        XCTAssertFalse(verdict.passed)
        XCTAssertTrue(verdict.reason.contains("没有查到"))
    }

    func testFailsWhenAllFactsAreFailureNoise() {
        let outcome = DeepTaskToolOutcome(facts: ["查询失败，请稍后再试", "error: timeout", "未找到相关内容"])
        let verdict = DeepTaskStepGate.inspect(outcome)
        XCTAssertFalse(verdict.passed)
        XCTAssertTrue(verdict.reason.contains("错误") || verdict.reason.contains("空摘要"))
    }

    func testFailsWhenBelowMinimum() {
        let outcome = DeepTaskToolOutcome(facts: ["只有一条实据"])
        let verdict = DeepTaskStepGate.inspect(outcome)
        XCTAssertFalse(verdict.passed)
        XCTAssertTrue(verdict.reason.contains("低于下限"))
    }

    func testFailureFactMarkers() {
        XCTAssertTrue(DeepTaskStepGate.isFailureFact("请求超时"))
        XCTAssertTrue(DeepTaskStepGate.isFailureFact("not found"))
        XCTAssertTrue(DeepTaskStepGate.isFailureFact("   "))
        XCTAssertFalse(DeepTaskStepGate.isFailureFact("官方文档给出的数据是 12.5 万"))
    }

    func testRewriteAttemptsAreDeterministic() {
        let step = deepTaskStep("s1", query: "RAG 框架 对比", tool: .webSearch)
        XCTAssertEqual(DeepTaskStepGate.rewrittenQuery(step: step, attempt: 0), "RAG 框架 对比")
        let first = DeepTaskStepGate.rewrittenQuery(step: step, attempt: 1)
        let second = DeepTaskStepGate.rewrittenQuery(step: step, attempt: 2)
        XCTAssertTrue(first.contains("review benchmark"))
        XCTAssertTrue(second.contains("github"))
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(first.hasPrefix("RAG 框架 对比"), "原关键词必须保留")
    }

    func testRewriteForGitHubUsesAlternatives() {
        let step = deepTaskStep("s1", query: "rag implementation", tool: .githubRepo)
        let rewritten = DeepTaskStepGate.rewrittenQuery(step: step, attempt: 2)
        XCTAssertTrue(rewritten.contains("alternatives"))
    }

    func testRewriteDoesNothingForSynthesis() {
        let step = deepTaskStep("s1", query: "汇总结论", tool: .synthesis)
        XCTAssertEqual(DeepTaskStepGate.rewrittenQuery(step: step, attempt: 1), "汇总结论")
    }

    func testRewriteFallsBackToTitleWhenQueryEmpty() {
        let step = deepTaskStep("s1", title: "只有标题", query: "", tool: .webSearch)
        XCTAssertEqual(DeepTaskStepGate.rewrittenQuery(step: step, attempt: 0), "只有标题")
        XCTAssertTrue(DeepTaskStepGate.rewrittenQuery(step: step, attempt: 1).hasPrefix("只有标题"))
    }

    // MARK: - StepNote 提炼

    func testNoteBuilderDegradesHonestly() {
        let step = deepTaskStep("s1", title: "查官方定价")
        let outcome = DeepTaskToolOutcome(
            facts: ["查询失败"],
            metrics: ["价格": "20"],
            sources: [ChatSourceLink(title: "来源", url: "https://example.com/a")],
            error: "接口 500"
        )
        let note = DeepTaskStepNoteBuilder.note(
            step: step,
            outcome: outcome,
            durationMs: 800,
            fallbackErrorNote: "接口 500"
        )
        XCTAssertTrue(note.isDegraded)
        XCTAssertTrue(note.keyFacts.isEmpty, "降级时绝不能把失败文本当事实")
        XCTAssertTrue(note.metrics.isEmpty, "降级时绝不能编造指标")
        XCTAssertTrue(note.sources.isEmpty)
        XCTAssertEqual(note.errorNote, "接口 500")
        XCTAssertEqual(note.durationMs, 800)
    }

    func testNoteBuilderKeepsEvidenceOnSuccess() {
        let step = deepTaskStep("s1", title: "查官方定价")
        let outcome = DeepTaskToolOutcome(
            facts: ["官方定价 20 美元", "企业版按席位计费"],
            metrics: ["价格": "20"],
            sources: [ChatSourceLink(title: "官方", url: "https://example.com/pricing")]
        )
        let note = DeepTaskStepNoteBuilder.note(step: step, outcome: outcome, durationMs: 1500)
        XCTAssertFalse(note.isDegraded)
        XCTAssertEqual(note.keyFacts.count, 2)
        XCTAssertEqual(note.metrics["价格"], "20")
        XCTAssertEqual(note.sources.count, 1)
        XCTAssertNil(note.errorNote)
        XCTAssertTrue(note.metaLine.contains("2 条事实"))
    }

    func testOutcomeCleansAndCapsFacts() {
        let facts = (1...20).map { "事实 \($0)" } + ["事实 1", "   "]
        let outcome = DeepTaskToolOutcome(facts: facts)
        XCTAssertLessThanOrEqual(outcome.facts.count, 12)
        XCTAssertEqual(outcome.facts.first, "事实 1")
        XCTAssertEqual(Set(outcome.facts).count, outcome.facts.count)
    }

    func testOutcomeDropsInvalidSources() {
        let outcome = DeepTaskToolOutcome(sources: [
            ChatSourceLink(title: "好", url: "https://example.com/a"),
            ChatSourceLink(title: "坏", url: "file:///tmp/x"),
            ChatSourceLink(title: "重复", url: "https://example.com/a")
        ])
        XCTAssertEqual(outcome.sources.count, 1)
    }
}