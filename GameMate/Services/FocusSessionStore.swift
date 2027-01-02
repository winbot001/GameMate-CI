import Foundation
import Observation

/// 最小专注计时：25 分钟，一次只跑一个。
/// 到点后往今天的日记里写一条「专注 25 分钟。」并落 4 秒收据；
/// 退出 App 再回来会接着算，超过 27 小时的旧会话直接清掉，避免补写假记录。
@MainActor
@Observable
final class FocusSessionStore {
    static let shared = FocusSessionStore()

    static let duration: TimeInterval = 25 * 60
    /// 超过这个时长仍未收尾的会话视为过期，不再补写
    private static let staleLimit: TimeInterval = duration + 2 * 60 * 60
    private static let storageKey = "gm.focus.startedAt.v1"

    private(set) var startedAt: Date?

    private init() {
        let timestamp = UserDefaults.standard.double(forKey: Self.storageKey)
        if timestamp > 0 {
            startedAt = Date(timeIntervalSince1970: timestamp)
        }
    }

    var isActive: Bool { startedAt != nil }

    func remaining(now: Date = Date()) -> TimeInterval {
        guard let startedAt else { return 0 }
        return max(0, Self.duration - now.timeIntervalSince(startedAt))
    }

    func start(now: Date = Date()) {
        startedAt = now
        persist()
    }

    func cancel() {
        startedAt = nil
        persist()
    }

    @discardableResult
    func completeIfNeeded(now: Date = Date(), diary: DiaryStore) -> ActionReceipt? {
        guard let startedAt else { return nil }
        let elapsed = now.timeIntervalSince(startedAt)

        if elapsed >= Self.staleLimit {
            self.startedAt = nil
            persist()
            return nil
        }
        guard elapsed >= Self.duration else { return nil }

        self.startedAt = nil
        persist()

        var entry = DiaryEntry()
        entry.date = startedAt.addingTimeInterval(Self.duration)
        entry.text = "专注 25 分钟。"
        diary.add(entry)

        return ActionReceiptStore.shared.record(
            action: "focus.complete",
            target: "25 分钟",
            summary: "已记录 · 专注 25 分钟",
            payload: .removeDiary(entry.id)
        )
    }

    /// 截图 / 单测重置用
    func reset() {
        startedAt = nil
        UserDefaults.standard.removeObject(forKey: Self.storageKey)
    }

    private func persist() {
        if let startedAt {
            UserDefaults.standard.set(startedAt.timeIntervalSince1970, forKey: Self.storageKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.storageKey)
        }
    }
}