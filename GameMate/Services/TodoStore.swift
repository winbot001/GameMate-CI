import Foundation
import Observation

@MainActor
@Observable
final class TodoStore {
    /// AppIntents / 小组件回写 / 根视图共用同一个实例，避免「快捷指令改了另一份」。
    static let shared = TodoStore()

    private(set) var items: [TodoItem] = []
    /// 本地文件解析失败时给界面看；只写日志会让用户以为数据凭空没了
    private(set) var loadError: String?

    private let fileURL: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        fileURL = base.appendingPathComponent("todos.json")
        load()
        let snapshot = items
        Task { await Reminders.sync(snapshot) }
    }

    var active: [TodoItem] {
        items
            .filter { !$0.isDone }
            .sorted { lhs, rhs in
                if lhs.priority.rawValue != rhs.priority.rawValue {
                    return lhs.priority.rawValue > rhs.priority.rawValue
                }
                let lhsDue = lhs.dueDate ?? Date.distantFuture
                let rhsDue = rhs.dueDate ?? Date.distantFuture
                if lhsDue != rhsDue { return lhsDue < rhsDue }
                return lhs.createdAt > rhs.createdAt
            }
    }

    var completed: [TodoItem] {
        items
            .filter { $0.isDone }
            .sorted { ($0.completedAt ?? $0.createdAt) > ($1.completedAt ?? $1.createdAt) }
    }

    /// 本周已完成多少条，首页和摘要卡用
    var completedThisWeek: Int {
        let calendar = Calendar.current
        guard let weekStart = calendar.dateInterval(of: .weekOfYear, for: Date())?.start else { return 0 }
        return items.filter { item in
            guard item.isDone, let doneAt = item.completedAt else { return false }
            return doneAt >= weekStart
        }.count
    }

    var todayItems: [TodoItem] {
        let calendar = Calendar.current
        return active.filter { item in
            guard let due = item.dueDate else { return false }
            return calendar.isDateInToday(due) || due < Date()
        }
    }

    func add(_ item: TodoItem) {
        var newItem = item
        if newItem.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            newItem.title = "未命名待办"
        }
        newItem.createdAt = Date()
        items.insert(newItem, at: 0)
        save()
    }

    func update(_ item: TodoItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index] = item
        items[index].workLink?.batchID = nil
        save()
    }

    func toggle(_ item: TodoItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].isDone.toggle()
        items[index].workLink?.batchID = nil
        items[index].completedAt = items[index].isDone ? Date() : nil

        // 重复事项：划掉这一次，顺手把下一次排进来
        if items[index].isDone, let rule = items[index].repeatRule {
            var next = items[index]
            next.id = UUID()
            next.isDone = false
            next.completedAt = nil
            next.createdAt = Date()
            let base = next.dueDate ?? Date()
            next.dueDate = rule.next(after: base)
            items.insert(next, at: 0)
        }

        save()
    }

    func remove(id: UUID) {
        if let item = items.first(where: { $0.id == id }),
           let eventID = item.calendarEventID {
            Task { await CalendarWriter.delete(eventID: eventID) }
        }
        items.removeAll { $0.id == id }
        save()
    }

    /// 撤销删除：放回原来的位置
    func insert(_ item: TodoItem, at index: Int) {
        let clamped = min(max(index, 0), items.count)
        items.insert(item, at: clamped)
        save()
    }

    func clearCompleted() {
        let eventIDs = items.filter(\.isDone).compactMap(\.calendarEventID)
        for eventID in eventIDs {
            Task { await CalendarWriter.delete(eventID: eventID) }
        }
        items.removeAll { $0.isDone }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        do {
            items = try JSONDecoder().decode([TodoItem].self, from: data)
        } catch {
            AppLog.error("待办读取失败：\(error.localizedDescription)")
            loadError = "待办数据读取失败，原文件已另存备份；继续添加会写入新文件。"
            preserveCorruptFile()
        }
    }

    private func preserveCorruptFile() {
        let stamp = Int(Date().timeIntervalSince1970)
        let copy = fileURL
            .deletingLastPathComponent()
            .appendingPathComponent("todos.corrupt-\(stamp).json")
        try? FileManager.default.copyItem(at: fileURL, to: copy)
    }

    func dismissLoadError() {
        loadError = nil
    }

    /// 从备份恢复；按 id 去重，返回新增条数
    @discardableResult
    func restore(_ incoming: [TodoItem]) -> Int {
        let existing = Set(items.map(\.id))
        let newItems = incoming.filter { !existing.contains($0.id) }
        guard !newItems.isEmpty else { return 0 }
        items.append(contentsOf: newItems)
        save()
        return newItems.count
    }

    func replaceForWork(_ next: [TodoItem]) throws {
        try write(next)
        items = next
        Task { await Reminders.sync(next) }
    }

    private func write(_ next: [TodoItem]) throws {
        try JSONEncoder().encode(next).write(to: fileURL, options: .atomic)
    }

    private func save() {
        do {
            try write(items)
        } catch {
            AppLog.error("待办保存失败：\(error.localizedDescription)")
        }
        let snapshot = items
        Task { await Reminders.sync(snapshot) }
    }
}
