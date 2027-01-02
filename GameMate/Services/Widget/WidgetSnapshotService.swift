import Foundation
import SwiftUI
import WidgetKit

/// 主 App 侧的快照构建 / 刷新中心（雾光精简版：今日名句 / 待办 / 未读简报 / 步数）。
@MainActor
enum WidgetSnapshotService {
    static func makeSnapshot(
        todos: TodoStore,
        diary: DiaryStore,
        experience: ExperienceStore,
        now: Date = Date()
    ) -> WidgetSnapshot {
        let openLoop = OpenLoopStore.shared.openLoops()
            .sorted { ($0.dueAt ?? $0.createdAt) < ($1.dueAt ?? $1.createdAt) }
            .first
        let steps = max(ActivityMonitorService.shared.snapshot.steps, experience.todayDay(now: now).steps)
        let period = WidgetTimePeriod.resolve(date: now)
        let seed = Int(now.timeIntervalSince1970 / 1_800)
        let pendingFirst = todos.active.sorted { ($0.dueDate ?? $0.createdAt) < ($1.dueDate ?? $1.createdAt) }.first
        let quote = DailyPassages.passage(now: now)
        let unread = BriefingInboxStore.shared.unreadCount

        return WidgetSnapshot(
            updatedAt: now,
            timePeriod: period,
            presenceLine: WidgetPresenceCopy.presenceLine(
                period: period,
                oneThing: pendingFirst?.title ?? "",
                openLoop: openLoop?.content ?? "",
                eveningClosed: false,
                seed: seed
            ),
            oneThingTitle: pendingFirst?.title ?? "",
            oneThingDone: false,
            pendingTodoCount: todos.active.count,
            todaySteps: steps,
            offPhoneMinutes: ActivityDashboardMath.minutes(AppUsageTracker.shared.awayFromPhoneSeconds),
            openLoopTitle: openLoop?.content ?? "",
            daysTogether: experience.daysKnown(now: now),
            eveningClosed: false,
            oneThingTodoID: nil,
            oneThingID: nil,
            quoteText: quote.text,
            quoteSource: quote.source,
            unreadBriefingCount: unread
        )
    }

    static func refresh(
        todos: TodoStore,
        diary: DiaryStore,
        experience: ExperienceStore,
        now: Date = Date()
    ) {
        let snapshot = makeSnapshot(
            todos: todos,
            diary: diary,
            experience: experience,
            now: now
        )
        WidgetSnapshotStore.app.save(snapshot, now: now)
        WidgetCenter.shared.reloadAllTimelines()
    }
}
