import ActivityKit
import Foundation
import Observation

/// 实时活动的真机侧控制器：只负责 ActivityKit 的发起 / 结束，
/// 业务判断放在共享的 `FocusLiveActivityState` / `FocusActivityPolicy` 里（可单测）。
@MainActor
@Observable
final class FocusLiveActivityController {
    static let shared = FocusLiveActivityController()

    private(set) var isRunning: Bool
    private(set) var lastDecision: FocusStartDecision?
    @ObservationIgnored private var current: Activity<GameMateFocusAttributes>?
    @ObservationIgnored private var currentState: GameMateFocusAttributes.ContentState?

    private init() {
        isRunning = !Activity<GameMateFocusAttributes>.activities.isEmpty
        current = Activity<GameMateFocusAttributes>.activities.first
        currentState = current?.contentState
    }

    /// 用户主动点「挂上灵动岛」时调用。
    /// 系统未开启实时活动 / 已经在上岛 / 发起失败，都只返回状态给 UI 提示，绝不崩。
    func start(title: String, presence: String, now: Date = Date()) -> FocusStartDecision {
        let decision = FocusActivityPolicy.startDecision(
            areActivitiesEnabled: ActivityAuthorizationInfo().areActivitiesEnabled,
            isRunning: isRunning
        )
        guard decision == .allowed else {
            lastDecision = decision
            syncWithSystem()
            return decision
        }

        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            lastDecision = .disabled
            return .disabled
        }

        let attributes = GameMateFocusAttributes(sessionTitle: "鲸 · 今天一件事", createdAt: now)
        let state = GameMateFocusAttributes.ContentState(
            title: trimmed,
            presenceLine: presence,
            startedAt: now,
            kind: "oneThing"
        )
        do {
            let activity = try Activity<GameMateFocusAttributes>.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: nil),
                pushType: nil
            )
            current = activity
            currentState = state
            isRunning = true
            lastDecision = .allowed
            return .allowed
        } catch {
            current = nil
            currentState = nil
            isRunning = false
            lastDecision = .disabled
            return .disabled
        }
    }

    /// 完成 / 收起 / 用户主动结束：全部立即下岛，不残留。
    func end(completed: Bool = false, now: Date = Date()) async {
        let activities = Activity<GameMateFocusAttributes>.activities
        for activity in activities {
            let base = activity.contentState
            let state = GameMateFocusAttributes.ContentState(
                title: base.title,
                presenceLine: base.presenceLine,
                startedAt: base.startedAt,
                isCompleted: completed,
                kind: base.kind
            )
            await activity.end(
                ActivityContent(state: state, staleDate: nil),
                dismissalPolicy: .immediate
            )
        }
        if activities.isEmpty, let storedActivity = self.current, let storedState = self.currentState {
            let state = GameMateFocusAttributes.ContentState(
                title: storedState.title,
                presenceLine: storedState.presenceLine,
                startedAt: storedState.startedAt,
                isCompleted: completed,
                kind: storedState.kind
            )
            await storedActivity.end(
                ActivityContent(state: state, staleDate: nil),
                dismissalPolicy: .immediate
            )
        }
        current = nil
        currentState = nil
        isRunning = false
        lastDecision = nil
    }

    /// 用户在系统里手动收掉时，回到 App 后状态也要对上。
    func syncWithSystem() {
        let activities = Activity<GameMateFocusAttributes>.activities
        isRunning = !activities.isEmpty
        if activities.isEmpty {
            current = nil
            currentState = nil
        } else if current == nil {
            current = activities.first
            currentState = activities.first?.contentState
        }
    }
}