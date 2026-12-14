import Foundation

/// 实时活动的纯状态机：与 ActivityKit 解耦，单测直接跑。
/// 真机侧由 `FocusLiveActivityController` 把状态变化翻译成 ActivityKit 调用。
enum FocusActivityPhase: Equatable {
    case idle
    case running(startedAt: Date, title: String)
    case ended(at: Date, completed: Bool)
}

struct FocusLiveActivityState: Equatable {
    private(set) var phase: FocusActivityPhase = .idle

    var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }

    var title: String {
        if case let .running(_, title) = phase { return title }
        return ""
    }

    var startedAt: Date? {
        if case let .running(startedAt, _) = phase { return startedAt }
        return nil
    }

    /// 空标题不发起；重复发起保持原有开始时间，避免计时被重置。
    @discardableResult
    mutating func start(title: String, at date: Date = Date()) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard !isRunning else { return false }
        phase = .running(startedAt: date, title: trimmed)
        return true
    }

    @discardableResult
    mutating func finish(completed: Bool, at date: Date = Date()) -> Bool {
        guard isRunning else { return false }
        phase = .ended(at: date, completed: completed)
        return true
    }

    mutating func reset() {
        phase = .idle
    }
}

enum FocusStartDecision: Equatable {
    case allowed
    case alreadyRunning
    case disabled
}

enum FocusActivityPolicy {
    /// 启动前先看系统是否允许实时活动；不允许时给克制提示，绝不崩。
    static func startDecision(areActivitiesEnabled: Bool, isRunning: Bool) -> FocusStartDecision {
        if !areActivitiesEnabled { return .disabled }
        if isRunning { return .alreadyRunning }
        return .allowed
    }

    static func elapsedSeconds(from start: Date, to now: Date) -> Int {
        max(0, Int(now.timeIntervalSince(start)))
    }

    /// `12:34` / `1:02:03`，只在快速摘要里用；灵动岛本体交给系统计时器。
    static func elapsedText(_ seconds: Int, oversized: Bool = false) -> String {
        let safe = max(0, seconds)
        let hours = safe / 3600
        let minutes = (safe % 3600) / 60
        let secs = safe % 60
        if hours > 0 || oversized {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }
}