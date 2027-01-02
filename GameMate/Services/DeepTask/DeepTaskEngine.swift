import Foundation

// MARK: - 引擎依赖（可注入，单测不需要网络与真实模型）

/// 真实工具的执行口。生产实现复用 web_search / GitHub / 资料库 / 行情；
/// 单测注入假实现，直接给定结果或错误。
/// 标注 `@MainActor`：工具内部会读 `AssistantViewModel` 的 Key、登记本地状态，
/// 网络等待期间仍然让出主线程，并发靠 `withTaskGroup` 保持。
@MainActor
protocol DeepTaskToolProviding: AnyObject {
    func run(tool: DeepTaskToolKind, query: String, timeout: TimeInterval) async -> DeepTaskToolOutcome
}

/// 模型只负责「拆计划 / 重规划 / 起草报告」三件事，全部返回原始文本，
/// 由确定性解析器兜底；模型没配 Key 或报错时返回 nil，引擎照常跑完。
@MainActor
protocol DeepTaskModelProviding: AnyObject {
    func planDraft(goal: String, guidance: [String], budget: DeepTaskBudget) async -> String?
    func replanDraft(goal: String, guidance: [String], remaining: [DeepTaskStep], budget: DeepTaskBudget) async -> String?
    func reportDraft(goal: String, notes: [DeepTaskStepNote], guidance: [String], budget: DeepTaskBudget) async -> String?
}

// MARK: - 单步执行结果

private struct DeepTaskStepReport {
    let stepID: String
    let status: DeepTaskStepStatus
    let note: DeepTaskStepNote?
    let attempts: Int
}

// MARK: - 四阶段状态机

/// 阶段 1 Plan → 阶段 2 Execute（DAG 波次 + TaskGroup 并发）→
/// 阶段 3 Self-Correction（确定性 Gate + 改词重试 + 诚实降级）→
/// 阶段 4 Verify & Synthesize（结构化报告 + 双重自验货 + 离线 HTML）。
///
/// 全部状态变更都在 `@MainActor` 上串行发生：并发只发生在「等真实工具返回」的那一段，
/// 结果回来后立即落盘，App 被切后台或重启都能从断点继续。
@MainActor
final class DeepTaskEngine {
    private(set) var record: DeepTaskRecord
    private(set) var isRunning = false

    private let tools: DeepTaskToolProviding
    private let model: DeepTaskModelProviding
    private let store: DeepTaskStore
    private let now: () -> Date
    private let beginKeepAlive: () -> Void
    private let endKeepAlive: () -> Void

    /// 每次状态变化 / 每步落盘后回调，界面据此刷新
    var onChange: ((DeepTaskRecord) -> Void)?

    private var pauseRequested = false
    private var cancelRequested = false
    private var needsReplan = false
    private var runStartedAt: Date?

    init(
        record: DeepTaskRecord,
        tools: DeepTaskToolProviding,
        model: DeepTaskModelProviding,
        store: DeepTaskStore,
        now: @escaping () -> Date = { Date() },
        beginKeepAlive: @escaping () -> Void = {},
        endKeepAlive: @escaping () -> Void = {}
    ) {
        self.record = record
        self.tools = tools
        self.model = model
        self.store = store
        self.now = now
        self.beginKeepAlive = beginKeepAlive
        self.endKeepAlive = endKeepAlive
    }

    // MARK: - 阶段 1：Plan

    /// 显式拆解：先让模型给 JSON 计划，解析失败退确定性兜底；随后停在 `awaitingApproval`。
    @discardableResult
    func makePlan() async -> DeepTaskRecord {
        record.status = .planning
        record.errorNote = nil
        persist()

        let draft = await model.planDraft(
            goal: record.goal,
            guidance: record.userGuidance,
            budget: record.budget
        )
        var plan = DeepTaskPlanParser.parse(draft, goal: record.goal, budget: record.budget)
        plan.normalize(goal: record.goal, maxSteps: record.budget.maxSteps)

        record.plan = plan
        record.status = .awaitingApproval
        record.updatedAt = now()
        persist()
        return record
    }

