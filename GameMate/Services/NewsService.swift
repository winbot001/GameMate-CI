import Foundation
import Observation

enum NewsError: LocalizedError {
    case badURL
    case badResponse(Int)
    case empty

    var errorDescription: String? {
        switch self {
        case .badURL: return "订阅地址有误"
        case .badResponse(let code): return "数据源返回 \(code)"
        case .empty: return "暂时没有拿到内容"
        }
    }
}

final class RSSParser: NSObject, XMLParserDelegate {
    struct Entry {
        var title: String = ""
        var link: String = ""
        var summary: String = ""
        var date: Date?
        var image: String?
    }

    private var entries: [Entry] = []
    private var current = Entry()
    private var buffer = ""
    private var insideItem = false

    private static let dateFormats: [String] = [
        "EEE, dd MMM yyyy HH:mm:ss Z",
        "EEE, dd MMM yyyy HH:mm:ss zzz",
        "EEE, d MMM yyyy HH:mm:ss Z",
        "yyyy-MM-dd'T'HH:mm:ssZ",
        "yyyy-MM-dd'T'HH:mm:ss.SSSZ",
        "yyyy-MM-dd HH:mm:ss"
    ]

    func parse(data: Data) -> [Entry] {
        entries = []
        current = Entry()
        buffer = ""
        insideItem = false
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldProcessNamespaces = false
        parser.parse()
        return entries
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let name = elementName.lowercased()
        if name == "item" || name == "entry" {
            insideItem = true
            current = Entry()
        }
        buffer = ""

        if name == "link" {
            let rel = attributeDict["rel"]
            if let href = attributeDict["href"], rel == nil || rel == "alternate" {
                if current.link.isEmpty { current.link = href }
            }
        }

        if name == "enclosure", let url = attributeDict["url"] {
            let type = attributeDict["type"] ?? ""
            if type.contains("image") || current.image == nil {
                current.image = url
            }
        }

        if name == "media:content" || name == "media:thumbnail", let url = attributeDict["url"] {
            if current.image == nil { current.image = url }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        buffer += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let text = String(data: CDATABlock, encoding: .utf8) {
            buffer += text
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = elementName.lowercased()
        let text = buffer.trimmingCharacters(in: .whitespacesAndNewlines)

        if name == "item" || name == "entry" {
            if !current.title.isEmpty || !current.link.isEmpty {
                entries.append(current)
            }
            insideItem = false
            buffer = ""
            return
        }

        guard insideItem else { return }

        switch name {
        case "title":
            if current.title.isEmpty { current.title = HTMLText.plain(text) }
        case "link":
            if current.link.isEmpty, !text.isEmpty { current.link = text }
        case "description", "summary", "content:encoded":
            if current.summary.isEmpty {
                let plainText = HTMLText.plain(text)
                if !plainText.isEmpty { current.summary = plainText }
                if current.image == nil, let found = HTMLText.firstImageURL(in: text) {
                    current.image = found.absoluteString
                }
            }
        case "pubdate", "published", "updated", "dc:date":
            if current.date == nil { current.date = Self.parseDate(text) }
        default:
            break
        }

        buffer = ""
    }

    static func parseDate(_ text: String) -> Date? {
        if text.isEmpty { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: text) { return date }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: text) { return date }
        for format in dateFormats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }
}

enum NewsService {
    private static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    // 全部是中文自媒体/游戏媒体，英文源读起来太费劲
    private static let gameFeeds: [(url: String, source: String)] = [
        ("https://www.gcores.com/rss", "机核"),
        ("https://www.yystv.cn/rss/feed", "游研社")
    ]

    static func fetchGameNews(timeout: TimeInterval = 20) async -> [NewsItem] {
        await withTaskGroup(of: [NewsItem].self) { group in
            for feed in gameFeeds {
                group.addTask {
                    (try? await fetchFeed(urlString: feed.url, source: feed.source, timeout: timeout)) ?? []
                }
            }
            var all: [NewsItem] = []
            for await part in group {
                all.append(contentsOf: part)
            }
            return dedupeAndSort(all, limit: 60)
        }
    }

