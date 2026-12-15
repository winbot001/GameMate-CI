import Foundation
import Observation

// MARK: - 助手动作收据
// S2 策略：新增类写操作直接执行，执行后立刻落一条收据（4 秒内可撤销）；
// 删除类写操作强确认后执行，同样留收据。收据是「它到底改了什么」的长期凭据。

/// 撤销指令：真正回滚对应的本地数据。
/// 新增字段/新增 case 时保持旧文件可解码（见 ActionReceipt.init(from:)）。
enum ReceiptUndo: Codable, Hashable {
    /// 撤销「新增待办」：删掉这条
    case removeTodo(UUID)
    /// 撤销「完成/改期/删除待办」：把原值放回原位置
    case restoreTodo(TodoItem, index: Int)
    /// 撤销「批量写入日程」：删掉这一批
    case removeTodos([UUID])
    /// 撤销「写日记」：删掉新写的那条
    case removeDiary(UUID)
    /// 撤销「追加到今天的日记」：恢复原文
    case restoreDiary(DiaryEntry)
    /// 撤销「创建定时任务」
    case removeSchedule(UUID)
    /// 撤销「删除定时任务」
    case restoreSchedules([ScheduledTask])
    /// 撤销「设闹钟」
    case cancelAlarm(String)
    /// 撤销「记录持仓」：恢复上一次持仓
    case restorePosition(code: String, previous: StockPosition?)
    /// 撤销「记住一条」
    case removeMemory(UUID)
    /// 撤销「记住一条用户规则」
    case removeUserRule(UUID)
    /// 撤销「收藏探索卡片」：删掉这条收藏
    case removeFavorite(String)
    /// 撤销「取消收藏」：把收藏快照放回
    case restoreFavorite(DiscoverFavorite)
    /// 撤销「收进资料库」：把这份文档连同切片一起删掉（Phase 3）
    case removeKnowledgeDocument(String)
    case none

    var isNoop: Bool {
        if case .none = self { return true }
        return false
    }
}

struct ActionReceipt: Identifiable, Codable, Hashable {
    /// 撤销窗口：4 秒
    static let undoWindow: TimeInterval = 4

    var id: UUID = UUID()
    /// 机器可读的动作名：todo.add / plan.apply / diary.write / alarm.set / schedule.create / memory.add / position.set / todo.delete …
    var action: String = ""
    /// 作用对象（标题、代码、任务名）
    var target: String = ""
    /// 给用户看的一句话
    var summary: String = ""
    /// 变更前 / 变更后的状态描述
    var before: String? = nil
    var after: String? = nil
    var createdAt: Date = Date()
    var undoable: Bool = false
    var undone: Bool = false
    /// 撤销所需的本地数据；nil 表示只能回看
    var payload: ReceiptUndo? = nil

    private enum CodingKeys: String, CodingKey {
        case id, action, target, summary, before, after, createdAt, undoable, undone, payload
    }

    /// 逐字段 decodeIfPresent：旧版本文件缺字段也能读出来
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        action = try container.decodeIfPresent(String.self, forKey: .action) ?? ""
        target = try container.decodeIfPresent(String.self, forKey: .target) ?? ""
        summary = try container.decodeIfPresent(String.self, forKey: .summary) ?? ""
        before = try container.decodeIfPresent(String.self, forKey: .before)
        after = try container.decodeIfPresent(String.self, forKey: .after)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        undoable = try container.decodeIfPresent(Bool.self, forKey: .undoable) ?? false
        undone = try container.decodeIfPresent(Bool.self, forKey: .undone) ?? false
        payload = try? container.decodeIfPresent(ReceiptUndo.self, forKey: .payload)
    }

    init(
        id: UUID = UUID(),
        action: String,
        target: String,
        summary: String,
        before: String? = nil,
        after: String? = nil,
        createdAt: Date = Date(),
        undoable: Bool = false,
        undone: Bool = false,
        payload: ReceiptUndo? = nil
    ) {
        self.id = id
        self.action = action
        self.target = target
        self.summary = summary
        self.before = before
        self.after = after
        self.createdAt = createdAt
        self.undoable = undoable
        self.undone = undone
        self.payload = payload
    }

    /// 4 秒撤销窗口里还剩多久；过期返回 0。
    func undoSecondsRemaining(at now: Date = Date()) -> TimeInterval {
        max(0, Self.undoWindow - now.timeIntervalSince(createdAt))
    }

    /// 这一刻是否还能撤销（有回滚数据、没撤销过、还在窗口内）。
    func isUndoableNow(at now: Date = Date()) -> Bool {
        undoable
            && !undone
            && !(payload?.isNoop ?? true)
            && undoSecondsRemaining(at: now) > 0
    }

    /// 收据条上的倒计时数字：1…4，向上取整；不可撤销时为 0。
    func undoCountdown(at now: Date = Date()) -> Int {
        guard isUndoableNow(at: now) else { return 0 }
        return max(1, Int(ceil(undoSecondsRemaining(at: now))))
    }
}

/// 收据日志：落盘 assistant_actions.json，足迹页「助手动作」和 4 秒撤销条都读它。
@MainActor
@Observable
final class ActionReceiptStore {
    static let shared = ActionReceiptStore()

    /// 新的在最前面
    private(set) var receipts: [ActionReceipt] = []
    /// 撤销窗口：4 秒（唯一来源在 ActionReceipt）
    static let undoWindow: TimeInterval = ActionReceipt.undoWindow

    private let fileURL: URL
    private let limit = 200
    /// 4 秒撤销条定时器
    private var expiryTask: Task<Void, Never>?