    /// 用户在计划卡上改完：删步骤 / 追加一步 / 改目标都从这里进
    func replacePlan(_ plan: DeepTaskPlan) {
        var next = plan
        next.normalize(goal: record.goal, maxSteps: record.budget.maxSteps)
        record.plan = next
        // 被删掉的步骤，笔记也一起清掉，避免报告里出现幽灵引用
        let validIDs = Set(next.steps.map(\.id))
        record.stepResults = record.stepResults.filter { validIDs.contains($0.key) }
        record.updatedAt = now()
        persist()
    }

    func updateGoal(_ goal: String) {
        let trimmed = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        record.goal = trimmed
        record.updatedAt = now()
        persist()
    }

    func removeStep(id: String) {
        var plan = record.plan
        plan.steps.removeAll { $0.id == id }
        for index in plan.steps.indices {
            plan.steps[index].dependsOn.removeAll { $0 == id }
        }
        record.stepResults.removeValue(forKey: id)
        replacePlan(plan)
    }

    @discardableResult
    func appendStep(
        title: String,
        query: String,
        toolHint: DeepTaskToolKind = .webSearch,
        expectedOutput: String = ""
    ) -> DeepTaskStep {
        var plan = record.plan
        let step = DeepTaskStep(
            id: "custom-" + String(UUID().uuidString.prefix(8)),
            title: title,
            query: query,
            toolHint: toolHint,
            expectedOutput: expectedOutput,
            status: .pending
        )
        plan.steps.append(step)
        replacePlan(plan)
        return step
    }

    // MARK: - 阶段 2：Execute

    /// 开跑（或断点续跑）：跳过所有 done / degraded / skipped，只在剩余 pending 上继续。
    @discardableResult
    func start() async -> DeepTaskRecord {
        guard !isRunning else { return record }

        isRunning = true
        pauseRequested = false
        cancelRequested = false
        runStartedAt = now()

        record.recoverInterruptedSteps()
        record.status = .running
        record.errorNote = nil
        record.updatedAt = now()
        beginKeepAlive()
        persist()

        defer {
            isRunning = false
            runStartedAt = nil
            endKeepAlive()
        }

        if record.plan.steps.isEmpty {
            record.status = .failed
            record.errorNote = "计划是空的，先回上一步补一个要调研的步骤。"
            persist()
            return record
        }

        while true {
            if cancelRequested {
                record.status = .canceled
                record.updatedAt = now()
                persist()
                return record
            }
            if pauseRequested {
                record.status = .paused
                record.updatedAt = now()
                persist()
                return record
            }

            if needsReplan {
                needsReplan = false
                await performReplan()
                if cancelRequested || pauseRequested { continue }
            }

            if await finalizeIfFinished() { return record }

            if let startedAt = runStartedAt,
               now().timeIntervalSince(startedAt) >= record.budget.maxTotalDurationSeconds {
                skipRemaining(reason: "整轮超过 \(Int(record.budget.maxTotalDurationSeconds)) 秒预算，剩下的步骤如实跳过")
                _ = await finalizeIfFinished()
                return record
            }

            let wave = nextWave()
            if wave.isEmpty {
                if record.plan.steps.contains(where: { $0.status == .pending }) {
                    // 理论上 normalize 已经保证不会出现；真出现了就如实收口，绝不空转
                    skipRemaining(reason: "依赖关系没满足，剩下的步骤无法继续")
                }
                _ = await finalizeIfFinished()
                return record
            }

            await runWave(wave)
            persist()
        }
    }

    /// 断点续跑：先把半路中断的步骤收回 pending，再从剩余步骤继续
    @discardableResult
    func resume() async -> DeepTaskRecord {
        record.recoverInterruptedSteps()
        return await start()
    }

    /// 暂停：当前这一波的步骤跑完就停，结果全部保留
    func pause() {
        pauseRequested = true
        if !isRunning {
            pauseRequested = false
            record.status = .paused
            record.updatedAt = now()
            persist()
        }
    }

    /// 取消：不在执行中就立刻落状态，执行中由主循环收尾
    func cancel() {
        cancelRequested = true
        if !isRunning {
            cancelRequested = false
            record.status = .canceled
            record.updatedAt = now()
            persist()
        }
    }

