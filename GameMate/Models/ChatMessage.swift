import Foundation

/// 消息里的一段内容。卡片和文字一样随消息落盘，重启后还在，
/// 不再靠界面去读全局的「这一轮出现过什么」。
enum ChatMessagePart: Hashable {
    case text(String)
    /// 这一轮做过什么：「定位到…· 搜索了 3 个来源」
    case trace(String)
    case cards([ChatCard])
    case places([ChatPlace])
    case sources([ChatSource])
}

extension ChatMessagePart: Codable {
    private enum CodingKeys: String, CodingKey {
        case type, text, trace, cards, places, sources
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .type) {
        case "text":
            self = .text(try container.decode(String.self, forKey: .text))
        case "trace":
            self = .trace(try container.decode(String.self, forKey: .trace))
        case "cards":
            self = .cards(try container.decode([ChatCard].self, forKey: .cards))
        case "places":
            self = .places(try container.decode([ChatPlace].self, forKey: .places))
        case "sources":
            self = .sources(try container.decode([ChatSource].self, forKey: .sources))
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type,
                in: container,
                debugDescription: "未知的消息片段"
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .text(let text):
            try container.encode("text", forKey: .type)
            try container.encode(text, forKey: .text)
        case .trace(let trace):
            try container.encode("trace", forKey: .type)
            try container.encode(trace, forKey: .trace)
        case .cards(let cards):
            try container.encode("cards", forKey: .type)
            try container.encode(cards, forKey: .cards)
        case .places(let places):
            try container.encode("places", forKey: .type)
            try container.encode(places, forKey: .places)
        case .sources(let sources):
            try container.encode("sources", forKey: .type)
            try container.encode(sources, forKey: .sources)
        }
    }
}

/// 解不开的元素就跳过：一条坏片段不该让整段历史消失
private struct Lenient<Wrapped: Decodable>: Decodable {
    let value: Wrapped?

    init(from decoder: Decoder) throws {
        value = try? Wrapped(from: decoder)
    }
}

struct ChatMessage: Identifiable, Codable {
    enum Role: String, Codable {
        case user
        case assistant
    }

    let id: UUID
    let role: Role
    let parts: [ChatMessagePart]
    let date: Date
    /// 本次回答调用的每个工具的过程记录（旧会话里没有这个键）
    let toolTraces: [ChatToolTrace]?
    /// 外部 / GitHub 查证来源，带域名与摘要，点开可直接核验
    let sourceLinks: [ChatSourceLink]?
    /// 底层模型返回的 `reasoning_content` 思考流，独立于正文保存，绝不混进气泡正文
    let reasoningContent: String?
    /// 思考流耗时（秒）：折叠块上显示「思考过程 · 3.2s」，重开 App 也还在
    let reasoningSeconds: Double?
    /// 用户这一条带的附件元数据（原件在 `Application Support/chat_attachments/`）
    let attachments: [ChatAttachment]?
    /// 流式被网络 / 后台超时打断：已收到的正文一字不清，气泡底部出「继续生成」
    let isInterrupted: Bool?
    /// 这条回答由哪个模型生成（`DeepSeek` / `GLM-4-Flash`），换模型重答后原地更新
    let modelLabel: String?
    var workSource: WorkSource? = nil
    var isWorkReceipt: Bool { workSource?.receiptID != nil || workSource?.localProgress == true }

    /// 过程卡的工具栏视图：没有记录时给空数组，界面少一层判空
    var toolTraceList: [ChatToolTrace] { toolTraces ?? [] }

    /// 可点击来源列表
    var sourceLinkList: [ChatSourceLink] { sourceLinks ?? [] }

    /// 附件列表：老会话没有这个键，给空数组
    var attachmentList: [ChatAttachment] { attachments ?? [] }

    /// 有没有可折叠的过程内容（工具/来源/思考流任一）
    var hasProcessDetail: Bool {
        !toolTraceList.isEmpty || !sourceLinkList.isEmpty || !(reasoningContent ?? "").isEmpty
    }

    /// 纯文字部分，喂模型历史、导出、分享都用它
    var text: String {
        parts.reduce(into: "") { result, part in
            if case .text(let value) = part { result += value }
        }
    }

    var places: [ChatPlace] {
        parts.reduce(into: []) { result, part in
            if case .places(let value) = part { result += value }
        }
    }

    var cards: [ChatCard] {
        parts.reduce(into: []) { result, part in
            if case .cards(let value) = part { result += value }
        }
    }

    var trace: String? {
        for part in parts {
            if case .trace(let value) = part { return value }
        }
        return nil
    }

    var sources: [ChatSource] {
        parts.reduce(into: []) { result, part in
            if case .sources(let value) = part { result += value }
        }
    }

    init(
        role: Role,
        text: String,
        date: Date = Date(),
        attachments: [ChatAttachment]? = nil,
        modelLabel: String? = nil
    ) {
        self.id = UUID()
        self.role = role
        self.parts = [.text(text)]
        self.date = date
        self.toolTraces = nil
        self.sourceLinks = nil
        self.reasoningContent = nil
        self.reasoningSeconds = nil
        self.attachments = (attachments?.isEmpty ?? true) ? nil : attachments
        self.isInterrupted = nil
        self.modelLabel = ChatMessage.cleanedLabel(modelLabel)
    }

