import Foundation

struct WorkBatchIDs: Hashable, Codable {
    var batchID: UUID
    var tasks: [UUID]
    var entry: UUID?

    func canUndo(tasks current: [TodoItem], entries: [DiaryEntry]) -> Bool {
        let ids = Set(tasks)
        let matches = current.filter { ids.contains($0.id) && $0.workLink?.batchID == batchID }
        guard matches.count == ids.count else { return false }
        guard let entry else { return true }
        return entries.contains { $0.id == entry && $0.workLink?.batchID == batchID }
    }
}

enum WorkError: LocalizedError {
    case empty, duplicate, changed, unreadable, rollback
    var errorDescription: String? {
        switch self {
        case .empty: return "请填写待办标题或日记正文。"
        case .duplicate: return "这组内容已经保存，可在行动里查看。"
        case .changed: return "记录已经变更，已保留修改。请在行动中单独处理。"
        case .unreadable: return "本地记录读取异常，暂时无法写入。"
        case .rollback: return "待办写入失败，日记回退也未完成。请先核对日记。"
        }
    }
}

/// 先生成变更集，再写入原有两个存储。所有入口共享重复检查和撤销条件。
struct WorkBatch {
    var id = UUID()
    var topic: WorkTopic
    var source: WorkSource?
    var message: WorkMessageRef?
    var titles: [String]
    var due: Date?
    var journal: String

    func prepare(tasks: [TodoItem], entries: [DiaryEntry], now: Date = Date()) throws -> ([TodoItem], DiaryEntry?) {
        let links = tasks.compactMap(\.workLink) + entries.compactMap(\.workLink)
        guard !links.contains(where: { $0.batchID == id }) else { throw WorkError.duplicate }
        let clean = titles.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let text = journal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty || !text.isEmpty else { throw WorkError.empty }
        var origin = source
        origin?.topic = nil
        let link = WorkLink(topic: topic, source: origin, message: message, batchID: id)
        func sameMinute(_ first: Date?, _ second: Date?) -> Bool {
            guard let first, let second else { return first == nil && second == nil }
            return Calendar.current.isDate(first, equalTo: second, toGranularity: .minute)
        }
        var newTasks: [TodoItem] = []
        for title in clean {
            guard !(tasks + newTasks).contains(where: { item in
                item.workLink?.topic?.id == topic.id && !item.isDone &&
                    item.title == title && sameMinute(item.dueDate, due)
            }) else { continue }
            newTasks.append(TodoItem(title: title, dueDate: due, createdAt: now, workLink: link))
        }
        var entry: DiaryEntry?
        if !text.isEmpty && !entries.contains(where: {
            $0.workLink?.topic?.id == topic.id && $0.text == text && Calendar.current.isDate($0.date, inSameDayAs: now)
        }) {
            entry = DiaryEntry(text: text, date: now, workLink: link)
        }
        guard !newTasks.isEmpty || entry != nil else { throw WorkError.duplicate }
        return (newTasks, entry)
    }
}

@MainActor
enum WorkCoordinator {
    @discardableResult
    static func commit(_ batch: WorkBatch, todos: TodoStore, diary: DiaryStore) throws -> ActionReceipt {
        let (tasks, entry) = try batch.prepare(tasks: todos.items, entries: diary.entries)
        let ids = WorkBatchIDs(batchID: batch.id, tasks: tasks.map(\.id), entry: entry?.id)
        try apply(tasks: tasks.isEmpty ? nil : tasks + todos.items,
                  entries: entry.map { diary.entries + [$0] }, todos: todos, diary: diary)
        var parts = [String]()
        if !tasks.isEmpty { parts.append("\(tasks.count) 条待办") }
        if entry != nil { parts.append("1 篇日记") }
        return ActionReceiptStore.shared.record(
            action: "work.add", target: batch.topic.title,
            summary: "已添加" + parts.joined(separator: "和"), payload: .removeWork(ids)
        )
    }

    static func undo(_ batch: WorkBatchIDs, todos: TodoStore, diary: DiaryStore) throws {
        let ids = Set(batch.tasks)
        guard batch.canUndo(tasks: todos.items, entries: diary.entries) else { throw WorkError.changed }
        try apply(tasks: ids.isEmpty ? nil : todos.items.filter { !ids.contains($0.id) },
                  entries: batch.entry.map { id in diary.entries.filter { $0.id != id } },
                  todos: todos, diary: diary)
    }

    /// 无异步交错。日记先写，避免第二次写入失败时已经发出待办提醒。
    /// 两个文件分别原子替换，不能保证进程被强杀时的跨文件原子性。
    static func persist(
        tasks: [TodoItem]?, entries: [DiaryEntry]?, original: [DiaryEntry],
        writeTasks: ([TodoItem]) throws -> Void, writeEntries: ([DiaryEntry]) throws -> Void
    ) throws {
        if let entries { try writeEntries(entries) }
        do {
            if let tasks { try writeTasks(tasks) }
        } catch {
            let failure = error
            if entries != nil {
                do { try writeEntries(original) }
                catch { throw WorkError.rollback }
            }
            throw failure
        }
    }

    private static func apply(tasks: [TodoItem]?, entries: [DiaryEntry]?, todos: TodoStore, diary: DiaryStore) throws {
        guard (tasks == nil || todos.loadError == nil) && (entries == nil || diary.loadError == nil)
        else { throw WorkError.unreadable }
        try persist(tasks: tasks, entries: entries, original: diary.entries,
                    writeTasks: todos.replaceForWork, writeEntries: diary.replaceForWork)
    }
}
