import Foundation
import Observation

/// 被用户选中后才跟随这个事项进入模型上下文。完成数、时间和下一步永远从原记录读取。
struct WorkMemory: Identifiable, Codable, Equatable {
    var topic: WorkTopic
    var note: String
    var updatedAt: Date
    var id: UUID { topic.id }
}

struct WorkProgress {
    static func describe(_ group: WorkGroup, memory: WorkMemory? = nil) -> String {
        let done = group.tasks.filter(\.isDone).sorted { ($0.completedAt ?? $0.createdAt) > ($1.completedAt ?? $1.createdAt) }
        var lines = ["「\(group.topic.title)」已完成 \(done.count)/\(group.tasks.count) 项，关联 \(group.entries.count) 篇日记。"]
        if let last = done.first { lines.append("最近完成「\(last.title)」。") }
        if let next = group.remaining.first {
            let due = next.dueDate.map { date -> String in
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "zh_CN")
                formatter.dateFormat = "M月d日 HH:mm"
                return "（" + formatter.string(from: date) + "）"
            } ?? "（未排期）"
            lines.append("下一步是「\(next.title)」\(due)。")
        } else {
            lines.append(group.tasks.isEmpty ? "还没有安排待办。" : "这件事的待办都完成了，可以回顾一下。")
        }
        if let memory, memory.id == group.id, !memory.note.isEmpty {
            lines.append("你让我记住的是「\(memory.note)」。")
        }
        return lines.joined(separator: "\n")
    }

    /// 全局问进度时不擅自把某一份个人记忆放到新会话。
    static func answer(source: WorkSource?, tasks: [TodoItem], entries: [DiaryEntry], memories: [WorkMemory]) -> String {
        let groups = WorkGroup.collect(tasks: tasks, entries: entries)
        if let topic = WorkGroup.suggested(in: groups, source: source, message: nil) {
            guard let group = groups.first(where: { $0.id == topic.id }) else {
                return "「\(topic.title)」已经没有关联记录。可以在行动中重新选择事项。"
            }
            return describe(group, memory: memories.first(where: { $0.id == group.id }))
        }
        if source?.isEmpty == false { return "这个来源还没有唯一关联的事项。请在行动中选中事项后再问我。" }
        let completed = tasks.filter(\.isDone).sorted { ($0.completedAt ?? $0.createdAt) > ($1.completedAt ?? $1.createdAt) }
        let pending = tasks.filter { !$0.isDone }.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority.rawValue > rhs.priority.rawValue }
            return (lhs.dueDate ?? .distantFuture, rhs.createdAt) < (rhs.dueDate ?? .distantFuture, lhs.createdAt)
        }
        var lines = ["全部行动中已完成 \(completed.count) 项，还有 \(pending.count) 项待办。"]
        if let last = completed.first { lines.append("最近完成「\(last.title)」。") }
        if let next = pending.first { lines.append("下一步可以先做「\(next.title)」。") }
        if !groups.isEmpty { lines.append("从「行动」打开一件事再问我，可以只看它的进度。") }
        return lines.joined(separator: "\n")
    }
}

@MainActor
@Observable
final class WorkInbox {
    static let shared = WorkInbox()
    private struct State: Codable {
        var drafts: [WorkDraft] = []
        var memories: [WorkMemory] = []
    }
    private var state = State()
    private let file: URL
    private var blocked = false
    private(set) var issue: String?
    var pending: [WorkDraft] { state.drafts }
    var memories: [WorkMemory] { state.memories }
    var hasIssue: Bool { issue != nil }

    init(file: URL? = nil) {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.file = file ?? root.appendingPathComponent("work-inbox-v1.json")
        guard FileManager.default.fileExists(atPath: self.file.path) else { return }
        do {
            state = try JSONDecoder().decode(State.self, from: Data(contentsOf: self.file))
        } catch {
            blocked = true
            issue = "无法读取待确认安排和事项记忆，已保留原文件。请解锁设备后重试。"
        }
    }

    @discardableResult
    private func change(_ update: (inout State) -> Void) -> Bool {
        guard !blocked else { return false }
        var next = state
        update(&next)
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            state = next
            issue = nil
            return true
        } catch {
            issue = "未能保存待确认安排或事项记忆，请检查设备存储空间。"
            return false
        }
    }

    @discardableResult
    func stage(_ draft: WorkDraft) -> Bool {
        change { next in
            next.drafts.removeAll { $0.id == draft.id }
            next.drafts.insert(draft, at: 0)
        }
    }

    @discardableResult
    func discard(_ id: UUID) -> Bool {
        guard pending.contains(where: { $0.id == id }) else { return true }
        return change { $0.drafts.removeAll { $0.id == id } }
    }

    func offerVoice(_ text: String, source: WorkSource?, message: WorkMessageRef?) {
        guard let intent = WorkIntentParser.command(text) else { return }
        let draft = WorkDraft(intent: intent, source: source, reference: message, voice: true)
        if pending.contains(where: {
            $0.fromVoice && $0.source == source && $0.tasks == draft.tasks &&
                $0.journal == draft.journal && $0.due == draft.due
        }) { return }
        stage(draft)
    }

    func progress(source: WorkSource?, todos: TodoStore, diary: DiaryStore) -> String {
        guard todos.loadError == nil && diary.loadError == nil else { return "暂时无法读取完整记录，请稍后再查进度。" }
        return WorkProgress.answer(source: source, tasks: todos.items, entries: diary.entries, memories: memories)
    }

    @discardableResult
    func remember(_ topic: WorkTopic, note: String) -> Bool {
        let clean = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 400 else { return false }
        return change { data in
            data.memories.removeAll { $0.id == topic.id }
            data.memories.insert(WorkMemory(topic: topic, note: clean, updatedAt: Date()), at: 0)
        }
    }

    @discardableResult
    func forget(_ id: UUID) -> Bool {
        change { $0.memories.removeAll { $0.id == id } }
    }

    func clearMemories() {
        change { $0.memories.removeAll() }
    }
}

