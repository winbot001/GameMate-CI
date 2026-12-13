import Foundation
import XCTest
@testable import GameMate

// MARK: - Phase 3.5 深度任务测试替身
//
// 引擎只依赖 `DeepTaskToolProviding` / `DeepTaskModelProviding` 两个协议，
// 单测在这里注入可编程假实现：不联网、不读 Keychain，结果完全可复现。

@MainActor
final class FakeDeepTaskTools: DeepTaskToolProviding {
    /// 没有更精确命中时返回的默认结果
    var defaultOutcome = DeepTaskToolOutcome(
        facts: ["实据一：官方文档给出的数据是 12.5 万", "实据二：社区评测提到 8.2k 活跃度"],
        metrics: ["星数": "8200"],
        sources: [ChatSourceLink(title: "示例来源", url: "https://example.com/a", snippet: "摘要")]
    )
    /// 按检索词精确命中（用来模拟「改词后才查到」）
    var outcomeByQuery: [String: DeepTaskToolOutcome] = [:]
    /// 按工具命中
    var outcomeByTool: [DeepTaskToolKind: DeepTaskToolOutcome] = [:]
    /// 每次调用先睡一会儿，用来观察并发与暂停
    var delayNanoseconds: UInt64 = 0

    private(set) var calls: [(tool: DeepTaskToolKind, query: String)] = []
    private(set) var peakConcurrency = 0
    private(set) var activeCount = 0

    var callCount: Int { calls.count }

    func run(tool: DeepTaskToolKind, query: String, timeout: TimeInterval) async -> DeepTaskToolOutcome {
        calls.append((tool: tool, query: query))
        activeCount += 1
        peakConcurrency = max(peakConcurrency, activeCount)
        defer { activeCount -= 1 }

        if delayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: delayNanoseconds)
        }
        if let exact = outcomeByQuery[query] { return exact }
        if let byTool = outcomeByTool[tool] { return byTool }
        return defaultOutcome
    }

    func queries(for tool: DeepTaskToolKind) -> [String] {
        calls.filter { $0.tool == tool }.map { $0.query }
    }
}

@MainActor
final class FakeDeepTaskModel: DeepTaskModelProviding {
    var planJSON: String?
    var replanJSON: String?
    var reportJSON: String?

    private(set) var planCallCount = 0
    private(set) var replanCallCount = 0
    private(set) var reportCallCount = 0
    private(set) var lastReportNotes: [DeepTaskStepNote] = []

    func planDraft(goal: String, guidance: [String], budget: DeepTaskBudget) async -> String? {
        planCallCount += 1
        return planJSON
    }

    func replanDraft(
        goal: String,
        guidance: [String],
        remaining: [DeepTaskStep],
        budget: DeepTaskBudget
    ) async -> String? {
        replanCallCount += 1
        return replanJSON
    }

    func reportDraft(
        goal: String,
        notes: [DeepTaskStepNote],
        guidance: [String],
        budget: DeepTaskBudget
    ) async -> String? {
        reportCallCount += 1
        lastReportNotes = notes
        return reportJSON
    }
}

// MARK: - 造数据

@MainActor
func deepTaskTempStore(_ label: String = UUID().uuidString) -> DeepTaskStore {
    let base = FileManager.default.temporaryDirectory
        .appendingPathComponent("deep-task-tests-\(label)", isDirectory: true)
    try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    return DeepTaskStore(baseDirectory: base)
}

func deepTaskStep(
    _ id: String,
    title: String? = nil,
    query: String? = nil,
    tool: DeepTaskToolKind = .webSearch,
    dependsOn: [String] = [],
    status: DeepTaskStepStatus = .pending,
    retryCount: Int = 0,
    expectedOutput: String = ""
) -> DeepTaskStep {
    DeepTaskStep(
        id: id,
        title: title ?? "步骤 \(id)",
        query: query ?? "查询 \(id)",
        toolHint: tool,
        expectedOutput: expectedOutput,
        dependsOn: dependsOn,
        status: status,
        retryCount: retryCount
    )
}

func deepTaskNote(
    stepID: String,
    title: String = "步骤",
    facts: [String] = ["实据一", "实据二"],
    metrics: [String: String] = ["指标": "12"],
    sources: [ChatSourceLink] = [ChatSourceLink(title: "来源", url: "https://example.com/s")],
    degraded: Bool = false,
    errorNote: String? = nil
) -> DeepTaskStepNote {
    DeepTaskStepNote(
        stepId: stepID,
        title: title,
        keyFacts: facts,
        metrics: metrics,
        sources: sources,
        isDegraded: degraded,
        completedAt: Date(timeIntervalSince1970: 1_800_000_000),
        durationMs: 1200,
        errorNote: errorNote
    )
}

