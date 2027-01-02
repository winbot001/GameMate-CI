import XCTest
@testable import GameMate

/// Phase 3.5 · 四阶段状态机（计划 / 并发 / 质检重试 / 断点续跑 / 插话重规划 / 自验货）
@MainActor
final class DeepTaskEngineTests: XCTestCase {

    // MARK: - 脚手架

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

    private func makeRunningRecord(
        steps: [DeepTaskStep],
        budget: DeepTaskBudget = .standard
    ) -> DeepTaskRecord {
        deepTaskRecord(steps: steps, status: .running, budget: budget)
    }

    // MARK: - 阶段 1：Plan

    func testMakePlanUsesModelJSONAndWaitsForApproval() async {
        let store = deepTaskTempStore()
        let model = FakeDeepTaskModel()
        model.planJSON = deepTaskPlanJSONWithFence
        let tools = FakeDeepTaskTools()
        let record = deepTaskRecord(steps: [], status: .planning)
        let engine = deepTaskEngine(record: record, tools: tools, model: model, store: store)

        let planned = await engine.makePlan()

        XCTAssertEqual(planned.status, .awaitingApproval)
        XCTAssertEqual(planned.plan.steps.count, 3)
        XCTAssertEqual(model.planCallCount, 1)
        XCTAssertEqual(store.loadRecord(taskID: record.id)?.status, .awaitingApproval)
    }

    func testMakePlanFallsBackWhenModelUnavailable() async {
        let store = deepTaskTempStore()
        let model = FakeDeepTaskModel()
        model.planJSON = nil
        let engine = deepTaskEngine(
            record: deepTaskRecord(steps: [], status: .planning),
            tools: FakeDeepTaskTools(),
            model: model,
            store: store
        )

        let planned = await engine.makePlan()
        XCTAssertEqual(planned.plan.steps.count, 5)
        XCTAssertEqual(planned.plan.steps.first?.toolHint, .synthesis)
        XCTAssertEqual(planned.status, .awaitingApproval)
    }

