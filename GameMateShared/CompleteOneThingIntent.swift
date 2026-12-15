// 分享扩展也编译 GameMateShared，但它没有主 App 的 TodoStore / 收据 / 日记等类型，
// 也不该注册「完成今天那件事」这个 Intent。整个文件只给主 App 与 Widget 用。
#if !GAMEMATE_SHARE_EXTENSION
import AppIntents
import Foundation
import WidgetKit

/// 小组件 kind 常量：主 App 刷新、Widget Extension 注册、Intent 局部刷新都指向同一组名字。
enum GameMateWidgetKind {
    static let now = "WhaleNowWidget"
    static let lockScreen = "WhaleLockScreenWidget"
}

/// 「完成今天那件事」：Siri / 快捷指令 / 中号小组件轻点共用。
///
/// 同一份源码分别编进主 App 和 Widget Extension：
/// - 主 App 进程：直接改 TodoStore、落 4 秒收据、结束实时活动；
/// - Widget Extension 进程：更新共享快照并把动作排队，等主 App 启动 / 回前台消费。
struct CompleteOneThingIntent: AppIntent {
    static let title: LocalizedStringResource = "完成今天那件事"
    static let description: IntentDescription? = IntentDescription("把今天的一件事收好，并结束对应的灵动岛。")
    static var openAppWhenRun: Bool { false }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        #if GAMEMATE_WIDGET_EXTENSION
        let store = WidgetSnapshotStore.widget
        guard var snapshot = store.load() else {
            return .result(dialog: "点开鲸同步今天。")
        }
        let plan = CompleteOneThingLogic.plan(for: snapshot)
        var savedToSharedStore = true
        var queuedForApp = true
        switch plan {
        case .completeTodo(_), .markSnapshotDone:
            snapshot.oneThingDone = true
            // 两个返回值都要看：无 App Group 时 save 会失败、队列也写不进去，
            // 这种情况下不能回「好了」，必须如实说没同步上（评测 P1-7）。
            savedToSharedStore = store.save(snapshot)
            queuedForApp = WidgetActionQueue().enqueueCompleteOneThing()
            if savedToSharedStore {
                WidgetCenter.shared.reloadTimelines(ofKind: GameMateWidgetKind.now)
                WidgetCenter.shared.reloadTimelines(ofKind: GameMateWidgetKind.lockScreen)
            }
        case .alreadyDone, .nothingToDo:
            break
        }
        let dialog = CompleteOneThingLogic.widgetConfirmation(
            plan: plan,
            snapshot: snapshot,
            savedToSharedStore: savedToSharedStore,
            queuedForApp: queuedForApp
        )
        return .result(dialog: "\(dialog)")
        #else
        let snapshot = WidgetSnapshotStore.app.load()
        let plan = CompleteOneThingLogic.plan(for: snapshot)

        switch plan {
        case .completeTodo(let id):
            if let todoID = UUID(uuidString: id),
               let index = TodoStore.shared.items.firstIndex(where: { $0.id == todoID }) {
                let item = TodoStore.shared.items[index]
                if !item.isDone {
                    TodoStore.shared.toggle(item)
                    ActionReceiptStore.shared.record(
                        action: "todo.complete",
                        target: item.title,
                        summary: "完成「\(item.title)」",
                        payload: .restoreTodo(item, index: index)
                    )
                }
            }
        case .markSnapshotDone:
            var updated = snapshot ?? WidgetSnapshot()
            updated.oneThingDone = true
            WidgetSnapshotStore.app.save(updated)
            OneThingManualDoneStore.markDone()
        case .alreadyDone, .nothingToDo:
            break
        }

        if plan != .alreadyDone, plan != .nothingToDo {
            await FocusLiveActivityController.shared.end(completed: true)
        }
        WidgetSnapshotService.refresh(
            todos: TodoStore.shared,
            diary: DiaryStore.shared,
            experience: ExperienceStore.shared
        )
        return .result(dialog: "\(CompleteOneThingLogic.confirmation(for: plan, snapshot: snapshot))")
        #endif
    }
}
#endif