@MainActor
func deepTaskRecord(
    goal: String = "对比三款开源 RAG 框架的检索效果",
    steps: [DeepTaskStep] = [],
    status: DeepTaskStatus = .running,
    budget: DeepTaskBudget = .standard,
    notes: [String: DeepTaskStepNote] = [:],
    guidance: [String] = []
) -> DeepTaskRecord {
    let plan = DeepTaskPlan(summary: "先查官方资料，再看开源实现，最后汇总", steps: steps)
    return DeepTaskRecord(
        goal: goal,
        status: status,
        plan: plan,
        stepResults: notes,
        userGuidance: guidance,
        createdAt: Date(timeIntervalSince1970: 1_700_000_000),
        updatedAt: Date(timeIntervalSince1970: 1_700_000_100),
        budget: budget
    )
}

@MainActor
func deepTaskEngine(
    record: DeepTaskRecord,
    tools: DeepTaskToolProviding,
    model: FakeDeepTaskModel,
    store: DeepTaskStore,
    onKeepAlive: (() -> Void)? = nil,
    onReleaseKeepAlive: (() -> Void)? = nil
) -> DeepTaskEngine {
    DeepTaskEngine(
        record: record,
        tools: tools,
        model: model,
        store: store,
        now: { Date() },
        beginKeepAlive: { onKeepAlive?() },
        endKeepAlive: { onReleaseKeepAlive?() }
    )
}

@MainActor
func deepTaskPayload(
    title: String = "三款开源 RAG 框架对比",
    summary: String = "结论：A 部署最省心，C 的检索质量最高。",
    headers: [String] = ["对象", "星数"],
    rows: [[String]] = [["框架 A", "8200"], ["框架 C", "12000"]],
    charts: [DeepTaskChartSeries] = [
        DeepTaskChartSeries(
            title: "星数对比",
            unit: "星",
            bars: [
                DeepTaskChartBar(label: "框架 A", value: 8200),
                DeepTaskChartBar(label: "框架 C", value: 12000)
            ]
        )
    ],
    sections: [DeepTaskReportSection] = [
        DeepTaskReportSection(heading: "官方与权威资料核实", bullets: ["官方文档给出的数据是 12.5 万"])
    ],
    actions: [String] = ["先跑一轮官方样例，再决定选型"],
    gaps: [String] = [],
    sources: [ChatSourceLink] = [ChatSourceLink(title: "示例来源", url: "https://example.com/a")]
) -> DeepTaskReportPayload {
    DeepTaskReportPayload(
        title: title,
        executiveSummary: summary,
        comparisonHeaders: headers,
        comparisonRows: rows,
        chartSeries: charts,
        sections: sections,
        actionItems: actions,
        dataGaps: gaps,
        sources: sources,
        generatedAt: Date(timeIntervalSince1970: 1_700_000_200)
    )
}

@MainActor
func deepTaskContext(goal: String = "对比三款开源 RAG 框架", steps: Int = 3, done: Int = 3, degraded: Int = 0) -> DeepTaskHTMLContext {
    DeepTaskHTMLContext(
        goal: goal,
        stepCount: steps,
        doneCount: done,
        degradedCount: degraded,
        sourceCount: 1,
        userGuidance: [],
        generatedAt: Date(timeIntervalSince1970: 1_700_000_200)
    )
}

/// 一个「能通过自检」的完整任务：两步调研 + 一步汇总
@MainActor
func deepTaskHealthyRecord() -> DeepTaskRecord {
    let steps = [
        deepTaskStep("s1", title: "官方与权威资料核实", query: "RAG 官方 文档", tool: .webSearch, status: .done),
        deepTaskStep("s2", title: "开源与代码侧实据", query: "RAG 开源 仓库", tool: .githubRepo, status: .done),
        deepTaskStep("s3", title: "汇总结论与数据缺口", query: "汇总", tool: .synthesis, dependsOn: ["s1", "s2"], status: .done)
    ]
    let notes: [String: DeepTaskStepNote] = [
        "s1": deepTaskNote(stepID: "s1", title: "官方与权威资料核实", facts: ["官方文档给出的数据是 12.5 万", "官方定价每月 20 美元"]),
        "s2": deepTaskNote(stepID: "s2", title: "开源与代码侧实据", facts: ["仓库每周合并 12 个 PR", "最近一次发布在 12月10日"]),
        "s3": deepTaskNote(stepID: "s3", title: "汇总结论与数据缺口", facts: ["官方与开源两路数据一致", "部署成本以官方定价为准"])
    ]
    return deepTaskRecord(steps: steps, status: .completed, notes: notes)
}

/// 冒烟用的任务计划 JSON（带 Markdown 围栏，贴近模型真实输出）
let deepTaskPlanJSONWithFence = """
```json
{
  "summary": "先核实官方资料，再对比开源实现",
  "steps": [
    {"id": "s1", "title": "官方资料核实", "query": "RAG 官方 文档", "toolHint": "webSearch", "expectedOutput": "拿到官方数据", "dependsOn": []},
    {"id": "s2", "title": "开源实现对比", "query": "RAG 开源 仓库", "toolHint": "githubRepo", "expectedOutput": "拿到仓库星数", "dependsOn": ["s1"]},
    {"id": "s3", "title": "汇总结论", "query": "汇总", "toolHint": "synthesis", "expectedOutput": "给出选型建议", "dependsOn": ["s1", "s2"]}
  ]
}
```
"""