    func testMakePlanCapsStepsToBudget() async {
        let store = deepTaskTempStore()
        let model = FakeDeepTaskModel()
        let stepsJSON = (1...8)
            .map { #"{"id": "s\#($0)", "title": "第 \#($0) 步", "query": "q\#($0)", "toolHint": "webSearch"}"# }
            .joined(separator: ",")
        model.planJSON = #"{"summary": "很多步", "steps": [\#(stepsJSON)]}"#
        let engine = deepTaskEngine(
            record: deepTaskRecord(steps: [], status: .planning, budget: DeepTaskBudget(maxSteps: 3)),
            tools: FakeDeepTaskTools(),
            model: model,
            store: store
        )

        let planned = await engine.makePlan()
        XCTAssertEqual(planned.plan.steps.count, 3)
    }

    func testReplacePlanRemovesNotesOfDeletedSteps() async {
        let store = deepTaskTempStore()
        let engine = deepTaskEngine(
            record: deepTaskRecord(
                steps: [deepTaskStep("a", status: .done), deepTaskStep("b")],
                notes: ["a": deepTaskNote(stepID: "a")]
            ),
            tools: FakeDeepTaskTools(),
            model: FakeDeepTaskModel(),
            store: store
        )
        engine.replacePlan(DeepTaskPlan(summary: "只留 b", steps: [deepTaskStep("b")]))
        XCTAssertNil(engine.record.stepResults["a"])
        XCTAssertEqual(engine.record.plan.steps.map(\.id), ["b"])
    }

    func testAppendAndRemoveStep() async {
        let store = deepTaskTempStore()
        let engine = deepTaskEngine(
            record: deepTaskRecord(steps: [deepTaskStep("a")], status: .awaitingApproval),
            tools: FakeDeepTaskTools(),
            model: FakeDeepTaskModel(),
            store: store
        )
        engine.appendStep(title: "补一步", query: "补充查询")
        XCTAssertEqual(engine.record.plan.steps.count, 2)

        let addedID = engine.record.plan.steps.last?.id ?? ""
        engine.removeStep(id: addedID)
        XCTAssertEqual(engine.record.plan.steps.count, 1)
    }

    // MARK: - 阶段 2：并发 / 依赖 / 落盘

    func testStartRunsAllStepsAndPersistsResults() async {
        let store = deepTaskTempStore()
        let record = makeRunningRecord(steps: [
            deepTaskStep("s1", title: "官方资料核实"),
            deepTaskStep("s2", title: "开源实现对比", tool: .githubRepo),
            deepTaskStep("s3", title: "汇总结论", tool: .synthesis, dependsOn: ["s1", "s2"])
        ])
        let engine = deepTaskEngine(record: record, tools: FakeDeepTaskTools(), model: FakeDeepTaskModel(), store: store)

        let finished = await engine.start()

        XCTAssertEqual(finished.status, .completed)
        XCTAssertEqual(finished.doneCount, 3)
        XCTAssertEqual(finished.stepResults.count, 3)
        XCTAssertNotNil(finished.report)
        XCTAssertNotNil(finished.verification)
        XCTAssertNotNil(finished.htmlRelativePath)

        let stored = store.loadRecord(taskID: record.id)
        XCTAssertEqual(stored?.status, .completed)
        XCTAssertEqual(stored?.stepResults.count, 3)
        XCTAssertNotNil(store.readHTML(taskID: record.id))
    }

    func testDependentStepsRunAfterUpstream() async {
        let store = deepTaskTempStore()
        let tools = FakeDeepTaskTools()
        let record = makeRunningRecord(steps: [
            deepTaskStep("s1", title: "一", query: "第一波"),
            deepTaskStep("s2", title: "二", query: "第二波", dependsOn: ["s1"]),
            deepTaskStep("s3", title: "三", query: "第三波", dependsOn: ["s2"])
        ])
        let engine = deepTaskEngine(record: record, tools: tools, model: FakeDeepTaskModel(), store: store)

        _ = await engine.start()
        XCTAssertEqual(tools.calls.map { $0.query }, ["第一波", "第二波", "第三波"])
    }

    func testIndependentStepsRunConcurrently() async {
        let store = deepTaskTempStore()
        let tools = FakeDeepTaskTools()
        tools.delayNanoseconds = 40_000_000
        let record = makeRunningRecord(steps: [
            deepTaskStep("s1", query: "并行一"),
            deepTaskStep("s2", query: "并行二"),
            deepTaskStep("s3", query: "并行三")
        ])
        let engine = deepTaskEngine(
            record: record,
            tools: tools,
            model: FakeDeepTaskModel(),
            store: store
        )

        let finished = await engine.start()

        XCTAssertEqual(finished.doneCount, 3)
        XCTAssertGreaterThanOrEqual(tools.peakConcurrency, 2, "无关步骤必须并发执行")
        XCTAssertLessThanOrEqual(tools.peakConcurrency, record.budget.maxConcurrency)
    }

    func testResumeSkipsAlreadyFinishedSteps() async {
        let store = deepTaskTempStore()
        let tools = FakeDeepTaskTools()
        let record = deepTaskRecord(
            steps: [
                deepTaskStep("s1", status: .done),
                deepTaskStep("s2", query: "只剩这一步", status: .pending)
            ],
            notes: ["s1": deepTaskNote(stepID: "s1", facts: ["已完成的实据一", "已完成的实据二"])]
        )
        let engine = deepTaskEngine(record: record, tools: tools, model: FakeDeepTaskModel(), store: store)

        let finished = await engine.start()

        XCTAssertEqual(tools.callCount, 1, "done 的步骤必须跳过")
        XCTAssertEqual(tools.calls.first?.query, "只剩这一步")
        XCTAssertEqual(finished.stepResults["s1"]?.keyFacts.count, 2, "已完成步骤的成果必须保留")
        XCTAssertEqual(finished.status, .completed)
    }

    func testStartRecoversInterruptedRunningStep() async {
        let store = deepTaskTempStore()
        let record = deepTaskRecord(steps: [deepTaskStep("s1", status: .running)])
        let engine = deepTaskEngine(record: record, tools: FakeDeepTaskTools(), model: FakeDeepTaskModel(), store: store)

        let finished = await engine.start()
        XCTAssertEqual(finished.status, .completed)
        XCTAssertEqual(finished.plan.steps.first?.status, .done)
    }

    func testEmptyPlanFailsHonestly() async {
        let store = deepTaskTempStore()
        let engine = deepTaskEngine(
            record: deepTaskRecord(steps: []),
            tools: FakeDeepTaskTools(),
            model: FakeDeepTaskModel(),
            store: store
        )
        let finished = await engine.start()
        XCTAssertEqual(finished.status, .failed)
        XCTAssertFalse(finished.errorNote?.isEmpty ?? true)
    }

    func testNextWaveRespectsDependencies() async {
        let store = deepTaskTempStore()
        let record = makeRunningRecord(steps: [
            deepTaskStep("a"),
            deepTaskStep("b", dependsOn: ["a"]),
            deepTaskStep("c", dependsOn: ["a"])
        ])
        let engine = deepTaskEngine(record: record, tools: FakeDeepTaskTools(), model: FakeDeepTaskModel(), store: store)
        XCTAssertEqual(engine.nextWave().map(\.id), ["a"])

        let blockedEngine = deepTaskEngine(
            record: deepTaskRecord(steps: [
                deepTaskStep("a", status: .done),
                deepTaskStep("b", dependsOn: ["a"]),
                deepTaskStep("c", dependsOn: ["a"])
            ]),
            tools: FakeDeepTaskTools(),
            model: FakeDeepTaskModel(),
            store: store
        )
        XCTAssertEqual(blockedEngine.nextWave().map(\.id), ["b", "c"])
    }

    // MARK: - 阶段 3：质检 / 改词重试 / 降级

    func testGateFailureRewritesQueryAndSucceedsOnRetry() async {
        let store = deepTaskTempStore()
        let tools = FakeDeepTaskTools()
        let step = deepTaskStep("s1", query: "原始查询")
        let rewritten = DeepTaskStepGate.rewrittenQuery(step: step, attempt: 1)
        tools.outcomeByQuery["原始查询"] = .failure("第一次没查到")
        tools.outcomeByQuery[rewritten] = DeepTaskToolOutcome(
            facts: ["改词后查到的实据一", "改词后查到的实据二"]
        )
        let engine = deepTaskEngine(
            record: makeRunningRecord(steps: [step]),
            tools: tools,
            model: FakeDeepTaskModel(),
            store: store
        )

        let finished = await engine.start()

        XCTAssertEqual(finished.plan.steps.first?.status, .done)
        XCTAssertEqual(finished.plan.steps.first?.retryCount, 1)
        XCTAssertEqual(tools.calls.count, 2)
        XCTAssertEqual(tools.calls.last?.query, rewritten)
        XCTAssertEqual(finished.stepResults["s1"]?.keyFacts.count, 2)
    }

    func testRetriesExhaustedMarkDegradedWithoutInventingData() async {
        let store = deepTaskTempStore()
        let tools = FakeDeepTaskTools()
        tools.outcomeByTool[.webSearch] = .failure("接口一直返回 500")
        let record = makeRunningRecord(steps: [deepTaskStep("s1", title: "查官方定价")])
        let engine = deepTaskEngine(record: record, tools: tools, model: FakeDeepTaskModel(), store: store)

        let finished = await engine.start()

        XCTAssertEqual(finished.plan.steps.first?.status, .degraded)
        XCTAssertEqual(tools.callCount, 3, "首查 + 2 次改词重试")
        let note = finished.stepResults["s1"]
        XCTAssertNotNil(note)
        XCTAssertTrue(note?.isDegraded ?? false)
        XCTAssertTrue(note?.keyFacts.isEmpty ?? false)
        XCTAssertTrue(note?.metrics.isEmpty ?? false)
        XCTAssertTrue(note?.sources.isEmpty ?? false)
        XCTAssertFalse(note?.errorNote?.isEmpty ?? true)
        XCTAssertEqual(finished.status, .completed, "一步降级不能拖垮整个任务")
        XCTAssertTrue(finished.report?.dataGaps.contains { $0.contains("没拿到可用实据") } ?? false)
    }

    func testMaxRetriesZeroDegradesImmediately() async {
        let store = deepTaskTempStore()
        let tools = FakeDeepTaskTools()
        tools.outcomeByTool[.webSearch] = .failure("直接失败")
        let engine = deepTaskEngine(
            record: makeRunningRecord(steps: [deepTaskStep("s1")], budget: DeepTaskBudget(maxRetriesPerStep: 0)),
            tools: tools,
            model: FakeDeepTaskModel(),
            store: store
        )

        let finished = await engine.start()
        XCTAssertEqual(tools.callCount, 1)
        XCTAssertEqual(finished.plan.steps.first?.status, .degraded)
    }

    func testSynthesisStepAggregatesUpstreamWithoutCallingTool() async {
        let store = deepTaskTempStore()
        let tools = FakeDeepTaskTools()
        let record = makeRunningRecord(steps: [
            deepTaskStep("s1", title: "官方资料", query: "官方"),
            deepTaskStep("s2", title: "汇总", query: "汇总", tool: .synthesis, dependsOn: ["s1"])
        ])
        let engine = deepTaskEngine(record: record, tools: tools, model: FakeDeepTaskModel(), store: store)

        let finished = await engine.start()

        XCTAssertEqual(tools.callCount, 1, "汇总步骤不查外部工具")
        XCTAssertEqual(finished.plan.step(id: "s2")?.status, .done)
        XCTAssertFalse(finished.stepResults["s2"]?.keyFacts.isEmpty ?? true)
        XCTAssertTrue(finished.stepResults["s2"]?.isDegraded == false)
    }

    func testSynthesisWithoutUpstreamDegrades() async {
        let store = deepTaskTempStore()
        let engine = deepTaskEngine(
            record: makeRunningRecord(steps: [deepTaskStep("s1", tool: .synthesis)]),
            tools: FakeDeepTaskTools(),
            model: FakeDeepTaskModel(),
            store: store
        )

        let finished = await engine.start()
        XCTAssertEqual(finished.plan.steps.first?.status, .degraded)
        XCTAssertTrue(finished.stepResults["s1"]?.isDegraded ?? false)
    }

    // MARK: - 中途插话

    func testInjectGuidanceWhileNotRunningReplansPendingOnly() async {
        let store = deepTaskTempStore()
        let record = deepTaskRecord(
            steps: [
                deepTaskStep("s1", title: "已完成调研", status: .done),
                deepTaskStep("s2", title: "待做调研", status: .pending)
            ],
            status: .paused,
            notes: ["s1": deepTaskNote(stepID: "s1", facts: ["已完成的实据一", "已完成的实据二"])]
        )
        let engine = deepTaskEngine(record: record, tools: FakeDeepTaskTools(), model: FakeDeepTaskModel(), store: store)

        await engine.injectGuidance("把竞品 C 换成 D")

        XCTAssertTrue(engine.record.userGuidance.contains("把竞品 C 换成 D"))
        XCTAssertEqual(engine.record.plan.step(id: "s1")?.status, .done)
        XCTAssertNotNil(engine.record.stepResults["s1"])
        XCTAssertFalse(engine.record.plan.steps.contains { $0.id == "s2" })
        XCTAssertTrue(engine.record.plan.steps.contains { $0.title == "按新指令补充调研" })
        XCTAssertEqual(engine.record.status, .paused, "插话后等用户点继续，不擅自开跑")
    }

    func testInjectGuidanceMidRunTriggersReplanAndKeepsFinishedSteps() async {
        let store = deepTaskTempStore()
        let tools = FakeDeepTaskTools()
        tools.delayNanoseconds = 80_000_000
        let record = makeRunningRecord(steps: [
            deepTaskStep("s1", title: "第一步"),
            deepTaskStep("s2", title: "第二步", dependsOn: ["s1"])
        ])
        let engine = deepTaskEngine(record: record, tools: tools, model: FakeDeepTaskModel(), store: store)

        let runTask = Task { await engine.start() }
        let sawFirst = await waitUntil { engine.record.plan.step(id: "s1")?.status == .done }
        XCTAssertTrue(sawFirst, "第一步应该先跑完")

        await engine.injectGuidance("把竞品 C 换成 D")
        var finished = await runTask.value
        if finished.status == .paused {
            finished = await engine.start()
        } else if finished.status == .awaitingApproval {
            finished = await engine.start()
        }

        XCTAssertTrue(finished.userGuidance.contains("把竞品 C 换成 D"))
        XCTAssertTrue(finished.plan.steps.contains { $0.title == "按新指令补充调研" })
        XCTAssertEqual(finished.plan.step(id: "s1")?.status, .done)
        XCTAssertNotNil(finished.stepResults["s1"], "已完成步骤的成果必须保留")
        XCTAssertEqual(finished.status, .completed)
    }

    func testDuplicateGuidanceIsNotRecordedTwice() async {
        let store = deepTaskTempStore()
        let record = deepTaskRecord(
            steps: [deepTaskStep("s1")],
            status: .paused,
            guidance: ["换成 D"]
        )
        let engine = deepTaskEngine(record: record, tools: FakeDeepTaskTools(), model: FakeDeepTaskModel(), store: store)

        await engine.injectGuidance("换成 D")
        XCTAssertEqual(engine.record.userGuidance.filter { $0 == "换成 D" }.count, 1)
    }

    // MARK: - 暂停 / 取消 / 落盘

    func testPauseStopsSchedulingAndResumeCompletes() async {
        let store = deepTaskTempStore()
        let tools = FakeDeepTaskTools()
        tools.delayNanoseconds = 40_000_000
        let record = makeRunningRecord(steps: [
            deepTaskStep("s1"),
            deepTaskStep("s2", dependsOn: ["s1"]),
            deepTaskStep("s3", dependsOn: ["s2"])
        ])
        let engine = deepTaskEngine(record: record, tools: tools, model: FakeDeepTaskModel(), store: store)

        let runTask = Task { await engine.start() }
        _ = await waitUntil { engine.record.plan.step(id: "s1")?.status == .done }
        engine.pause()

        let paused = await runTask.value
        if paused.status == .paused {
            XCTAssertGreaterThan(paused.pendingCount, 0, "暂停后应该还有没跑的步骤")

            let stored = store.loadRecord(taskID: record.id)
            XCTAssertEqual(stored?.plan.steps.first?.status, .done)
            XCTAssertNotNil(stored?.stepResults["s1"], "每一步都必须立刻落盘")
        } else {
            XCTAssertEqual(paused.status, .completed)
        }

        let resumed = await engine.start()
        XCTAssertEqual(resumed.status, .completed)
        XCTAssertEqual(resumed.doneCount, 3)
    }

    func testCancelWhileIdleMarksCanceledAndPersists() async {
        let store = deepTaskTempStore()
        let record = deepTaskRecord(steps: [deepTaskStep("s1")], status: .paused)
        let engine = deepTaskEngine(record: record, tools: FakeDeepTaskTools(), model: FakeDeepTaskModel(), store: store)

        engine.cancel()

        XCTAssertEqual(engine.record.status, .canceled)
        XCTAssertEqual(store.loadRecord(taskID: record.id)?.status, .canceled)
    }

    func testPauseWhileIdleMarksPaused() async {
        let store = deepTaskTempStore()
        let record = deepTaskRecord(steps: [deepTaskStep("s1")], status: .running)
        let engine = deepTaskEngine(record: record, tools: FakeDeepTaskTools(), model: FakeDeepTaskModel(), store: store)

        engine.pause()
        XCTAssertEqual(engine.record.status, .paused)
    }

    func testKeepAliveBeginsAndEndsExactlyOnce() async {
        let store = deepTaskTempStore()
        var begins = 0
        var ends = 0
        let engine = deepTaskEngine(
            record: makeRunningRecord(steps: [deepTaskStep("s1")]),
            tools: FakeDeepTaskTools(),
            model: FakeDeepTaskModel(),
            store: store,
            onKeepAlive: { begins += 1 },
            onReleaseKeepAlive: { ends += 1 }
        )

        _ = await engine.start()
        XCTAssertEqual(begins, 1)
        XCTAssertEqual(ends, 1)
    }

    // MARK: - 阶段 4：报告 / 自验货

    func testModelReportDraftIsMergedIntoDelivery() async {
        let store = deepTaskTempStore()
        let model = FakeDeepTaskModel()
        model.reportJSON = #"""
        {"title": "模型报告", "executiveSummary": "模型摘要",
         "actionItems": ["模型给的行动项"]}
        """#
        let engine = deepTaskEngine(
            record: makeRunningRecord(steps: [
                deepTaskStep("s1", title: "官方资料"),
                deepTaskStep("s2", title: "开源对比", tool: .githubRepo)
            ]),
            tools: FakeDeepTaskTools(),
            model: model,
            store: store
        )

        let finished = await engine.start()

        XCTAssertEqual(model.reportCallCount, 1)
        XCTAssertEqual(finished.report?.title, "模型报告")
        XCTAssertTrue(finished.report?.actionItems.contains("模型给的行动项") ?? false)
        XCTAssertTrue(finished.report?.sections.isEmpty == false, "模型漏掉的板块要由基线补齐")
        XCTAssertTrue(finished.verification?.passed ?? false)
    }

    func testReportHTMLIsWrittenToDisk() async {
        let store = deepTaskTempStore()
        let record = makeRunningRecord(steps: [deepTaskStep("s1", title: "官方资料")])
        let engine = deepTaskEngine(record: record, tools: FakeDeepTaskTools(), model: FakeDeepTaskModel(), store: store)

        let finished = await engine.start()

        let relative = finished.htmlRelativePath ?? ""
        XCTAssertEqual(relative, "agent_tasks/\(record.id).html")
        let html = store.readHTML(taskID: record.id, relativePath: relative) ?? ""
        XCTAssertTrue(html.contains("<!DOCTYPE html>"))
        XCTAssertFalse(html.contains("NaN"))
        XCTAssertGreaterThan(finished.verification?.htmlByteCount ?? 0, 0)
    }

    func testDegradedStepIsReportedInDataGaps() async {
        let store = deepTaskTempStore()
        let tools = FakeDeepTaskTools()
        tools.outcomeByTool[.webSearch] = .failure("没查到")
        let engine = deepTaskEngine(
            record: makeRunningRecord(steps: [deepTaskStep("s1", title: "官方定价查询")]),
            tools: tools,
            model: FakeDeepTaskModel(),
            store: store
        )

        let finished = await engine.start()
        let gaps = finished.report?.dataGaps ?? []
        XCTAssertTrue(gaps.contains { $0.contains("官方定价查询") })
    }

    // MARK: - 上下文隔离（每个子步骤只拿目标 + 插话 + 直接依赖的精简笔记）

    func testIsolatedBriefOnlyIncludesDeclaredDependencies() async {
        let store = deepTaskTempStore()
        let steps = [
            deepTaskStep("a", title: "有用上游", status: .done),
            deepTaskStep("b", title: "无关步骤", status: .done),
            deepTaskStep("c", title: "当前步骤", dependsOn: ["a"], status: .pending)
        ]
        let notes: [String: DeepTaskStepNote] = [
            "a": deepTaskNote(stepID: "a", title: "有用上游", facts: ["上游事实一", "上游事实二"]),
            "b": deepTaskNote(stepID: "b", title: "无关步骤", facts: ["不该出现的事实"])
        ]
        let record = deepTaskRecord(
            goal: "对比三款 RAG 框架",
            steps: steps,
            notes: notes,
            guidance: ["把竞品 C 换成 D"]
        )
        let engine = deepTaskEngine(
            record: record,
            tools: FakeDeepTaskTools(),
            model: FakeDeepTaskModel(),
            store: store
        )

        let brief = engine.isolatedBrief(for: steps[2])

        XCTAssertTrue(brief.contains("对比三款 RAG 框架"))
        XCTAssertTrue(brief.contains("把竞品 C 换成 D"))
        XCTAssertTrue(brief.contains("上游事实一"))
        XCTAssertFalse(brief.contains("不该出现的事实"), "没在 dependsOn 里的步骤绝不能进子上下文")
    }

    func testNoToolReceivesAnyHistoryOrOtherStepFacts() async {
        let store = deepTaskTempStore()
        let tools = FakeDeepTaskTools()
        let record = makeRunningRecord(steps: [
            deepTaskStep("s1", query: "第一波"),
            deepTaskStep("s2", query: "第二波", dependsOn: ["s1"])
        ])
        let engine = deepTaskEngine(record: record, tools: tools, model: FakeDeepTaskModel(), store: store)

        _ = await engine.start()
        // 工具只拿得到这一步自己的检索词，拿不到历史、目标或别步的实据
        XCTAssertEqual(tools.calls.map { $0.query }, ["第一波", "第二波"])
    }
}