    init(
        id: UUID = UUID(),
        role: Role,
        parts: [ChatMessagePart],
        date: Date = Date(),
        toolTraces: [ChatToolTrace]? = nil,
        sourceLinks: [ChatSourceLink]? = nil,
        reasoningContent: String? = nil,
        reasoningSeconds: Double? = nil,
        attachments: [ChatAttachment]? = nil,
        isInterrupted: Bool? = nil,
        modelLabel: String? = nil,
        workSource: WorkSource? = nil
    ) {
        self.workSource = workSource
        self.id = id
        self.role = role
        self.parts = parts
        self.date = date
        self.toolTraces = (toolTraces?.isEmpty ?? true) ? nil : toolTraces
        self.sourceLinks = (sourceLinks?.isEmpty ?? true) ? nil : sourceLinks
        let reasoning = reasoningContent?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.reasoningContent = (reasoning?.isEmpty ?? true) ? nil : reasoning
        if let seconds = reasoningSeconds, seconds > 0 {
            self.reasoningSeconds = seconds
        } else {
            self.reasoningSeconds = nil
        }
        self.attachments = (attachments?.isEmpty ?? true) ? nil : attachments
        // 只有「真被打断」才落 true；恢复完成 / 手动停止一律存 nil，
        // 旧会话没有这个键读出来也是 nil。
        self.isInterrupted = (isInterrupted == true) ? true : nil
        self.modelLabel = ChatMessage.cleanedLabel(modelLabel)
    }

    /// 空白模型名归一成 nil，界面上少一层判空
    static func cleanedLabel(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 断流后续答 / 改写正文时保持同一条气泡（id、时间、附件、过程卡都不换）
    func replacingText(
        _ text: String,
        isInterrupted flag: Bool?,
        modelLabel newLabel: String? = nil
    ) -> ChatMessage {
        var next = parts
        if let index = next.firstIndex(where: { part in
            if case .text = part { return true }
            return false
        }) {
            next[index] = .text(text)
        } else {
            next.insert(.text(text), at: 0)
        }
        return ChatMessage(
            id: id,
            role: role,
            parts: next,
            date: date,
            toolTraces: toolTraces,
            sourceLinks: sourceLinks,
            reasoningContent: reasoningContent,
            reasoningSeconds: reasoningSeconds,
            attachments: attachments,
            isInterrupted: flag,
            modelLabel: newLabel ?? modelLabel,
            workSource: workSource
        )
    }

    /// 换模型重答：正文整段换成新回答，旧模型留下的过程卡、来源、卡片与思考流
    /// 一并清掉，只保留 id、时间、附件等身份信息，避免新回答骑在旧模型的痕迹上。
    func replacedByRegeneration(_ text: String, modelLabel: String?) -> ChatMessage {
        ChatMessage(
            id: id,
            role: role,
            parts: [.text(text)],
            date: date,
            toolTraces: nil,
            sourceLinks: nil,
            reasoningContent: nil,
            reasoningSeconds: nil,
            attachments: attachments,
            isInterrupted: nil,
            modelLabel: modelLabel,
            workSource: workSource
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, role, parts, text, date, workSource
        case toolTraces
        /// 落盘键名是 `sources`；属性叫 link 版，避免和 parts 里那组 `ChatSource` 撞名
        case sources
        case reasoningContent
        case reasoningSeconds
        case attachments
        case isInterrupted
        case modelLabel
    }

    /// 老版本只存了 text，读到时包成一段纯文字，不丢历史。
    /// 过程记录是后加的：一律 `decodeIfPresent`，旧会话读出来就是 nil。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        workSource = try? container.decode(WorkSource.self, forKey: .workSource)
        role = try container.decode(Role.self, forKey: .role)
        date = try container.decode(Date.self, forKey: .date)

        if let raw = try container.decodeIfPresent([Lenient<ChatMessagePart>].self, forKey: .parts) {
            self.parts = raw.compactMap(\.value)
        } else {
            let text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
            self.parts = [.text(text)]
        }

        toolTraces = try container.decodeIfPresent([ChatToolTrace].self, forKey: .toolTraces)
        sourceLinks = try container.decodeIfPresent([ChatSourceLink].self, forKey: .sources)
        reasoningContent = try container.decodeIfPresent(String.self, forKey: .reasoningContent)
        reasoningSeconds = try container.decodeIfPresent(Double.self, forKey: .reasoningSeconds)
        // 附件后加：一条坏元数据只丢那一条，不拖垮整段历史
        if let decoded = try? container.decodeIfPresent(
            [Lenient<ChatAttachment>].self,
            forKey: .attachments
        ) {
            let list = decoded.compactMap(\.value)
            attachments = list.isEmpty ? nil : list
        } else {
            attachments = nil
        }
        var wasInterrupted = false
        if let decoded = try? container.decodeIfPresent(Bool.self, forKey: .isInterrupted) {
            wasInterrupted = decoded
        }
        isInterrupted = wasInterrupted ? true : nil
        if let decoded = try? container.decodeIfPresent(String.self, forKey: .modelLabel) {
            modelLabel = ChatMessage.cleanedLabel(decoded)
        } else {
            modelLabel = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encodeIfPresent(workSource, forKey: .workSource)
        try container.encode(role, forKey: .role)
        try container.encode(parts, forKey: .parts)
        try container.encode(date, forKey: .date)
        try container.encodeIfPresent(toolTraces, forKey: .toolTraces)
        try container.encodeIfPresent(sourceLinks, forKey: .sources)
        try container.encodeIfPresent(reasoningContent, forKey: .reasoningContent)
        try container.encodeIfPresent(reasoningSeconds, forKey: .reasoningSeconds)
        try container.encodeIfPresent(attachments, forKey: .attachments)
        try container.encodeIfPresent(isInterrupted, forKey: .isInterrupted)
        try container.encodeIfPresent(modelLabel, forKey: .modelLabel)
    }
}
