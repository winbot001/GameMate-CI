import Foundation

// MARK: - 「完成今天那件事」的纯决策
//
// AppIntent / 小组件按钮 / 实时活动共用这套判断：
// 有待办就回写待办；没有待办就只把快照标记完成；已经完成就明确回一句。

enum CompleteOneThingPlan: Equatable {
    case completeTodo(id: String)
    case markSnapshotDone
    case alreadyDone
    case nothingToDo
}

enum CompleteOneThingLogic {
    static func plan(for snapshot: WidgetSnapshot?) -> CompleteOneThingPlan {
        guard let snapshot else { return .nothingToDo }
        if snapshot.oneThingDone { return .alreadyDone }
        if let id = snapshot.oneThingTodoID, !id.isEmpty { return .completeTodo(id: id) }
        if !snapshot.oneThingTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .markSnapshotDone
        }
        return .nothingToDo
    }

    static func confirmation(for plan: CompleteOneThingPlan, snapshot: WidgetSnapshot?) -> String {
        switch plan {
        case .completeTodo:
            let title = snapshot?.oneThingTitle ?? ""
            return title.isEmpty ? "收好了。" : "「\(title)」收好了。"
        case .markSnapshotDone:
            return "今天这件事收好了。"
        case .alreadyDone:
            return "今天那件事已经收好了。"
        case .nothingToDo:
            return "今天还没有要收的事。"
        }
    }

    /// 小组件进程（Widget Extension）专用的回话（对应评测 P1-7）。
    ///
    /// 没有 App Group 时，`WidgetSnapshotStore.save` 会返回 false、动作队列也写不进去，
    /// 这时**绝不能**无条件回「好了」：必须说清楚「还没和主 App 同步上」。
    static func widgetConfirmation(
        plan: CompleteOneThingPlan,
        snapshot: WidgetSnapshot?,
        savedToSharedStore: Bool,
        queuedForApp: Bool
    ) -> String {
        switch plan {
        case .alreadyDone, .nothingToDo:
            return confirmation(for: plan, snapshot: snapshot)
        case .completeTodo(_), .markSnapshotDone:
            guard savedToSharedStore, queuedForApp else {
                return "还没和主 App 同步上，点开鲸确认一下。"
            }
            return confirmation(for: plan, snapshot: snapshot)
        }
    }
}

// MARK: - 今天摘要（Siri / 快捷指令）

enum TodaySummaryComposer {
    static func summary(snapshot: WidgetSnapshot?, period: WidgetTimePeriod) -> String {
        guard let snapshot else { return "还没同步到今天，点开鲸看一眼。" }

        let oneThing = snapshot.oneThingTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let steps = WidgetPresenceCopy.grouped(snapshot.todaySteps)
        let pending = snapshot.pendingTodoCount

        if period == .lateNight {
            var parts: [String] = ["今天就到这儿。"]
            if !oneThing.isEmpty {
                parts.append(snapshot.oneThingDone ? "「\(oneThing)」收好了。" : "「\(oneThing)」明天再弄。")
            }
            if pending > 0 { parts.append("还有 \(pending) 件事，明天再说。") }
            parts.append("先睡。")
            return parts.prefix(4).joined()
        }

        var parts: [String] = []
        switch period {
        case .dawn: parts.append("早上好。")
        case .day: parts.append("今天这样安排。")
        case .evening: parts.append("今天差不多了。")
        case .lateNight: break
        }

        if oneThing.isEmpty {
            parts.append("今天还没有安排一件事。")
        } else if snapshot.oneThingDone {
            parts.append("今天那件事「\(oneThing)」已经收好了。")
        } else {
            parts.append("今天一件事是「\(shorten(oneThing))」。")
        }

        if pending > 0 {
            parts.append("还有 \(pending) 件待办，已经走了 \(steps) 步。")
        } else {
            parts.append("待办清空了，已经走了 \(steps) 步。")
        }

        let openLoop = snapshot.openLoopTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !openLoop.isEmpty, parts.count < 4 {
            parts.append("还记着你说的「\(shorten(openLoop))」。")
        }
        return parts.prefix(4).joined()
    }

    private static func shorten(_ text: String) -> String {
        text.count <= 24 ? text : String(text.prefix(24)) + "…"
    }
}

// MARK: - 问鲸（本地一句话回应）

enum AskWhaleLogic {
    static let tiredMarkers = ["累", "困", "烦", "难受", "不想", "撑不住", "焦虑", "压力"]

    static func reply(prompt: String?, snapshot: WidgetSnapshot?, period: WidgetTimePeriod) -> String {
        let trimmed = (prompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let oneThing = snapshot?.oneThingTitle.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let steps = WidgetPresenceCopy.grouped(snapshot?.todaySteps ?? 0)

        if trimmed.isEmpty {
            if oneThing.isEmpty { return "我在。今天还没定一件事，想先聊哪件？" }
            return "我在。今天一件事是「\(truncate(oneThing))」，你想从哪件开始？"
        }

        if tiredMarkers.contains(where: { trimmed.contains($0) }) {
            return "先别硬扛。今天已经走了 \(steps) 步，剩下的一件一件来，我陪着。"
        }

        if period == .lateNight {
            return "这个明天说。你先把今天放下，去睡。"
        }

        if oneThing.isEmpty {
            return "记下了。今天还没有一件事，要不要先挑一件最小的？"
        }
        return "记下了。今天一件事是「\(truncate(oneThing))」，我在旁边，想细聊就点开我。"
    }

    private static func truncate(_ text: String) -> String {
        text.count <= 20 ? text : String(text.prefix(20)) + "…"
    }
}

// MARK: - 速记

enum QuickCaptureLogic {
    static func normalized(_ text: String) -> String? {
        let trimmed = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(500))
    }

    static func confirmation(for text: String) -> String {
        "记下了：\(WidgetPresenceCopy.shorten(text, limit: 24))"
    }
}
