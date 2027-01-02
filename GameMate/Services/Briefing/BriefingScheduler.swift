import Foundation
import BackgroundTasks

/// 后台排程接口：抽出来只为一件事——单测可以注入假实现，
/// 验证「全部主题关闭时取消排程，而不是 4 小时后再来」。
@MainActor
protocol BriefingBackgroundScheduling {
    func submit(earliestBeginDate: Date) throws
    func cancel()
}

/// 真实实现：`BGTaskScheduler` 只认本进程注册过的 identifier。
@MainActor
struct BGTaskSchedulerAdapter: BriefingBackgroundScheduling {
    func submit(earliestBeginDate: Date) throws {
        let request = BGAppRefreshTaskRequest(identifier: BriefingScheduler.taskIdentifier)
        request.earliestBeginDate = earliestBeginDate
        try BGTaskScheduler.shared.submit(request)
    }

    func cancel() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: BriefingScheduler.taskIdentifier)
    }
}

/// 简报的后台定时调度。
///
/// iOS 的 `BGAppRefreshTask` **不保证准点**：系统会根据电量、使用习惯、网络自己决定。
/// 所以这里只把它当「有机会就跑一次」的补充通道，真正的主力是
/// `BriefingRunner.runCatchUp`（App 回到前台时的静默补跑）。
///
/// 注册必须发生在 App 启动早期，且 identifier 必须与
/// `Support/Info.plist` 的 `BGTaskSchedulerPermittedIdentifiers` 完全一致——
/// 不一致时系统会直接抛异常（不是 Swift 能 catch 的），
/// 所以这里在调用 `register` 之前先自己核对一遍，宁可安静地不启用也不崩。
@MainActor
enum BriefingScheduler {
    /// 后台刷新的任务标识符（Info.plist 里必须有一条一模一样的）
    static let taskIdentifier = "com.gamemate.app.briefing.refresh"

    /// Info.plist 里登记的那个键
    static let permittedIdentifiersKey = "BGTaskSchedulerPermittedIdentifiers"

    /// 注册只做一次
    private(set) static var isRegistered = false

    /// 没启用时给一句实话（诊断用，不上界面）
    private(set) static var lastRegistrationNote: String?

    /// 最近一次排程的最早时间
    private(set) static var lastScheduledDate: Date?

    /// App 启动时调用：安全注册（identifier 不在 plist 里就跳过，不崩）
    static func registerIfNeeded() {
        guard !isRegistered else { return }

        let permitted = permittedIdentifiers()
        guard permitted.contains(taskIdentifier) else {
            lastRegistrationNote = "Info.plist 没有登记 \(taskIdentifier)，后台刷新暂不启用"
            AppLog.error("简报后台刷新未注册：\(lastRegistrationNote ?? "")")
            return
        }

        isRegistered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: taskIdentifier,
            using: nil
        ) { task in
            // 系统在后台队列回调：切回主线程再碰 `BriefingRunner`（@MainActor）
            Task { @MainActor in
                guard let refresh = task as? BGAppRefreshTask else {
                    task.setTaskCompleted(success: false)
                    return
                }
                handle(refresh)
            }
        }

        if !isRegistered {
            lastRegistrationNote = "系统没有接受后台刷新注册（模拟器上通常退回前台补跑）"
            AppLog.error("简报后台刷新注册失败：\(lastRegistrationNote ?? "")")
        } else {
            lastRegistrationNote = nil
        }
    }

    /// 读 Info.plist 里登记的标识符列表
    static func permittedIdentifiers() -> [String] {
        Bundle.main.object(forInfoDictionaryKey: permittedIdentifiersKey) as? [String] ?? []
    }

    /// 排下一次后台刷新：取「今天还没跑的主题里最近的那个时间点」。
    /// 全部主题都关掉时直接取消排程并返回——不再用 `now + 4h` 假装还有事要做。
    static func scheduleNext(
        now: Date = Date(),
        inbox: BriefingInboxStore? = nil,
        scheduler: BriefingBackgroundScheduling? = nil,
        registered: Bool? = nil
    ) {
        guard registered ?? isRegistered else { return }
        let inbox = inbox ?? BriefingInboxStore.shared
        let scheduler = scheduler ?? BGTaskSchedulerAdapter()

        let generatedToday = inbox.generatedTopicIDs(dayKey: BriefingRules.dayKey(now))
        guard let next = BriefingRules.nextRunDate(
            topics: inbox.topics,
            now: now,
            generatedToday: generatedToday
        ) else {
            // 没有启用的主题：系统里挂着的旧请求也一起撤掉
            scheduler.cancel()
            lastScheduledDate = nil
            return
        }

        // 系统要求 earliestBeginDate 至少在将来；这里再留 5 分钟余量
        let earliest = max(next, now.addingTimeInterval(5 * 60))
        do {
            try scheduler.submit(earliestBeginDate: earliest)
            lastScheduledDate = earliest
        } catch {
            // 模拟器 / 关闭了后台刷新：不影响前台补跑，安静记一笔
            AppLog.error("简报后台刷新排程失败：\(error.localizedDescription)")
        }
    }

    /// 后台任务完成判定：只有被系统取消才算失败。
    /// 没有新内容、生成失败都不算失败——下一班还会再跑，没必要向系统报错。
    static func completionSuccess(isCancelled: Bool) -> Bool {
        !isCancelled
    }

    /// 系统唤起：先排下一次（这次失败也还有下一班），再跑补跑
    private static func handle(_ task: BGAppRefreshTask) {
        scheduleNext()

        let work = Task { @MainActor in
            let produced = await BriefingRunner.shared.runCatchUp()
            // 生成失败不算任务失败，但要把原因留在日志里
            if produced.isEmpty, let error = BriefingRunner.shared.lastError {
                AppLog.error("简报补跑没有产出：\(error)")
            }
            task.setTaskCompleted(success: completionSuccess(isCancelled: Task.isCancelled))
        }
        task.expirationHandler = {
            work.cancel()
        }
    }
}