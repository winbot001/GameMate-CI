import Foundation

/// 451 只提供用户字幕，459 才结束这一轮。服务端显式标成中间结果的字幕不能转成指令。
struct VoiceCallASR {
    private var candidate: String?

    mutating func update(_ result: [String: Any]) {
        candidate = nil
        if let role = result["role"] as? String, role != "user" { return }
        guard result["is_interim"] as? Bool != true,
              result["is_partial"] as? Bool != true,
              result["is_final"] as? Bool != false,
              result["definite"] as? Bool != false,
              let text = result["text"] as? String else { return }
        candidate = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    mutating func end() -> String? {
        defer { candidate = nil }
        guard let candidate, !candidate.isEmpty else { return nil }
        return candidate
    }
}

/// 只在本次通话中保留明确口述的草稿，结束前可以说「取消刚才那条」。
struct VoiceWorkTurns {
    enum Outcome: Equatable {
        case forward, progress, staged, duplicate, cancelled, incomplete
    }

    private var pending: [String] = []

    mutating func receive(_ raw: String, final: Bool) -> Outcome {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .forward }
        let key = Self.key(text)
        let cancel = ["算了", "取消", "撤销", "取消刚才那条", "撤销刚才那条", "不要记了", "不用记了", "取消全部草稿"].contains(key)
        if cancel, !pending.isEmpty {
            guard final else { return .incomplete }
            if key == "取消全部草稿" { pending.removeAll() } else { pending.removeLast() }
            return .cancelled
        }
        if final, WorkIntentParser.progressQuery(text) { return .progress }
        guard WorkIntentParser.command(text) != nil else { return .forward }
        guard final else { return .incomplete }
        guard !pending.contains(where: { Self.key($0) == key }) else { return .duplicate }
        pending.append(text)
        return .staged
    }

    mutating func finish() -> [String] {
        defer { pending.removeAll() }
        return pending
    }

    private static func key(_ text: String) -> String {
        text.filter { !$0.isWhitespace }.trimmingCharacters(in: CharacterSet(charactersIn: "。！!."))
    }
}

/// 火山通话和备用识别共用一次通话开始时的上下文。挂断只提交待确认，不写入待办或日记。
@MainActor
final class VoiceCallWork {
    let context: AskContext
    private var turns = VoiceWorkTurns()
    private var finished = false

    init(context: AskContext) { self.context = context }

    func receive(_ text: String, final: Bool, todos: TodoStore, diary: DiaryStore) -> String? {
        guard !finished else { return nil }
        switch turns.receive(text, final: final) {
        case .forward: return nil
        case .progress:
            return WorkInbox.shared.progress(source: context.workSource, todos: todos, diary: diary)
        case .staged: return "这条已暂存，结束通话后请确认。"
        case .duplicate: return "这条已暂存，不会重复添加。"
        case .cancelled: return "已取消暂存。"
        case .incomplete: return "没听清完整指令，请再说一遍。"
        }
    }

    func finish() {
        guard !finished else { return }
        finished = true
        for text in turns.finish() {
            WorkInbox.shared.offerVoice(text, source: context.workSource, message: nil)
        }
    }
}