    /// 测试可以注入临时文件，避免动到真实收据日志。
    init(fileURL: URL? = nil) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.fileURL = fileURL ?? base.appendingPathComponent("assistant_actions.json")
        load()
    }

    /// 刚发生、还在 4 秒窗口内的收据（底部撤销条用）。
    /// 多条同时可撤销时按「先进先出」排队：最老的一条先展示、先撤销，撤完自然轮到下一条。
    var liveUndoable: ActionReceipt? {
        liveUndoable(at: Date())
    }

    /// 指定时刻的撤销条收据：倒计时视图每帧调用它，过期自动消失。
    func liveUndoable(at now: Date) -> ActionReceipt? {
        queuedUndoable(at: now).first
    }

    /// 此刻窗口内还没撤销的全部收据，按创建时间从早到晚。
    /// 连点完成两件待办时两条都在这儿，收据条可以按条展示、按条撤销。
    func queuedUndoable(at now: Date) -> [ActionReceipt] {
        receipts
            .filter { $0.isUndoableNow(at: now) }
            .sorted { $0.createdAt < $1.createdAt }
    }

    /// 队列里还剩几条（含正在展示的那一条）。
    func pendingUndoableCount(at now: Date = Date()) -> Int {
        queuedUndoable(at: now).count
    }

    /// 今天做了多少件
    var todayCount: Int {
        receipts.filter { Calendar.current.isDateInToday($0.createdAt) }.count
    }

    @discardableResult
    func record(
        action: String,
        target: String,
        summary: String,
        before: String? = nil,
        after: String? = nil,
        undoable: Bool = true,
        payload: ReceiptUndo? = nil
    ) -> ActionReceipt {
        let receipt = ActionReceipt(
            action: action,
            target: target,
            // 全站收据文案统一收口：半角省略号→全角、中英/中文与数字之间补空格。
            summary: ChineseTypography.finish(summary),
            before: before,
            after: after,
            undoable: undoable && !(payload?.isNoop ?? true),
            payload: payload
        )
        receipts.insert(receipt, at: 0)
        if receipts.count > limit {
            receipts.removeLast(receipts.count - limit)
        }
        save()
        scheduleExpiry()
        return receipt
    }

    /// 回滚一条收据对应的数据，成功后标成已撤销。
    /// 资料库删除走到 async 存储，所以这里也 async；其余分支仍然是即时的主线程操作。
    @discardableResult
    func undo(id: UUID, todos: TodoStore, diary: DiaryStore) async -> String? {
        guard let index = receipts.firstIndex(where: { $0.id == id }) else { return nil }
        let receipt = receipts[index]
        guard receipt.undoable, !receipt.undone, let payload = receipt.payload else { return nil }

        switch payload {
        case .removeTodo(let todoID):
            todos.remove(id: todoID)

        case .restoreTodo(let item, let position):
            if todos.items.contains(where: { $0.id == item.id }) {
                todos.update(item)
            } else {
                todos.insert(item, at: position)
            }

        case .removeTodos(let ids):
            for todoID in ids {
                todos.remove(id: todoID)
            }

        case .removeDiary(let entryID):
            diary.remove(id: entryID)

        case .restoreDiary(let entry):
            if diary.entries.contains(where: { $0.id == entry.id }) {
                diary.update(entry)
            } else {
                diary.add(entry)
            }

        case .removeSchedule(let taskID):
            ScheduledTaskStore.shared.remove(id: taskID)

        case .restoreSchedules(let tasks):
            ScheduledTaskStore.shared.restore(tasks)

        case .cancelAlarm(let identifier):
            AlarmScheduler.cancel(identifier: identifier)

        case .restorePosition(let code, let previous):
            if let previous {
                StockStore.shared.setPosition(previous, for: code)
            } else {
                StockStore.shared.removePosition(for: code)
            }

        case .removeMemory(let factID):
            AssistantMemory.remove(id: factID)

        case .removeUserRule(let ruleID):
            UserRuleStore.shared.remove(id: ruleID)

        case .removeFavorite(let id):
            DiscoverFavoriteStore.shared.remove(id: id)

        case .restoreFavorite(let item):
            DiscoverFavoriteStore.shared.restore(item)

        case .removeKnowledgeDocument(let documentID):
            guard await KnowledgeLibrary.shared.remove(documentID: documentID) else { return nil }

        case .none:
            return nil
        }

        receipts[index].undone = true
        receipts[index].undoable = false
        save()
        return "已撤销：\(receipt.summary)"
    }

    /// 撤销条消失后调用，把窗口外的收据标成不可撤销（收据本身留着回看）
    func markExpired() {
        var changed = false
        let now = Date()
        for index in receipts.indices where receipts[index].undoable && !receipts[index].undone {
            if now.timeIntervalSince(receipts[index].createdAt) > Self.undoWindow {
                receipts[index].undoable = false
                changed = true
            }
        }
        if changed { save() }
    }

    func clear() {
        receipts = []
        save()
    }

    // MARK: - 落盘

    private func scheduleExpiry() {
        expiryTask?.cancel()
        expiryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((Self.undoWindow + 0.5) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.markExpired()
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        if let decoded = try? JSONDecoder().decode([ActionReceipt].self, from: data) {
            receipts = decoded
            // 重启后窗口一定已过，避免旧收据还能撤销
            markExpired()
        } else {
            AppLog.error("助手动作收据读取失败，已忽略旧文件")
        }
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(receipts)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            AppLog.error("助手动作收据保存失败：\(error.localizedDescription)")
        }
    }
}