    /// 某个关键词的资讯：Hacker News 搜索，可选再挂一个 RSS 源
    static func fetchTopicNews(
        query: String,
        extraFeed: (url: String, source: String)? = nil,
        timeout: TimeInterval = 20
    ) async throws -> [NewsItem] {
        async let hackerNews = fetchHackerNews(query: query, timeout: timeout)
        let hn = (try? await hackerNews) ?? []

        var items = hn
        if let extraFeed {
            items += (try? await fetchFeed(urlString: extraFeed.url, source: extraFeed.source, timeout: timeout)) ?? []
        }

        let merged = dedupeAndSort(items, limit: 60)
        if merged.isEmpty { throw NewsError.empty }
        return merged
    }

    static func fetchLLMNews(query: String) async throws -> [NewsItem] {
        try await fetchTopicNews(
            query: query,
            extraFeed: ("https://huggingface.co/blog/feed.xml", "Hugging Face")
        )
    }

    static func fetchNvidiaNews() async throws -> [NewsItem] {
        try await fetchTopicNews(query: "Nvidia")
    }

    /// 新浪财经滚动新闻，给股市页用
    static func fetchFinanceNews() async throws -> [NewsItem] {
        try await fetchSinaRoll(lid: 2516, fallbackSource: "新浪财经")
    }

    private static func fetchSinaRoll(lid: Int, fallbackSource: String) async throws -> [NewsItem] {
        guard let url = URL(string: "https://feed.mix.sina.com.cn/api/roll/get?pageid=153&lid=\(lid)&num=30&page=1") else {
            throw NewsError.badURL
        }
        let data = try await HTTP.get(url, timeout: 20)

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = root["result"] as? [String: Any],
              let rows = result["data"] as? [[String: Any]] else {
            throw NewsError.empty
        }

        let items: [NewsItem] = rows.compactMap { row in
            guard let rawTitle = row["title"] as? String else { return nil }
            // 新浪有些标题自带一层引号
            let title = rawTitle.trimmingCharacters(in: CharacterSet(charactersIn: "\" ").union(.whitespacesAndNewlines))
            guard !title.isEmpty else { return nil }

            var date: Date?
            if let stamp = row["intime"] as? String, let seconds = Double(stamp) {
                date = Date(timeIntervalSince1970: seconds)
            } else if let stamp = row["ctime"] as? String, let seconds = Double(stamp) {
                date = Date(timeIntervalSince1970: seconds)
            }

            var image: URL?
            if let images = row["img"] as? [String], let first = images.first {
                image = URL(string: first)
            }

            let media = (row["media_name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackSource
            let intro = HTMLText.plain((row["intro"] as? String) ?? "")

            return NewsItem(
                title: title,
                summary: String(intro.prefix(220)),
                link: (row["url"] as? String).flatMap { URL(string: $0) },
                source: media,
                publishedAt: date,
                imageURL: image
            )
        }

        if items.isEmpty { throw NewsError.empty }
        return dedupeAndSort(items, limit: 40)
    }

    static func fetchFeed(urlString: String, source: String, timeout: TimeInterval = 20) async throws -> [NewsItem] {
        guard let url = URL(string: urlString) else { throw NewsError.badURL }
        let data = try await HTTP.get(url, accept: "application/rss+xml, application/xml, text/xml, */*", timeout: timeout)

        let entries = RSSParser().parse(data: data)
        return entries.compactMap { entry in
            guard !entry.title.isEmpty else { return nil }
            var linkURL: URL? = nil
            if !entry.link.isEmpty {
                let trimmed = entry.link.trimmingCharacters(in: .whitespacesAndNewlines)
                linkURL = URL(string: trimmed)
            }
            var imageURL: URL? = nil
            if let image = entry.image {
                imageURL = URL(string: image)
            }
            return NewsItem(
                title: entry.title,
                summary: String(entry.summary.prefix(220)),
                link: linkURL,
                source: source,
                publishedAt: entry.date,
                imageURL: imageURL
            )
        }
    }

    static func fetchHackerNews(query: String, timeout: TimeInterval = 20) async throws -> [NewsItem] {
        var components = URLComponents(string: "https://hn.algolia.com/api/v1/search")
        components?.queryItems = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "tags", value: "story"),
            URLQueryItem(name: "hitsPerPage", value: "40")
        ]
        guard let url = components?.url else { throw NewsError.badURL }

        let data = try await HTTP.get(url, timeout: timeout)

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hits = root["hits"] as? [[String: Any]] else {
            throw NewsError.empty
        }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        return hits.compactMap { hit in
            guard let title = hit["title"] as? String, !title.isEmpty else { return nil }
            let objectID = hit["objectID"] as? String ?? ""
            let external = (hit["url"] as? String).flatMap { URL(string: $0) }
            let fallback = URL(string: "https://news.ycombinator.com/item?id=\(objectID)")
            let points = hit["points"] as? Int ?? 0
            let comments = hit["num_comments"] as? Int ?? 0
            var date: Date? = nil
            if let createdAt = hit["created_at"] as? String {
                date = iso.date(from: createdAt)
            }
            return NewsItem(
                title: title,
                summary: "Hacker News · \(points) 分 · \(comments) 条评论",
                link: external ?? fallback,
                source: "Hacker News",
                publishedAt: date,
                imageURL: nil
            )
        }
    }

