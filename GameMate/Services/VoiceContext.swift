import Foundation

/// 实时语音里已经完成的一轮对话。
struct VoiceTurn: Sendable, Equatable {
    let user: String
    let assistant: String
}

/// 把最近几轮语音对话交给本地工具链，解决「把刚才说的记下来」指代不到的问题。
struct VoiceContext: Sendable {
    let turns: [VoiceTurn]
    let lastAssistantReply: String

    static let empty = VoiceContext(turns: [], lastAssistantReply: "")

    var promptText: String {
        turns.map { turn in
            "用户：\(turn.user)\n鲸：\(turn.assistant)"
        }
        .joined(separator: "\n")
    }
}

/// 建立火山实时语音会话时注入的上下文：
/// 只放事实（Live Context、记忆画像、最近话题），不注入性格与话术约束。
enum VoiceLiveContext {
    static func build(
        liveSnapshot: String,
        memory: String,
        recentTopics: [String],
        maxSnapshotLines: Int = 8
    ) -> String {
        var blocks: [String] = []

        let snapshot = liveSnapshot
            .split(separator: "\n")
            .prefix(max(0, maxSnapshotLines))
            .map(String.init)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !snapshot.isEmpty {
            blocks.append("【此刻的实时上下文】\n" + snapshot)
        }

        let trimmedMemory = memory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedMemory.isEmpty {
            blocks.append("【关于用户的记忆画像】\n" + trimmedMemory)
        }

        let topics = recentTopics
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !topics.isEmpty {
            blocks.append("【最近文字里聊过】\n" + topics.joined(separator: "；"))
        }

        guard !blocks.isEmpty else { return "" }
        return "下面是你已经知道的真实情况，不要逐条念，也不要编造：\n"
            + blocks.joined(separator: "\n\n")
    }
}