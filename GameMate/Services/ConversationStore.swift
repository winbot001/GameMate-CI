import Foundation
import Observation

struct ConversationMeta: Codable, Identifiable, Hashable {
    var id: UUID
    var title: String
    var preview: String
    var createdAt: Date
    var updatedAt: Date
    /// 手工新建的事项也能找回上次对话，旧会话没有此字段。
    var workTopicID: UUID?

    // MARK: - 长对话自动压缩（Phase 2）
    //
    // 会话对象上落一份结构化前情摘要；老会话文件里没有这几个键，
    // 一律 `decodeIfPresent` 读成 nil / 0，绝不因为升级丢历史。

    /// 早期对话压成的结构化「前情摘要」
    var compactedSummary: String?
    /// 摘要压到了哪一条消息（再压缩从这里之后继续）
    var compactedThroughMessageId: UUID?
    /// 被压进摘要的消息条数，顶部折叠条上显示「已整理早期 N 条对话摘要」
    var compactedMessageCount: Int

    init(
        id: UUID,
        title: String,
        preview: String,
        createdAt: Date,
        updatedAt: Date,
        compactedSummary: String? = nil,
        compactedThroughMessageId: UUID? = nil,
        compactedMessageCount: Int = 0
    ) {
        self.id = id
        self.title = title
        self.preview = preview
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.compactedSummary = compactedSummary
        self.compactedThroughMessageId = compactedThroughMessageId
        self.compactedMessageCount = compactedMessageCount
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, preview, createdAt, updatedAt, workTopicID
        case compactedSummary
        case compactedThroughMessageId
        case compactedMessageCount
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        workTopicID = try? container.decodeIfPresent(UUID.self, forKey: .workTopicID)
        if let value = try? container.decodeIfPresent(UUID.self, forKey: .id) {
            id = value
        } else {
            id = UUID()
        }
        if let value = try? container.decodeIfPresent(String.self, forKey: .title) {
            title = value
        } else {
            title = ""
        }
        if let value = try? container.decodeIfPresent(String.self, forKey: .preview) {
            preview = value
        } else {
            preview = ""
        }
        if let value = try? container.decodeIfPresent(Date.self, forKey: .createdAt) {
            createdAt = value
        } else {
            createdAt = Date()
        }
        if let value = try? container.decodeIfPresent(Date.self, forKey: .updatedAt) {
            updatedAt = value
        } else {
            updatedAt = createdAt
        }

        // 后加的压缩字段：老会话文件里根本没有这几个键
        var summary: String?
        if let value = try? container.decodeIfPresent(String.self, forKey: .compactedSummary) {
            summary = ConversationMeta.cleaned(value)
        }
        var through: UUID?
        if let value = try? container.decodeIfPresent(UUID.self, forKey: .compactedThroughMessageId) {
            through = value
        }
        var count = 0
        if let value = try? container.decodeIfPresent(Int.self, forKey: .compactedMessageCount) {
            count = value
        }

        compactedSummary = summary
        if summary == nil {
            // 摘要没了就没有「压到哪」，避免出现一条空折叠条
            compactedThroughMessageId = nil
            compactedMessageCount = 0
        } else {
            compactedThroughMessageId = through
            compactedMessageCount = max(0, count)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(preview, forKey: .preview)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encodeIfPresent(workTopicID, forKey: .workTopicID)
        try container.encodeIfPresent(compactedSummary, forKey: .compactedSummary)
        try container.encodeIfPresent(compactedThroughMessageId, forKey: .compactedThroughMessageId)
        try container.encode(compactedMessageCount, forKey: .compactedMessageCount)
    }

    /// 有没有可展开的前情摘要
    var hasCompaction: Bool { compactedSummary != nil }

    static func cleaned(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// 会话上那份摘要的快照，界面与请求拼装都读它
struct ConversationCompaction: Equatable {
    let summary: String
    let through: UUID?
    let messageCount: Int
}

/// 多条对话：索引存标题和摘要，正文各自一个文件。
/// 老的单文件 assistant_chat.json 在第一次启动时搬成第一条对话。
@MainActor
@Observable
final class ConversationStore {
    static let shared = ConversationStore()

    private(set) var metas: [ConversationMeta] = []
    private(set) var currentID: UUID?

    private let root: URL
    /// 删除会话 / 消息后清理孤儿附件；单测可注入临时目录的 store。
    private let attachmentStore: ChatAttachmentStore
    private static let currentKey = "gm.conversations.currentID"
    /// 串行写队列：保证同一段对话的落盘顺序，同时不阻塞主线程
    private let writeQueue = DispatchQueue(label: "gm.conversation.write", qos: .utility)
    /// 最近读/写过的消息留在内存里，避免刚存完立刻切换会话时读到旧文件
    private var messageCache: [UUID: [ChatMessage]] = [:]

    // 草稿跟着会话走。附件原件在发送前也需要参与孤儿清理的保留集合。
    @ObservationIgnored private var drafts: [UUID: ChatDraft] = [:]

    func draft(for id: UUID) -> ChatDraft {
        if let draft = drafts[id] { return draft }
        let draft = ChatDraft()
        drafts[id] = draft
        return draft
    }

    init(root: URL? = nil, attachmentStore: ChatAttachmentStore = .shared) {
        let base = root
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.root = base.appendingPathComponent("conversations", isDirectory: true)
        self.attachmentStore = attachmentStore
        try? FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
        loadIndex()
        migrateLegacyIfNeeded()
        if let raw = UserDefaults.standard.string(forKey: Self.currentKey),
           let saved = UUID(uuidString: raw),
           metas.contains(where: { $0.id == saved }) {
            currentID = saved
        } else if currentID == nil {
            currentID = metas.first?.id
        }
    }

    var current: ConversationMeta? {
        metas.first { $0.id == currentID }
    }

    // MARK: - 读取

    func messages(for id: UUID) -> [ChatMessage] {
        guard metas.contains(where: { $0.id == id }) else { return [] }
        if let cached = messageCache[id] {
            return cached
        }
        guard let data = try? Data(contentsOf: fileURL(id)),
              let list = try? JSONDecoder().decode([ChatMessage].self, from: data) else {
            return []
        }
        cacheMessages(list, for: id)
        return list
    }

    /// 当前会话（含内存里尚未落盘的）引用到的附件相对路径。
    /// 备份恢复后清理孤儿附件时用，避免把刚恢复的附件删掉。
    func referencedAttachmentPaths() -> Set<String> {
        var paths: Set<String> = []
        for meta in metas {
            for message in messages(for: meta.id) {
                for attachment in message.attachmentList where !attachment.relativePath.isEmpty {
                    paths.insert(attachment.relativePath)
                }
            }
        }
        return paths
    }

    // MARK: - 写入

    @discardableResult
    func newConversation(workTopic: WorkTopic? = nil) -> UUID {
        var meta = ConversationMeta(
            id: UUID(),
            title: workTopic?.title ?? "新对话",
            preview: "",
            createdAt: Date(),
            updatedAt: Date()
        )
        meta.workTopicID = workTopic?.id
        metas.insert(meta, at: 0)
        currentID = meta.id
        rememberCurrent()
        saveIndex()
        return meta.id
    }

    /// 每次回答结束存一次；最近用过的排到最前面
    func save(_ messages: [ChatMessage], into id: UUID) {
        guard let index = metas.firstIndex(where: { $0.id == id }) else { return }

        let trimmed = Array(messages.suffix(100))
        cacheMessages(trimmed, for: id)
        let url = fileURL(id)
        writeQueue.async {
            do {
                let data = try JSONEncoder().encode(trimmed)
                try data.write(to: url, options: .atomic)
            } catch {
                let message = error.localizedDescription
                Task { @MainActor in
                    AppLog.error("对话保存失败：\(message)")
                }
            }
        }

        var meta = metas[index]
        if let topic = trimmed.last(where: { $0.workSource?.topic != nil })?.workSource?.topic {
            meta.workTopicID = topic.id
        }
        // 标题取用户的第一句话；只有主动消息时用那句兜底，别一直叫「新对话」
        if let titleSource = trimmed.first(where: { $0.role == .user }) ?? trimmed.first {
            meta.title = Self.shortTitle(titleSource.text)
        }
        if let last = trimmed.last {
            meta.preview = Self.shortPreview(last.text)
        }
        meta.updatedAt = Date()

        metas.remove(at: index)
        metas.insert(meta, at: 0)
        saveIndex()
    }

    func select(_ id: UUID) {
        guard metas.contains(where: { $0.id == id }) else { return }
        currentID = id
        rememberCurrent()
    }

    func delete(_ id: UUID) {
        messageCache[id] = nil
        drafts[id] = nil
        let url = fileURL(id)
        writeQueue.async {
            try? FileManager.default.removeItem(at: url)
        }
        metas.removeAll { $0.id == id }
        if currentID == id {
            currentID = metas.first?.id
            rememberCurrent()
        }
        saveIndex()
        // 会话没了，它的附件也没人引用了：删完再按「当前所有会话的引用集合」清一遍。
        pruneOrphanAttachments()
    }

    /// 删除消息 / 会话后调用：只保留仍被任意对话引用的附件文件。
    /// 读的是内存缓存（`save` 会同步更新），所以刚删完还没落盘的会话也算数。
    func pruneOrphanAttachments(keeping extra: Set<String> = []) {
        guard !drafts.values.contains(where: { $0.attachments.isProcessing }) else { return }
        var paths = referencedAttachmentPaths().union(extra)
        for draft in drafts.values {
            paths.formUnion(draft.attachments.items.map { $0.attachment.relativePath })
        }
        attachmentStore.pruneOrphans(keeping: paths)
    }

    /// 从备份恢复：只追加本地没有的会话，不覆盖现有对话
    @discardableResult
    func importBackup(metas incomingMetas: [ConversationMeta], messages incomingMessages: [UUID: [ChatMessage]]) -> Int {
        let existingIDs = Set(metas.map(\.id))
        var added = 0

        for (id, list) in incomingMessages where !existingIDs.contains(id) {
            let trimmed = Array(list.suffix(100))
            guard !trimmed.isEmpty else { continue }

            let url = fileURL(id)
            writeQueue.async {
                if let data = try? JSONEncoder().encode(trimmed) {
                    try? data.write(to: url, options: .atomic)
                }
            }
            cacheMessages(trimmed, for: id)

            let source = incomingMetas.first { $0.id == id }
            let firstText = trimmed.first(where: { $0.role == .user })?.text ?? trimmed.first?.text ?? ""
            let lastText = trimmed.last?.text ?? ""
            let title = source?.title.isEmpty == false ? (source?.title ?? "") : firstText
            let preview = source?.preview.isEmpty == false ? (source?.preview ?? "") : lastText

            metas.append(ConversationMeta(
                id: id,
                title: Self.shortTitle(title),
                preview: Self.shortPreview(preview),
                createdAt: source?.createdAt ?? trimmed.first?.date ?? Date(),
                updatedAt: source?.updatedAt ?? trimmed.last?.date ?? Date()
            ))
            added += 1
        }

        guard added > 0 else { return 0 }
        metas.sort { $0.updatedAt > $1.updatedAt }
        if currentID == nil {
            currentID = metas.first?.id
            rememberCurrent()
        }
        saveIndex()
        return added
    }

    func rename(_ id: UUID, to title: String) {
        guard let index = metas.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        metas[index].title = trimmed
        saveIndex()
    }

    // MARK: - 长对话自动压缩

    /// 这条会话上的前情摘要；没有就是 nil，界面上不出折叠条
    func compaction(for id: UUID) -> ConversationCompaction? {
        guard let meta = metas.first(where: { $0.id == id }),
              let summary = meta.compactedSummary else {
            return nil
        }
        return ConversationCompaction(
            summary: summary,
            through: meta.compactedThroughMessageId,
            messageCount: meta.compactedMessageCount
        )
    }

    /// 压缩成功：摘要与「压到哪一条」一起落盘
    func saveCompaction(_ summary: String, through: UUID?, messageCount: Int, for id: UUID) {
        guard let index = metas.firstIndex(where: { $0.id == id }),
              let cleaned = ConversationMeta.cleaned(summary) else {
            return
        }
        metas[index].compactedSummary = cleaned
        metas[index].compactedThroughMessageId = through
        metas[index].compactedMessageCount = max(0, messageCount)
        saveIndex()
    }

    /// 顶部折叠条的「一键重置」：清掉摘要，下次再长起来会重新整理
    func resetCompaction(for id: UUID) {
        guard let index = metas.firstIndex(where: { $0.id == id }) else { return }
        metas[index].compactedSummary = nil
        metas[index].compactedThroughMessageId = nil
        metas[index].compactedMessageCount = 0
        saveIndex()
    }

    // MARK: - 内部

    private func cacheMessages(_ messages: [ChatMessage], for id: UUID) {
        if messageCache.count > 12 {
            messageCache.removeAll()
        }
        messageCache[id] = messages
    }

    private func fileURL(_ id: UUID) -> URL {
        root.appendingPathComponent("\(id.uuidString).json")
    }

    private var indexURL: URL {
        root.appendingPathComponent("index.json")
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode([ConversationMeta].self, from: data) else {
            return
        }
        metas = list
    }

    private func rememberCurrent() {
        UserDefaults.standard.set(currentID?.uuidString, forKey: Self.currentKey)
    }

    private func saveIndex() {
        do {
            let data = try JSONEncoder().encode(metas)
            try data.write(to: indexURL, options: .atomic)
        } catch {
            AppLog.error("对话索引保存失败：\(error.localizedDescription)")
        }
    }

    /// 老版本只有一个 assistant_chat.json，搬成第一条对话再删掉
    private func migrateLegacyIfNeeded() {
        guard metas.isEmpty else { return }

        let legacy = root
            .deletingLastPathComponent()
            .appendingPathComponent("assistant_chat.json")
        guard let data = try? Data(contentsOf: legacy),
              let messages = try? JSONDecoder().decode([ChatMessage].self, from: data),
              !messages.isEmpty else {
            return
        }

        let id = newConversation()
        save(messages, into: id)
        try? FileManager.default.removeItem(at: legacy)
    }

    private static func shortTitle(_ text: String) -> String {
        let line = text
            .components(separatedBy: .newlines)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }?
            .trimmingCharacters(in: .whitespaces) ?? ""
        if line.isEmpty { return "新对话" }
        return line.count > 18 ? String(line.prefix(18)) : line
    }

    private static func shortPreview(_ text: String) -> String {
        let line = text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
        return line.count > 40 ? String(line.prefix(40)) + "…" : line
    }
}