    /// 中途插话：写入 userGuidance；执行中会在下一波次前触发一次轻量 Replan，
    /// 已完成步骤的成果一个字都不动。
    func injectGuidance(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if !record.userGuidance.contains(where: {
            DeepTaskReplanMerger.normalizedTitle($0) == DeepTaskReplanMerger.normalizedTitle(trimmed)
        }) {
            record.userGuidance.append(trimmed)
        }
        record.updatedAt = now()

        if isRunning {
            needsReplan = true
            persist()
        } else {
            let previous = record.status
            record = DeepTaskReplanMerger.merge(
                draft: nil,
                record: record,
                guidance: trimmed,
                budget: record.budget
            )
            record.status = previous == .awaitingApproval ? .awaitingApproval : .paused
            record.updatedAt = now()
            persist()
        }
    }

    /// 子步骤的上下文隔离：只给「总目标 + 用户中途插话 + 仅 dependsOn 前序步骤的精简笔记」。
    /// 完整对话历史、其它步骤的原始网页都不会进入这一步。
    func isolatedBrief(for step: DeepTaskStep) -> String {
        var lines: [String] = ["目标：\(record.goal)"]
        if !record.userGuidance.isEmpty {
            lines.append("用户补充：" + record.userGuidance.joined(separator: "；"))
        }
        for note in record.upstreamNotes(for: step) {
            let facts = note.keyFacts.prefix(3).joined(separator: "；")
            lines.append("上游「\(note.title)」：" + (facts.isEmpty ? (note.errorNote ?? "无实据") : facts))
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - 波次调度

    /// 当前波次：所有依赖都已落定的 pending 步骤。依赖永远指向更早的步骤，
    /// 所以每一波至少推进一步，绝不会互相等待。
    func nextWave() -> [DeepTaskStep] {
        let pending = record.plan.steps.filter { $0.status == .pending }
        return pending.filter { step in
            step.dependsOn.allSatisfy { dependency in
                guard let upstream = record.plan.step(id: dependency) else { return true }
                return upstream.status.isTerminal
            }
        }
    }

    private func runWave(_ steps: [DeepTaskStep]) async {
        guard !steps.isEmpty else { return }
        let concurrency = max(1, record.budget.maxConcurrency)

        await withTaskGroup(of: DeepTaskStepReport.self) { group in
            var iterator = steps.makeIterator()
            var active = 0

            while active < concurrency, let step = iterator.next() {
                group.addTask { await self.perform(step: step) }
                active += 1
            }

            while let report = await group.next() {
                active -= 1
                apply(report)
                persist()

                // 取消：把这一波里还在飞的步骤一起取消。工具侧的硬 deadline
                // 保证最坏等待不超过一个步骤预算，不会拖成「重试次数 × 超时」。
                if cancelRequested {
                    group.cancelAll()
                }

                if !pauseRequested && !cancelRequested, active < concurrency, let next = iterator.next() {
                    group.addTask { await self.perform(step: next) }
                    active += 1
                }
            }
        }
    }

    // MARK: - 阶段 3：单步执行 + 质检 + 改词重试

    private func perform(step: DeepTaskStep) async -> DeepTaskStepReport {
        markRunning(stepID: step.id)

        if step.toolHint == .synthesis {
            return performSynthesis(step: step)
        }

        // 上下文隔离：这里只把「这一步自己的检索词」交给真实工具。
        // 目标、插话与上游精简笔记只用于隔离说明（isolatedBrief）与汇报合成，
        // 完整对话历史 / 别的步骤的原始网页永远不会进入这一步。
        let startedAt = now()
        // 硬预算：整个步骤（含所有重试）共享一份 deadline，而不是每次重试重新计时。
        let stepBudget = min(max(record.budget.stepTimeoutSeconds, 1), 120)
        let deadline = startedAt.addingTimeInterval(stepBudget)
        let maxRetries = record.budget.maxRetriesPerStep
        var attempt = 0
        var lastReason = ""

        while true {
            if Task.isCancelled || cancelRequested {
                return cancelledReport(step: step, startedAt: startedAt)
            }

            let remaining = deadline.timeIntervalSince(now())
            if remaining <= 0.05 {
                lastReason = "这一步超过 \(Int(stepBudget)) 秒预算，先记为缺口"
                break
            }

            let query = attempt == 0
                ? step.query
                : DeepTaskStepGate.rewrittenQuery(step: step, attempt: attempt)

            let outcome = await runTool(step: step, query: query, timeout: remaining)
            if Task.isCancelled || cancelRequested {
                return cancelledReport(step: step, startedAt: startedAt)
            }
            let verdict = DeepTaskStepGate.inspect(outcome)
            let durationMs = max(0, Int(now().timeIntervalSince(startedAt) * 1000))

            if verdict.passed {
                let note = DeepTaskStepNoteBuilder.note(
                    step: step,
                    outcome: outcome,
                    durationMs: durationMs,
                    completedAt: now()
                )
                return DeepTaskStepReport(stepID: step.id, status: .done, note: note, attempts: attempt)
            }

            lastReason = verdict.reason
            if attempt < maxRetries {
                attempt += 1
                markRetrying(stepID: step.id, attempt: attempt, reason: lastReason)
                continue
            }
            break
        }

        // 重试耗尽 / 预算到点：标记 degraded 并如实记录缺口，绝不编造参数
        let durationMs = max(0, Int(now().timeIntervalSince(startedAt) * 1000))
        let degraded = DeepTaskToolOutcome(error: lastReason)
        let note = DeepTaskStepNoteBuilder.note(
            step: step,
            outcome: degraded,
            durationMs: durationMs,
            completedAt: now(),
            fallbackErrorNote: lastReason
        )
        return DeepTaskStepReport(stepID: step.id, status: .degraded, note: note, attempts: attempt)
    }

    /// 取消时不做任何重试：如实写一条降级笔记，马上把这一步交还给波次调度。
    private func cancelledReport(step: DeepTaskStep, startedAt: Date) -> DeepTaskStepReport {
        let reason = "任务已取消，这一步没跑完"
        let durationMs = max(0, Int(now().timeIntervalSince(startedAt) * 1000))
        let note = DeepTaskStepNoteBuilder.note(
            step: step,
            outcome: DeepTaskToolOutcome(error: reason),
            durationMs: durationMs,
            completedAt: now(),
            fallbackErrorNote: reason
        )
        return DeepTaskStepReport(stepID: step.id, status: .degraded, note: note, attempts: 0)
    }

    /// 汇总步骤不查外部数据：把上游 `dependsOn` 的精简笔记合并成一条笔记
    private func performSynthesis(step: DeepTaskStep) -> DeepTaskStepReport {
        let upstream = record.upstreamNotes(for: step).filter { !$0.isDegraded }

        var facts: [String] = []
        var seenFacts = Set<String>()
        var metrics: [String: String] = [:]
        var sources: [ChatSourceLink] = []
        var seenSources = Set<String>()

        for note in upstream {
            for fact in note.keyFacts {
                guard seenFacts.insert(fact).inserted else { continue }
                facts.append(fact)
                if facts.count >= 12 { break }
            }
            for (key, value) in note.metrics where metrics[key] == nil {
                metrics[key] = value
            }
            for source in note.sources {
                guard let link = source.link else { continue }
                let key = link.absoluteString
                guard seenSources.insert(key).inserted else { continue }
                sources.append(source)
            }
        }

        if facts.isEmpty {
            let note = DeepTaskStepNote(
                stepId: step.id,
                title: step.displayTitle,
                isDegraded: true,
                completedAt: now(),
                durationMs: 0,
                errorNote: "上游步骤没有可用实据，这一步只能如实标注缺口"
            )
            return DeepTaskStepReport(stepID: step.id, status: .degraded, note: note, attempts: 0)
        }

        let note = DeepTaskStepNote(
            stepId: step.id,
            title: step.displayTitle,
            keyFacts: facts,
            metrics: metrics,
            sources: sources,
            isDegraded: false,
            completedAt: now(),
            durationMs: 0,
            errorNote: nil
        )
        return DeepTaskStepReport(stepID: step.id, status: .done, note: note, attempts: 0)
    }

    /// 单步超时：工具、deadline、取消三者赛跑，谁先到谁算数，超时按「没查到」处理。
    ///
    /// 这里刻意**不用**结构化 `TaskGroup`：`withTaskGroup` 在作用域结束时会等待所有子任务，
    /// 一个不理睬取消的 HTTP 请求会把「到点即放弃」拖成「等到请求自己超时」。
    /// 用不受结构约束的 `Task` + 一次性 gate，deadline 一到就能立刻返回，
    /// 再把工作任务的取消信号发出去，最坏等待被压在一个步骤预算内。
    private func runTool(
        step: DeepTaskStep,
        query: String,
        timeout: TimeInterval
    ) async -> DeepTaskToolOutcome {
        let seconds = min(max(timeout, 0.2), 120)
        let tool = tools
        let kind = step.toolHint
        let gate = DeepTaskToolRace()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<DeepTaskToolOutcome, Never>) in
                gate.attach(continuation)

                let work = Task { @MainActor in
                    let outcome = await tool.run(tool: kind, query: query, timeout: seconds)
                    gate.finish(outcome)
                }
                gate.setWork(work)

                let deadline = Task {
                    try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                    guard !Task.isCancelled else { return }
                    gate.finish(.failure("这一步超过 \(Int(seconds.rounded(.up))) 秒还没查完，先记为缺口"))
                }
                gate.setDeadline(deadline)

                // 取消信号：不打断正在跑的工具本身，但让引擎立刻放手，不再等它。
                let cancelWatch = Task { @MainActor [weak self] in
                    while !Task.isCancelled {
                        if self?.cancelRequested == true {
                            gate.finish(.failure("任务已取消，这一步没跑完"))
                            return
                        }
                        try? await Task.sleep(nanoseconds: 20_000_000)
                    }
                }
                gate.setCancelWatch(cancelWatch)

                if Task.isCancelled {
                    gate.finish(.failure("任务已取消，这一步没跑完"))
                }
            }
        } onCancel: {
            gate.finish(.failure("任务已取消，这一步没跑完"))
        }
    }

    // MARK: - 中途插话重规划

    private func performReplan() async {
        let pending = record.plan.steps.filter { $0.status == .pending }
        let guidance = record.userGuidance.last ?? ""
        // 最后一步执行期间收到的插话也要重规划：此时 pending 恰好为空，
        // 但这是 mid-run 指令，必须补成新步骤，不能静默丢掉。
        guard !guidance.isEmpty else { return }

        let draft = await model.replanDraft(
            goal: record.goal,
            guidance: record.userGuidance,
            remaining: pending,
            budget: record.budget
        )
        record = DeepTaskReplanMerger.merge(
            draft: draft,
            record: record,
            guidance: guidance,
            budget: record.budget
        )
        record.updatedAt = now()
        persist()
    }

    // MARK: - 阶段 4：Verify & Synthesize

    /// 全部步骤收口后做一次：生成报告 → 拼 HTML → 双重自验货 → 最多一次定向修补 → 落盘
    private func finalizeIfFinished() async -> Bool {
        guard !record.plan.steps.isEmpty,
              record.plan.steps.allSatisfy({ $0.status.isTerminal }) else {
            return false
        }

        record.status = .verifying
        record.updatedAt = now()
        persist()

        let notes = record.plan.steps.compactMap { record.stepResults[$0.id] }
        let draftRaw = await model.reportDraft(
            goal: record.goal,
            notes: notes,
            guidance: record.userGuidance,
            budget: record.budget
        )
        let draft = DeepTaskReportParser.parse(draftRaw)

        var payload = DeepTaskReportComposer.merge(draft: draft, record: record, now: now())
        let context = htmlContext(payload: payload)
        let limited = DeepTaskReportLimits.fitted(payload, context: context)
        payload = limited.payload
        var html = limited.html
        var verification = DeepTaskVerifier.verify(
            record: record,
            payload: payload,
            html: html,
            now: now()
        )

        // 定向修补：只跑一轮，确定性补齐缺口，不额外烧模型调用
        if !verification.passed {
            let repairedPayload = DeepTaskReportComposer.repair(payload: payload, record: record, now: now())
            let repairedContext = htmlContext(payload: repairedPayload)
            let repaired = DeepTaskReportLimits.fitted(repairedPayload, context: repairedContext)
            let second = DeepTaskVerifier.verify(
                record: record,
                payload: repaired.payload,
                html: repaired.html,
                now: now()
            )
            if second.issues.count <= verification.issues.count {
                payload = repaired.payload
                html = repaired.html
                verification = DeepTaskVerifier.mergeRepair(first: verification, second: second)
            }
        }

        record.report = payload
        record.htmlRelativePath = store.writeHTML(html, taskID: record.id)
        record.verification = verification
        record.status = .completed
        if record.htmlRelativePath == nil {
            record.errorNote = "报告已经生成，但 HTML 没写进本地（磁盘可能满了），可以再导出一次。"
        }
        record.updatedAt = now()
        persist()
        return true
    }

    private func htmlContext(payload: DeepTaskReportPayload) -> DeepTaskHTMLContext {
        DeepTaskHTMLContext(
            goal: record.goal,
            stepCount: record.totalSteps,
            doneCount: record.doneCount,
            degradedCount: record.degradedCount,
            sourceCount: payload.validSources.count,
            userGuidance: record.userGuidance,
            generatedAt: record.updatedAt
        )
    }

    // MARK: - 状态落盘

    private func markRunning(stepID: String) {
        guard let index = record.plan.steps.firstIndex(where: { $0.id == stepID }) else { return }
        record.plan.steps[index].status = .running
        record.updatedAt = now()
        persist()
    }

    private func markRetrying(stepID: String, attempt: Int, reason: String) {
        guard let index = record.plan.steps.firstIndex(where: { $0.id == stepID }) else { return }
        record.plan.steps[index].status = .retrying
        record.plan.steps[index].retryCount = attempt
        record.plan.steps[index].errorNote = reason
        record.updatedAt = now()
        persist()
    }

    private func apply(_ report: DeepTaskStepReport) {
        if let index = record.plan.steps.firstIndex(where: { $0.id == report.stepID }) {
            record.plan.steps[index].status = report.status
            record.plan.steps[index].retryCount = report.attempts
            record.plan.steps[index].errorNote = report.note?.errorNote
        }
        if let note = report.note {
            record.stepResults[report.stepID] = note
        }
        record.updatedAt = now()
    }

    private func skipRemaining(reason: String) {
        var changed = false
        for index in record.plan.steps.indices where record.plan.steps[index].status == .pending {
            record.plan.steps[index].status = .skipped
            record.plan.steps[index].errorNote = reason
            let note = DeepTaskStepNote(
                stepId: record.plan.steps[index].id,
                title: record.plan.steps[index].displayTitle,
                isDegraded: true,
                completedAt: now(),
                durationMs: 0,
                errorNote: reason
            )
            record.stepResults[record.plan.steps[index].id] = note
            changed = true
        }
        if changed {
            record.updatedAt = now()
            persist()
        }
    }

    private func persist() {
        record.updatedAt = now()
        store.save(record)
        onChange?(record)
    }
}

