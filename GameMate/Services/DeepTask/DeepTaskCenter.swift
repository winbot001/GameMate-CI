import Foundation
import Observation

/// 深度任务的界面门面：把引擎、落盘、历史、保活串起来，视图只跟它打交道。
///
/// 沿用项目里 `KnowledgeLibrary` / `TodoStore` 的模式：`@MainActor @Observable` 单例，
/// 显式的 `startNewTask / approvePlan / resume / pause / cancel / injectGuidance` 六个动作，
/// 没有隐藏的后台线程，也没有隐式状态。
@MainActor
@Observable
final class DeepTaskCenter {
    static let shared = DeepTaskCenter()

    /// 当前正在看 / 正在跑的任务
    private(set) var active: DeepTaskRecord?
    /// 历史列表（新的在前）
    private(set) var history: [DeepTaskIndexEntry] = []
    /// 正在等待模型拆计划
    private(set) var isPlanning = false
    /// 引擎主循环在跑（含断点续跑）
    private(set) var isBusy = false
    /// 最近一次失败的一句人话；成功后被下一次 persist 覆盖清空
    private(set) var lastError: String?

    private let store: DeepTaskStore
    private let tools: DeepTaskToolProviding
    private let model: DeepTaskModelProviding
    private let keepAlive = BackgroundTaskGuard()

    private var engine: DeepTaskEngine?
    private var runTask: Task<Void, Never>?

    /// 单测 / 预览可以注入临时仓库与假工具；生产走默认实现
    init(
        store: DeepTaskStore = .shared,
        tools: DeepTaskToolProviding? = nil,
        model: DeepTaskModelProviding? = nil
    ) {
        self.store = store
        self.tools = tools ?? DeepTaskLiveTools()
        self.model = model ?? DeepTaskAIModel()
        self.history = store.loadIndex()
    }

    // MARK: - 派生状态（界面直接读）

    var hasActiveTask: Bool { active != nil }

    var canResume: Bool { active?.status.canResume ?? false }

    /// 交付卡上的状态行：优先用自验货结果，其次用步骤进度
    var activeStatusLine: String {
        guard let active else { return "" }
        if let verification = active.verification {
            return verification.summaryLine
        }
        return active.progressText
    }

    // MARK: - 阶段 1：新建 + 拆计划

    /// 从输入框「+」面板进入深度任务：先拆计划，停在待确认
    func startNewTask(goal: String) async {
        let trimmed = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            lastError = "先写一句要调研什么"
            return
        }
        guard !isBusy else {
            lastError = "还有一个深度任务在跑，等它跑完或先暂停"
            return
        }

        let record = DeepTaskRecord(goal: trimmed, status: .planning)
        active = record
        lastError = nil
        isPlanning = true
        let engine = makeEngine(record)
        self.engine = engine
        store.save(record)

        let planned = await engine.makePlan()
        active = planned
        isPlanning = false
        if planned.plan.steps.isEmpty {
            lastError = "计划没拆出来，可以手动加一步再跑"
        }
        refreshHistory()
    }

    /// 用户在计划卡上改完点「开始执行」
    func approvePlan(_ plan: DeepTaskPlan) {
        guard let engine else { return }
        engine.replacePlan(plan)
        active = engine.record
        startExecution(engine, resume: false)
    }

    /// 计划卡上删掉一步 / 追加一步 / 改目标
    func removeStep(id: String) {
        guard let engine else { return }
        engine.removeStep(id: id)
        active = engine.record
    }

    func appendStep(
        title: String,
        query: String,
        toolHint: DeepTaskToolKind = .webSearch,
        expectedOutput: String = ""
    ) {
        guard let engine else { return }
        engine.appendStep(
            title: title,
            query: query,
            toolHint: toolHint,
            expectedOutput: expectedOutput
        )
        active = engine.record
    }

    func updateGoal(_ goal: String) {
        guard let engine else { return }
        engine.updateGoal(goal)
        active = engine.record
    }

    // MARK: - 阶段 2：执行 / 暂停 / 取消 / 续跑

    /// 断点续跑：跳过所有 done / degraded / skipped，从剩余步骤接着跑
    func resumeExecution() {
        guard let engine, !isBusy else { return }
        if engine.record.status == .awaitingApproval {
            startExecution(engine, resume: false)
        } else {
            startExecution(engine, resume: true)
        }
    }

    func pause() {
        engine?.pause()
        active = engine?.record ?? active
        refreshHistory()
    }

    func cancel() {
        engine?.cancel()
        active = engine?.record ?? active
        refreshHistory()
    }

    /// 中途插话：执行中会在下一波次前触发一次轻量 Replan
    func injectGuidance(_ text: String) async {
        guard let engine else { return }
        await engine.injectGuidance(text)
        active = engine.record
        refreshHistory()
    }

    // MARK: - 历史

    func refreshHistory() {
        history = store.loadIndex()
    }

    func openRecord(id: String) {
        guard !isBusy else {
            lastError = "还有一个深度任务在跑，等它跑完或先暂停再看别的"
            return
        }
        guard let loaded = store.loadRecord(taskID: id) else {
            lastError = "这条任务已经不在本地了"
            return
        }
        var record = loaded
        // App 重启 / 切后台被杀：半路中断的步骤收回待执行，界面给「继续执行」
        if record.status == .running || record.status == .verifying {
            record.recoverInterruptedSteps()
            record.status = .paused
            record.updatedAt = Date()
            store.save(record)
        }
        active = record
        lastError = nil
        isBusy = false
        engine = makeEngine(record)
    }

    func deleteRecord(id: String) {
        if let active, active.id == id, isBusy {
            lastError = "这个任务还在跑，先取消再删"
            return
        }
        store.delete(taskID: id)
        if active?.id == id {
            active = nil
            engine = nil
        }
        refreshHistory()
    }

    /// 关掉顶部进度板（不影响历史，也不删数据）
    func dismissActive() {
        guard !isBusy else { return }
        active = nil
        engine = nil
    }

    /// 报告 HTML：优先读落盘文件，文件丢了就用同一份载荷现场重拼（内容一致）
    func reportHTML(for record: DeepTaskRecord) -> String? {
        if let html = store.readHTML(taskID: record.id, relativePath: record.htmlRelativePath) {
            return html
        }
        guard record.report != nil else { return nil }
        return DeepTaskHTMLBuilder.build(record: record)
    }

    // MARK: - 内部

    private func startExecution(_ engine: DeepTaskEngine, resume: Bool) {
        guard !isBusy else { return }
        isBusy = true
        lastError = nil
        runTask = Task { @MainActor [weak self] in
            let record: DeepTaskRecord
            if resume {
                record = await engine.resume()
            } else {
                record = await engine.start()
            }
            guard let self else { return }
            self.active = record
            self.isBusy = false
            self.lastError = record.errorNote
            self.refreshHistory()
        }
    }

    private func makeEngine(_ record: DeepTaskRecord) -> DeepTaskEngine {
        let engine = DeepTaskEngine(
            record: record,
            tools: tools,
            model: model,
            store: store,
            beginKeepAlive: { [weak self] in
                self?.keepAlive.begin(name: "DeepTaskRun")
            },
            endKeepAlive: { [weak self] in
                self?.keepAlive.finish()
            }
        )
        engine.onChange = { [weak self] record in
            guard let self else { return }
            self.active = record
            self.lastError = record.errorNote
            self.refreshHistory()
        }
        return engine
    }
}