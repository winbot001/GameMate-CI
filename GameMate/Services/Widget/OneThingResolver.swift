import Foundation

/// 今天页 / 小组件 / Siri 共用的「今天一件事」判定。
///
/// 这里只做 `OneThingEngine` 的薄适配：四个出口拿到的 `id` 与标题必须完全一致，
/// 不再各自维护一套「今日到期 / 任意未完成待办」的排序。
struct ResolvedOneThing: Equatable {
    var id: String = ""
    var title: String
    var todoID: UUID?
    var isDone: Bool
}

enum OneThingResolver {
    static func resolve(
        todos: [TodoItem],
        hasDiaryToday: Bool,
        proactive: [ProactiveMessage] = [],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> ResolvedOneThing {
        let input = AnswerCardInput(
            todos: todos,
            hasDiaryToday: hasDiaryToday,
            proactive: proactive,
            now: now
        )
        guard let item = OneThingEngine.candidates(input, calendar: calendar).first else {
            return ResolvedOneThing(
                id: OneThingEngine.emptyCandidateID,
                title: "今天还没有安排",
                todoID: nil,
                isDone: false
            )
        }

        var todoID: UUID?
        if case .completeTodo(let id) = item.action {
            todoID = id
        }
        return ResolvedOneThing(
            id: item.id,
            title: item.title,
            todoID: todoID,
            isDone: item.done
        )
    }
}