    private static func dedupeAndSort(_ items: [NewsItem], limit: Int) -> [NewsItem] {
        let sorted = items.sorted { lhs, rhs in
            (lhs.publishedAt ?? .distantPast) > (rhs.publishedAt ?? .distantPast)
        }
        var seen = Set<String>()
        var result: [NewsItem] = []
        for item in sorted {
            let key = item.title.lowercased()
            if seen.contains(key) { continue }
            seen.insert(key)
            result.append(item)
            if result.count >= limit { break }
        }
        return result
    }
}

@MainActor
@Observable
final class NewsFeedViewModel {
    enum Kind {
        case games
        case llm
        case nvidia
        case aiTech
        case finance
    }

    let kind: Kind
    var items: [NewsItem] = []
    var isLoading = false
    var errorMessage: String?
    var lastUpdated: Date?
    private var hasLoadedFromNetwork = false
    private var loadedKeywords: String = ""
    /// 只让最新一次请求的结果落地，避免快速切换时旧响应后到覆盖新内容
    private var loadToken = 0

    init(kind: Kind) {
        self.kind = kind
    }

    func load(keywords: String = "LLM", force: Bool = false) async {
        let cacheMatches: Bool
        switch kind {
        case .games, .nvidia, .aiTech, .finance:
            cacheMatches = true
        case .llm:
            cacheMatches = (loadedKeywords == keywords)
        }
        if !force && hasLoadedFromNetwork && !items.isEmpty && cacheMatches { return }

        if !cacheMatches { items = [] }

        // 冷启动先用磁盘上的上一份顶着，别让用户对着空屏等网络
        if items.isEmpty, let cached = FeedCache.load([NewsItem].self, key: cacheKey(for: keywords)) {
            items = Array(cached.value.prefix(10))
            lastUpdated = cached.savedAt
        }

        loadToken += 1
        let token = loadToken

        isLoading = true
        errorMessage = nil
        defer {
            if token == loadToken { isLoading = false }
        }

        var loaded: [NewsItem] = []
        var failure: String?

        switch kind {
        case .games:
            loaded = await NewsService.fetchGameNews()
            if loaded.isEmpty { failure = "暂时没有获取到游戏资讯，稍后再试" }
        case .llm:
            do {
                loaded = try await NewsService.fetchLLMNews(query: keywords)
            } catch {
                failure = "加载失败：\(FriendlyError.text(error))"
            }
        case .nvidia:
            do {
                loaded = try await NewsService.fetchNvidiaNews()
            } catch {
                failure = "加载失败：\(FriendlyError.text(error))"
            }
        case .aiTech:
            do {
                loaded = try await NewsService.fetchFeed(urlString: "https://www.qbitai.com/feed", source: "量子位")
            } catch {
                failure = "加载失败：\(FriendlyError.text(error))"
            }
        case .finance:
            do {
                loaded = try await NewsService.fetchFinanceNews()
            } catch {
                failure = "加载失败：\(FriendlyError.text(error))"
            }
        }

        guard token == loadToken else { return }

        if let failure {
            errorMessage = failure
            return
        }

        let limited = Array(loaded.prefix(10))
        items = limited
        loadedKeywords = keywords
        hasLoadedFromNetwork = true
        lastUpdated = Date()
        FeedCache.save(limited, key: cacheKey(for: keywords))
    }

    private func cacheKey(for keywords: String) -> String {
        switch kind {
        case .games: return "news.games"
        case .nvidia: return "news.nvidia"
        case .aiTech: return "news.aitech"
        case .finance: return "news.finance"
        case .llm: return "news.llm.\(keywords.lowercased())"
        }
    }
}