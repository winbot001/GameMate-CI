import Foundation
import Observation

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

    // 口述结束时确定相对日期，跨午夜挂断也保留原先的「明天」。
    private var pending: [(key: String, intent: WorkIntent)] = []

    mutating func receive(_ raw: String, final: Bool, now: Date = Date(), calendar: Calendar = .current) -> Outcome {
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
        guard let intent = WorkIntentParser.command(text, now: now, calendar: calendar) else { return .forward }
        guard final else { return .incomplete }
        guard !pending.contains(where: { $0.key == key && $0.intent.due == intent.due }) else { return .duplicate }
        pending.append((key, intent))
        return .staged
    }

    mutating func finish() -> [WorkIntent] {
        defer { pending.removeAll() }
        return pending.map { $0.intent }
    }

    private static func key(_ text: String) -> String {
        text.filter { !$0.isWhitespace }.trimmingCharacters(in: CharacterSet(charactersIn: "。！!."))
    }
}

/// 火山通话和备用识别共用一次通话开始时的上下文。挂断只提交待确认，不写入待办或日记。
@MainActor
@Observable
final class VoiceCallWork {
    let id = UUID()
    let startedAt = Date()
    var isMinimized = false
    var showCaptions = true
    var lines: [VoiceCallRecord.Line] = []
    var title: String { context.workTopic?.title ?? context.itemTitle ?? "实时对话" }
    let context: AskContext
    private var turns = VoiceWorkTurns()
    private var finished = false

    init(context: AskContext) { self.context = context }

    func receive(_ text: String, final: Bool, todos: TodoStore, diary: DiaryStore) -> String? {
        guard !finished else { return nil }
        if final, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append(VoiceCallRecord.Line(question: text))
        }
        switch turns.receive(text, final: final) {
        case .forward: return nil
        case .progress:
            return WorkInbox.shared.progress(text, source: context.workSource, todos: todos, diary: diary)
        case .staged: return "这条已暂存，结束通话后请确认。"
        case .duplicate: return "这条已暂存，不会重复添加。"
        case .cancelled: return "已取消暂存。"
        case .incomplete: return "没听清完整指令，请再说一遍。"
        }
    }

    func answer(_ value: String) {
        guard !finished, !lines.isEmpty, !value.isEmpty else { return }
        lines[lines.count - 1].reply = value
    }

    func finish() {
        guard !finished else { return }
        finished = true
        let inbox = WorkInbox.shared
        var drafts: [UUID] = []
        for intent in turns.finish() {
            inbox.offerVoice(intent, source: context.workSource, message: nil)
            let draft = WorkDraft(intent: intent, source: context.workSource, reference: nil, voice: true)
            if let match = inbox.pending.first(where: {
                $0.fromVoice && $0.source == draft.source && $0.tasks == draft.tasks &&
                    $0.journal == draft.journal && $0.due == draft.due
            }), !drafts.contains(match.id) { drafts.append(match.id) }
        }
        let log = VoiceCallRecord(id: id, title: title, startedAt: startedAt,
                                  endedAt: Date(), turns: lines, source: context.workSource, drafts: drafts)
        if !lines.isEmpty || !drafts.isEmpty { VoiceCallArchive.shared.save(log) }
        let router = AppRouter.shared
        guard router.voiceSession?.id == id else { return }
        router.finishCall()
        router.voiceReport = log
    }
}

struct VoiceCallRecord: Codable, Identifiable {
    struct Line: Codable, Identifiable {
        var id = UUID()
        var question: String
        var reply = ""
    }
    let id: UUID
    var title: String
    let startedAt: Date
    let endedAt: Date
    var turns: [Line]
    var source: WorkSource?
    var drafts: [UUID]

    var topic: WorkTopic? { source?.topic }
    var duration: TimeInterval { max(0, endedAt.timeIntervalSince(startedAt)) }
    var summary: String {
        let useful = turns.last { !$0.reply.isEmpty && !$0.reply.contains("暂存") && !$0.reply.contains("请再说一遍") }
        return useful?.reply ?? turns.last?.question ?? "本次没有识别到完整的对话。"
    }

    static func clock(_ elapsed: TimeInterval) -> String {
        let total = max(0, Int(elapsed))
        if total >= 3600 { return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60) }
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

/// 只保存通话文字，不保存音频。删除记录不连带删除已确认的待办和日记。
@MainActor
@Observable
final class VoiceCallArchive {
    static let shared = VoiceCallArchive()
    private let file: URL
    private(set) var records: [VoiceCallRecord] = []
    private(set) var issue: String?
    private var unavailable = false

    init(file: URL? = nil) {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.file = file ?? root.appendingPathComponent("voice-history-v1.json")
        guard FileManager.default.fileExists(atPath: self.file.path) else { return }
        do { records = try JSONDecoder().decode([VoiceCallRecord].self, from: Data(contentsOf: self.file)) }
        catch {
            unavailable = true
            issue = "无法读取通话记录，已保留原文件。"
        }
    }

    func save(_ log: VoiceCallRecord) {
        var updated = records
        if let i = updated.firstIndex(where: { $0.id == log.id }) { updated[i] = log }
        else { updated.insert(log, at: 0) }
        write(Array(updated.prefix(50)))
    }

    func delete(_ id: UUID) {
        write(records.filter { $0.id != id })
    }

    private func write(_ next: [VoiceCallRecord]) {
        guard !unavailable else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: file, options: [.atomic, .completeFileProtection])
            records = next
            issue = nil
        } catch { issue = "通话文字未能保存，请检查存储空间。" }
    }
}
