import XCTest
@testable import GameMate

/// DeepTask 的硬护栏：步骤预算、取消、报告上限。
@MainActor
final class DeepTaskGuardrailTests: XCTestCase {

    private func waitUntil(
        timeout: TimeInterval = 6,
        _ condition: () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        return condition()
    }

    // MARK: - 超时

    func testStepDeadlineDropsSlowToolAndNotesGap() async {
        let store = deepTaskTempStore()
        let tools = HangingDeepTaskTools()
        let record = deepTaskRecord(
            steps: [deepTaskStep("s1", title: "慢查询")],
            status: .running,
            budget: DeepTaskBudget(maxRetriesPerStep: 2, stepTimeoutSeconds: 5)
        )
        let engine = deepTaskEngine(record: record, tools: tools, model: FakeDeepTaskModel(), store: store)

        let started = Date()
        let finished = await engine.start()
        let elapsed = Date().timeIntervalSince(started)

        XCTAssertEqual(finished.plan.steps.first?.status, .degraded)
        XCTAssertTrue(
            finished.report?.dataGaps.contains { $0.contains("超过") || $0.contains("预算") || $0.contains("实据") } ?? false,
            "超时必须在 dataGaps 里如实标注：\(finished.report?.dataGaps ?? [])"
        )
        XCTAssertLessThan(
            elapsed,
            9,
            "整个步骤共享一份硬预算，不能拖成 3 次重试 × 25 秒"
        )
    }

    // MARK: - 取消

    func testCancelStopsInFlightStepPromptly() async {
        let store = deepTaskTempStore()
        let tools = FakeDeepTaskTools()
        tools.delayNanoseconds = 5_000_000_000
        let record = deepTaskRecord(steps: [deepTaskStep("s1")], status: .running)
        let engine = deepTaskEngine(record: record, tools: tools, model: FakeDeepTaskModel(), store: store)

        let runTask = Task { await engine.start() }
        let sawRunning = await waitUntil { engine.record.plan.step(id: "s1")?.status == .running }
        XCTAssertTrue(sawRunning, "第一步应该先进入 running")

        let started = Date()
        engine.cancel()
        let finished = await runTask.value

        XCTAssertEqual(finished.status, .canceled)
        XCTAssertLessThan(
            Date().timeIntervalSince(started),
            2.0,
            "取消必须打断在飞步骤，而不是等它自己跑完"
        )
    }

    // MARK: - 报告上限

    func testReportLimitsTrimSectionsBulletsAndSources() {
        let longBullet = String(repeating: "长", count: 260)
        let sections = (0..<40).map { index in
            DeepTaskReportSection(
                heading: "第 \(index) 节",
                bullets: Array(repeating: longBullet, count: 20)
            )
        }
        let sources = (0..<60).map { index in
            ChatSourceLink(title: "来源\(index)", url: "https://example.com/\(index)")
        }
        let payload = deepTaskPayload(sections: sections, sources: sources)

        let limited = DeepTaskReportSanitizer.sanitize(payload)

        XCTAssertLessThanOrEqual(limited.sections.count, DeepTaskReportLimits.maxSections)
        XCTAssertTrue(limited.sections.allSatisfy { $0.bullets.count <= DeepTaskReportLimits.maxBulletsPerSection })
        XCTAssertTrue(limited.sections.allSatisfy { section in
            section.bullets.allSatisfy { $0.count <= DeepTaskReportLimits.maxBulletCharacters }
        })
        XCTAssertLessThanOrEqual(limited.sources.count, DeepTaskReportLimits.maxSources)
        XCTAssertTrue(limited.dataGaps.contains(DeepTaskReportLimits.trimmedGap), "裁剪后必须如实注明")
    }

    func testOversizedHTMLIsCappedAtFourMegabytes() {
        let hugeSnippet = String(repeating: "巨", count: 5_000_000)
        let payload = deepTaskPayload(
            sections: [
                DeepTaskReportSection(heading: "大体量", bullets: ["一条实据"])
            ],
            actions: ["先做一件小事"],
            sources: [
                ChatSourceLink(
                    title: "超大来源",
                    url: "https://example.com/big",
                    snippet: hugeSnippet
                )
            ]
        )

        let fitted = DeepTaskReportLimits.fitted(payload, context: deepTaskContext())

        XCTAssertLessThanOrEqual(
            fitted.html.utf8.count,
            DeepTaskReportLimits.maxHTMLBytes,
            "最终 HTML 必须低于 4 MB"
        )
        XCTAssertTrue(fitted.payload.dataGaps.contains(DeepTaskReportLimits.trimmedGap))
    }
}

/// 一个**不理睬取消**的慢工具：用来验证引擎自己的 deadline 硬预算，
/// 而不是依赖工具配合取消。
@MainActor
private final class HangingDeepTaskTools: DeepTaskToolProviding {
    private(set) var callCount = 0

    func run(tool: DeepTaskToolKind, query: String, timeout: TimeInterval) async -> DeepTaskToolOutcome {
        callCount += 1
        return await withCheckedContinuation { continuation in
            DispatchQueue.global().asyncAfter(deadline: .now() + 12) {
                continuation.resume(returning: .failure("假工具永远很慢"))
            }
        }
    }
}