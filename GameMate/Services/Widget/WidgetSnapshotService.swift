import Foundation
import SwiftUI
import WidgetKit

/// 主 App 侧的快照构建 / 刷新中心。
///
/// 触发点（见 RootView）：
/// - 启动、回前台；
/// - 待办变更；
/// - 日记新增 / 归档；
/// - 步数 / 活动快照更新；
/// - 未闭环话题变化；
/// - 早间仪式完成。
///
/// 每次写完都 `WidgetCenter.reloadAllTimelines()`；App Group 不可用时自动落本地，
/// 小组件侧读不到就展示引导态。
@MainActor
enum WidgetSnapshotService {
    static func makeSnapshot(
        todos: TodoStore,
        diary: DiaryStore,
        experience: ExperienceStore,
        settings: SettingsStore? = nil,
        now: Date = Date()
    ) -> WidgetSnapshot {
        let calendar = Calendar.current
        let hasDiaryToday = diary.entries.contains { calendar.isDate($0.date, inSameDayAs: now) }
        // 小组件与今天页答案卡、仪式、Siri 共用 OneThingEngine：
        // 这里把同样的主动消息输入喂给解析器，四端才会指向同一个 id。
        let settings = settings ?? SettingsStore()
        let proactive = ProactiveMessages.items(
            settings: settings,
            tasks: ScheduledTaskStore.shared.tasks,
            now: now
        )
        var oneThing = OneThingResolver.resolve(
            todos: todos.items,
            hasDiaryToday: hasDiaryToday,
            proactive: proactive,
            now: now
        )
        // 没有具体待办时，用户可以手动把「今天一件事」收好；按天记在本机，刷新不丢。
        if oneThing.todoID == nil, OneThingManualDoneStore.isDoneToday(now: now) {
            oneThing.isDone = true
        }
        let openLoop = OpenLoopStore.shared.openLoops()
            .sorted { ($0.dueAt ?? $0.createdAt) < ($1.dueAt ?? $1.createdAt) }
            .first
        let steps = max(ActivityMonitorService.shared.snapshot.steps, experience.todayDay(now: now).steps)
        let period = WidgetTimePeriod.resolve(date: now)
        let seed = Int(now.timeIntervalSince1970 / 1_800)

        return WidgetSnapshot(
            updatedAt: now,
            timePeriod: period,
            presenceLine: WidgetPresenceCopy.presenceLine(
                period: period,
                oneThing: oneThing.title,
                openLoop: openLoop?.content ?? "",
                eveningClosed: experience.isTodayClosed(now: now),
                seed: seed
            ),
            oneThingTitle: oneThing.title,
            oneThingDone: oneThing.isDone,
            pendingTodoCount: todos.active.count,
            todaySteps: steps,
            offPhoneMinutes: ActivityDashboardMath.minutes(AppUsageTracker.shared.awayFromPhoneSeconds),
            openLoopTitle: openLoop?.content ?? "",
            daysTogether: experience.daysKnown(now: now),
            eveningClosed: experience.isTodayClosed(now: now),
            oneThingTodoID: oneThing.todoID?.uuidString,
            oneThingID: oneThing.id
        )
    }

    /// 消费小组件里「轻点完成」排下的动作：有 App Group 时才会真正收到。
    static func consumeWidgetActions(
        todos: TodoStore,
        diary: DiaryStore,
        experience: ExperienceStore,
        settings: SettingsStore? = nil,
        now: Date = Date()
    ) {
        guard let pending = WidgetActionQueue().consume(), pending.completeOneThingAt != nil else { return }
        let snapshot = WidgetSnapshotStore.app.load()
        if let id = snapshot?.oneThingTodoID,
           let todoID = UUID(uuidString: id),
           let index = todos.items.firstIndex(where: { $0.id == todoID }),
           !todos.items[index].isDone {
            let item = todos.items[index]
            todos.toggle(item)
            ActionReceiptStore.shared.record(
                action: "todo.complete",
                target: item.title,
                summary: "完成「\(item.title)」",
                payload: .restoreTodo(item, index: index)
            )
        } else if snapshot?.oneThingDone == true {
            // 小组件收好的是一条「软事项」：主 App 进程里补记当天的完成状态。
            OneThingManualDoneStore.markDone(now: now)
        }
        refresh(todos: todos, diary: diary, experience: experience, settings: settings, now: now)
    }

    static func refresh(
        todos: TodoStore,
        diary: DiaryStore,
        experience: ExperienceStore,
        settings: SettingsStore? = nil,
        now: Date = Date()
    ) {
        let snapshot = makeSnapshot(
            todos: todos,
            diary: diary,
            experience: experience,
            settings: settings,
            now: now
        )
        WidgetSnapshotStore.app.save(snapshot, now: now)
        WidgetCenter.shared.reloadAllTimelines()
    }
}