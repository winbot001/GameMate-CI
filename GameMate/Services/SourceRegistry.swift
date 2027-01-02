import Foundation

struct ChatSource: Identifiable, Hashable, Codable {
    let title: String
    let url: URL
    /// 搜索结果里的摘要：过程卡展开后用它说明「为什么引用这一条」
    var snippet: String?
    /// 站点名，展示时比整条 URL 好看
    var domain: String?

    var id: String { url.absoluteString }

    init(title: String, url: URL, snippet: String? = nil, domain: String? = nil) {
        self.title = title
        self.url = url
        self.snippet = snippet
        self.domain = domain
    }

    private enum CodingKeys: String, CodingKey {
        case title, url, snippet, domain
    }

    /// 旧会话里只有 title/url，新增字段缺了也要能读
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? container.decode(String.self, forKey: .title)) ?? ""
        url = (try? container.decode(URL.self, forKey: .url)) ?? URL(string: "https://example.com")!
        snippet = try? container.decode(String.self, forKey: .snippet)
        domain = try? container.decode(String.self, forKey: .domain)
    }
}

/// 这一轮回答用到的网页来源，工具里登记、界面上展示
@MainActor
enum SourceRegistry {
    private(set) static var items: [ChatSource] = []

    static func reset() {
        items = []
    }

    static func add(title: String, url: URL, snippet: String? = nil) {
        let cleanedSnippet = snippet?.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = url.host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
        let name = title.isEmpty ? (host ?? url.absoluteString) : title

        if let index = items.firstIndex(where: { $0.url == url }) {
            // 同一条来源被多个工具命中时，把更长的摘要补给已有条目
            if let cleanedSnippet, !cleanedSnippet.isEmpty,
               (items[index].snippet ?? "").count < cleanedSnippet.count {
                items[index].snippet = cleanedSnippet
            }
            return
        }

        items.append(ChatSource(
            title: name,
            url: url,
            snippet: cleanedSnippet?.isEmpty == false ? cleanedSnippet : nil,
            domain: host
        ))
    }

    /// 落盘用的可点击来源列表
    static var sourceLinks: [ChatSourceLink] {
        items.map { source in
            ChatSourceLink(
                title: source.title,
                url: source.url.absoluteString,
                domain: source.domain,
                snippet: source.snippet ?? ""
            )
        }
    }
}