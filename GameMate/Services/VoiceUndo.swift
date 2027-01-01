import Foundation
import Observation

/// 记录最近一次写操作的反向动作，让语音指令也能「撤销」。
@MainActor
@Observable
final class VoiceUndo {
    static let shared = VoiceUndo()

    enum Action {
        case removeTodo(UUID)
        case restoreTodo(TodoItem, index: Int)
        case removeDiary(UUID)
        case restoreDiary(DiaryEntry)
        case removeSchedule(UUID)
        case restoreSchedules([ScheduledTask])
    }

    private var action: Action?
    private(set) var label: String?
    private(set) var hasPending = false
    private var recordedAt: Date?

    private init() {}

    func record(_ action: Action, label: String) {
        self.action = action
        self.label = label
        recordedAt = Date()
        hasPending = true
    }

    func undo(todos: TodoStore, diary: DiaryStore) -> String? {
        guard hasPending, let action, let label else {
            clear()
            return nil
        }

        if let recordedAt, Date().timeIntervalSince(recordedAt) > 24 * 60 * 60 {
            clear()
            return nil
        }

        switch action {
        case .removeTodo(let id):
            todos.remove(id: id)

        case .restoreTodo(let item, let index):
            if todos.items.contains(where: { $0.id == item.id }) {
                todos.update(item)
            } else {
                todos.insert(item, at: index)
            }

        case .removeDiary(let id):
            diary.remove(id: id)

        case .restoreDiary(let entry):
            if diary.entries.contains(where: { $0.id == entry.id }) {
                diary.update(entry)
            } else {
                diary.add(entry)
            }

        case .removeSchedule(let id):
            ScheduledTaskStore.shared.remove(id: id)

        case .restoreSchedules(let tasks):
            ScheduledTaskStore.shared.restore(tasks)
        }

        clear()
        return "已撤销：\(label)"
    }

    func clear() {
        action = nil
        label = nil
        recordedAt = nil
        hasPending = false
    }
}