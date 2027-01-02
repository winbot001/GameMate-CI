import Foundation

/// 事项是记录间的共同身份。名称是创建时的展示名，不能用它推断两个事项相同。
struct WorkTopic: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
}

struct WorkMessageRef: Codable, Hashable, Identifiable {
    var conversationID: UUID
    var messageID: UUID
    var id: UUID { messageID }
}

/// 只记录用户当时打开的公开链接和标题，不把日记正文送入模型。
struct WorkSource: Codable, Hashable {
    var topic: WorkTopic?
    var title: String?
    var url: URL?
    var receiptID: UUID?
    var documentID: String?
    /// 内置文章的稳定编号，不依赖用户可能重名的标题。
    var storyID: Int?
    var localProgress: Bool?

    init(topic: WorkTopic? = nil, title: String? = nil, url: URL? = nil, receiptID: UUID? = nil, documentID: String? = nil, storyID: Int? = nil) {
        self.storyID = storyID
        self.documentID = documentID
        self.receiptID = receiptID
        self.topic = topic
        self.title = title
        if let url, ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
           url.host != nil, url.user == nil, url.password == nil {
            self.url = url
        }
    }

    private enum CodingKeys: String, CodingKey { case topic, title, url, receiptID, documentID, storyID, localProgress }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        self.init(topic: try box.decodeIfPresent(WorkTopic.self, forKey: .topic),
                  title: try box.decodeIfPresent(String.self, forKey: .title),
                  url: try box.decodeIfPresent(URL.self, forKey: .url),
                  receiptID: try box.decodeIfPresent(UUID.self, forKey: .receiptID),
                  documentID: try box.decodeIfPresent(String.self, forKey: .documentID))
        storyID = try box.decodeIfPresent(Int.self, forKey: .storyID)
        localProgress = try box.decodeIfPresent(Bool.self, forKey: .localProgress)
    }

    var isEmpty: Bool { topic == nil && url == nil && title == nil && documentID == nil && storyID == nil }
}

struct WorkLink: Codable, Hashable {
    /// 解除事项归属时仍可保留原始消息和资料引用。
    var topic: WorkTopic?
    var source: WorkSource?
    var message: WorkMessageRef?
    /// 用户修改记录或重复待办滚动后失效，防止旧的整组撤销误删新编辑。
    var batchID: UUID?

    /// 普通提问只在工具实际写入时落下来源。同一轮创建的多条记录共用同一标识。
    static func forTurn(reference: WorkMessageRef, source: WorkSource?, groups: [WorkGroup], fallback: String) -> WorkLink {
        let title = source?.title ?? source?.url?.host ?? fallback
        let topic = WorkGroup.suggested(in: groups, source: source, message: reference)
            ?? WorkTopic(title: title.isEmpty ? "问鲸安排" : String(title.prefix(36)))
        return WorkLink(topic: topic, source: source, message: reference)
    }

    /// 用户明确选中的事项限定工具的读取和改写范围。新建记录的建议归属不能限制全局查询。
    static func scoped<T>(_ records: [T], to source: WorkSource?, link: KeyPath<T, WorkLink?>) -> [T] {
        guard let id = source?.topic?.id else { return records }
        return records.filter { $0[keyPath: link]?.topic?.id == id }
    }
}

/// 纯投影，不再维护第二份清单、摘要计数或关联数据库。
struct WorkGroup: Identifiable {
    let topic: WorkTopic
    var tasks = [TodoItem]()
    var entries = [DiaryEntry]()
    var id: UUID { topic.id }
    var remaining: [TodoItem] {
        tasks.filter { !$0.isDone }.sorted {
            ($0.dueDate ?? .distantFuture, $0.createdAt) < ($1.dueDate ?? .distantFuture, $1.createdAt)
        }
    }
    var updated: Date {
        max(tasks.map { $0.completedAt ?? $0.createdAt }.max() ?? .distantPast,
            entries.map(\.date).max() ?? .distantPast)
    }
    var links: [WorkLink] { tasks.compactMap(\.workLink) + entries.compactMap(\.workLink) }
    var messages: [WorkMessageRef] {
        var seen = Set<WorkMessageRef>()
        return links.compactMap(\.message).filter { seen.insert($0).inserted }
    }
    var documents: [WorkSource] {
        var seen = Set<String>()
        return links.compactMap(\.source).filter { source in
            guard let documentID = source.documentID else { return false }
            return seen.insert(documentID).inserted
        }
    }
    var sources: [WorkSource] {
        var seen = Set<URL>()
        return links.compactMap(\.source).filter { source in
            guard let url = source.url else { return false }
            return seen.insert(url).inserted
        }
    }

    static func collect(tasks: [TodoItem], entries: [DiaryEntry]) -> [WorkGroup] {
        var groups: [UUID: WorkGroup] = [:]
        for task in tasks {
            guard let topic = task.workLink?.topic else { continue }
            groups[topic.id, default: WorkGroup(topic: topic)].tasks.append(task)
        }
        for entry in entries.sorted(by: { $0.date > $1.date }) {
            guard let topic = entry.workLink?.topic else { continue }
            groups[topic.id, default: WorkGroup(topic: topic)].entries.append(entry)
        }
        return groups.values.sorted {
            if $0.remaining.isEmpty != $1.remaining.isEmpty { return !$0.remaining.isEmpty }
            if $0.updated != $1.updated { return $0.updated > $1.updated }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    static func suggested(in groups: [WorkGroup], source: WorkSource?, message: WorkMessageRef?) -> WorkTopic? {
        if let topic = source?.topic { return topic }
        if let message, let match = groups.first(where: { $0.messages.contains(message) }) {
            return match.topic
        }
        if let id = source?.documentID {
            let linked = groups.filter { $0.documents.contains(where: { $0.documentID == id }) }
            if linked.count == 1 { return linked.first?.topic }
            if linked.count > 1 { return nil }
        }
        if let storyID = source?.storyID {
            let matches = groups.filter { $0.links.contains(where: { $0.source?.storyID == storyID }) }
            return matches.count == 1 ? matches.first?.topic : nil
        }
        if let url = source?.url {
            let matches = groups.filter { $0.sources.contains(where: { $0.url == url }) }
            if matches.count == 1 { return matches.first?.topic }
        }
        return nil
    }
}