/// 一次性「谁先到算谁」的闸门：保证工具结果 / deadline / 取消只有一个能恢复 continuation，
/// 同时把另外两个任务取消掉。`@unchecked Sendable` 由内部 NSLock 保护。
private final class DeepTaskToolRace: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<DeepTaskToolOutcome, Never>?
    private var work: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var cancelWatch: Task<Void, Never>?
    private var finished = false
    private var finishedOutcome: DeepTaskToolOutcome?

    func attach(_ continuation: CheckedContinuation<DeepTaskToolOutcome, Never>) {
        lock.lock()
        if finished {
            let outcome = finishedOutcome ?? .failure("任务已取消，这一步没跑完")
            lock.unlock()
            continuation.resume(returning: outcome)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    func setWork(_ task: Task<Void, Never>) {
        lock.lock()
        if finished {
            lock.unlock()
            task.cancel()
            return
        }
        work = task
        lock.unlock()
    }

    func setDeadline(_ task: Task<Void, Never>) {
        lock.lock()
        if finished {
            lock.unlock()
            task.cancel()
            return
        }
        deadline = task
        lock.unlock()
    }

    func setCancelWatch(_ task: Task<Void, Never>) {
        lock.lock()
        if finished {
            lock.unlock()
            task.cancel()
            return
        }
        cancelWatch = task
        lock.unlock()
    }

    func finish(_ outcome: DeepTaskToolOutcome) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        finishedOutcome = outcome
        let continuation = self.continuation
        self.continuation = nil
        let work = self.work
        let deadline = self.deadline
        let cancelWatch = self.cancelWatch
        lock.unlock()

        continuation?.resume(returning: outcome)
        work?.cancel()
        deadline?.cancel()
        cancelWatch?.cancel()
    }
}