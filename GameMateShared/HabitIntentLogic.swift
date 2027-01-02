import Foundation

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
