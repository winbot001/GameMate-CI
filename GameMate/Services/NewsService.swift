import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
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

/// 只在当前新闻的图片字段中挑选。无图时不借用频道图标或其他条目的配图。
private enum NewsImage {
    static let extensions: Set<String> = ["jpg", "jpeg", "png", "webp", "gif", "avif", "heic", "bmp"]
    private static let excluded: Set<String> = [
        "placeholder", "no-image", "noimage", "default", "blank", "transparent", "spacer",
        "1x1", "pixel", "tracking", "beacon", "favicon", "logo", "avatar", "loading",
        "default-image", "default_img", "no_pic", "no-pic", "nopic", "tracking-pixel"
    ]

    static func url(_ raw: String?, relativeTo base: URL? = nil) -> URL? {
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty, !value.hasPrefix("#"), !value.hasPrefix("?") else { return nil }
        let path = value.hasPrefix("//") ? "https:" + value : value
        guard let url = URL(string: path, relativeTo: base)?.absoluteURL,
              let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              host.lowercased() != "pixel.wp.com", host.lowercased() != "stats.wp.com",
              url != base, !url.path.isEmpty, url.path != "/",
              path.contains("/") || extensions.contains(url.pathExtension.lowercased()),
              !excluded.contains(url.deletingPathExtension().lastPathComponent.lowercased()),
              !["mp3", "mp4", "m4a", "mov", "webm", "m3u8", "wav", "ogg", "pdf", "html", "htm", "ico"]
                .contains(url.pathExtension.lowercased()) else { return nil }
        return url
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
    private var covers: [String] = []
    private var thumbnails: [String] = []
    private var bodies: [String] = []

    private static let dateFormats: [String] = [
        "EEE, dd MMM yyyy HH:mm:ss Z",
        "EEE, dd MMM yyyy HH:mm:ss zzz",
        "EEE, d MMM yyyy HH:mm:ss Z",
        "yyyy-MM-dd'T'HH:mm:ssZ",
        "yyyy-MM-dd'T'HH:mm:ss.SSSZ",
        "yyyy-MM-dd HH:mm:ss Z",
        "yyyy-MM-dd HH:mm:ss ZZZ",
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
            covers.removeAll(keepingCapacity: true)
            thumbnails.removeAll(keepingCapacity: true)
            bodies.removeAll(keepingCapacity: true)
        }
        guard insideItem else { return }
        buffer = ""

        let rel = attributeDict["rel"]?.lowercased()
        if name == "link", rel == nil || rel == "alternate",
           let href = attributeDict["href"], current.link.isEmpty {
            current.link = href
        }

        let enclosure = name == "enclosure" || (name == "link" && rel == "enclosure")
        guard enclosure || name == "media:content" || name == "media:thumbnail",
              let raw = attributeDict["url"] ?? attributeDict["href"] else { return }
        let type = attributeDict["type"]?.lowercased() ?? ""
        let medium = attributeDict["medium"]?.lowercased() ?? ""
        guard type.isEmpty || type.hasPrefix("image/"),
              medium.isEmpty || medium == "image" else { return }
        for key in ["width", "height"] {
            if let value = attributeDict[key], let size = Int(value), size <= 2 { return }
        }
        if name == "media:thumbnail" {
            thumbnails.append(raw)
        } else if !type.isEmpty || !medium.isEmpty ||
                    NewsImage.extensions.contains(URL(string: raw)?.pathExtension.lowercased() ?? "") {
            covers.append(raw)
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

        guard insideItem else { return }
        if name == "item" || name == "entry" {
            if !current.title.isEmpty || !current.link.isEmpty {
                // 源站有时把 link 放在正文之后，到条目结束再解析相对路径。
                let base = current.link.isEmpty ? nil : URL(string: current.link)
                let resolve = { (raw: String) in NewsImage.url(raw, relativeTo: base) }
                let image = (covers + thumbnails).lazy.compactMap(resolve).first
                    ?? bodies.lazy.compactMap { HTMLText.firstImageURL(in: $0, resolve: resolve) }.first
                current.image = image?.absoluteString
                entries.append(current)
            }
            insideItem = false
            buffer = ""
            return
        }

        switch name {
        case "title":
            if current.title.isEmpty { current.title = HTMLText.plain(text) }
        case "link":
            if current.link.isEmpty, !text.isEmpty { current.link = text }
        case "description", "summary", "content:encoded", "content":
            if !text.isEmpty { bodies.append(text) }
            if current.summary.isEmpty {
                let plainText = HTMLText.plain(text)
                if !plainText.isEmpty { current.summary = plainText }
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
        // 36氪等 RSS 的日期写成「2026-12-19 09:34:25  +0800」，中间有两个空格；
        // 折叠连续空白后再喂给 DateFormatter，否则带时区的格式会匹配失败。
        let normalized = text
            .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" })
            .joined(separator: " ")
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: text) { return date }
        if let date = iso.date(from: normalized) { return date }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: text) { return date }
        if let date = iso.date(from: normalized) { return date }
        for format in dateFormats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = format
            if let date = formatter.date(from: normalized) { return date }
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

    // MARK: - 国内综合新闻（公开免费、无需 Key）

    /// 鲸的国内新闻聚合：新浪、网易、36氪、IT之家、中国新闻网、澎湃新闻。
    ///
    /// 每一路独立抓取，任何一路挂了只少一部分内容；全部失败返回空数组，
    /// 由上层如实告诉用户没拿到，不编新闻。结果按发布时间倒序并去重。
    static func fetchDomesticNews(timeout: TimeInterval = 12, limit: Int = 40, perSource: Int = 6) async -> [NewsItem] {
        await withTaskGroup(of: [NewsItem].self) { group in
            group.addTask {
                // 2509 是新浪滚动要闻（实测持续更新）；2510/2511 等频道页已停留在旧闻，
                // 不能按频道号想当然地猜，所以这里用验证过有当日更新的 2509。
                (try? await fetchSinaRoll(
                    lid: 2509,
                    fallbackSource: "新浪新闻",
                    timeout: timeout,
                    platformPrefixed: true
                )) ?? []
            }
            group.addTask {
                (try? await fetchNetEaseNews(timeout: timeout)) ?? []
            }
            group.addTask {
                (try? await fetchFeed(
                    urlString: "https://www.36kr.com/feed",
                    source: "36氪",
                    timeout: timeout
                )) ?? []
            }
            group.addTask {
                (try? await fetchFeed(
                    urlString: "https://www.ithome.com/rss/",
                    source: "IT之家",
                    timeout: timeout
                )) ?? []
            }
            group.addTask {
                (try? await fetchFeed(
                    urlString: "https://www.chinanews.com.cn/rss/scroll-news.xml",
                    source: "中国新闻网",
                    timeout: timeout
                )) ?? []
            }
            group.addTask {
                (try? await fetchThePaperNews(timeout: timeout)) ?? []
            }

            var parts: [[NewsItem]] = []
            for await part in group {
                if !part.isEmpty { parts.append(part) }
            }
            return balancedMerge(parts, perSource: perSource, limit: limit)
        }
    }

    /// 按关键词搜国内新闻：先把各源本轮抓到的全部条目拉出来筛，再按时间倒序；
    /// 泛化词（「今天国内新闻」之类）会在 `queryTerms` 里被剔空，退回平衡后的最新新闻。
    static func searchDomesticNews(query: String, timeout: TimeInterval = 12, limit: Int = 20) async -> [NewsItem] {
        guard !queryTerms(query).isEmpty else {
            return await fetchDomesticNews(timeout: timeout, limit: limit)
        }
        let all = await fetchDomesticNews(timeout: timeout, limit: 240, perSource: 40)
        return dedupeAndSort(filterNews(all, matching: query), limit: limit)
    }

    /// 多源新闻合并：每个源先各自按时间倒序取最新 `perSource` 条，
    /// 再按「第 1 新、第 2 新……」分层轮转，每层内部按发布时间倒序。
    ///
    /// 这样既保留时间感，又不会让更新勤快的单一来源（实测中新网/网易一天几十条）
    /// 把 36氪、澎湃等更新慢的源整个挤出前几条；标题跨源去重。
    static func balancedMerge(_ parts: [[NewsItem]], perSource: Int = 6, limit: Int = 40) -> [NewsItem] {
        let safePerSource = max(perSource, 1)
        let lists = parts.map { Array(dedupeAndSort($0, limit: safePerSource)) }
        let maxCount = lists.map(\.count).max() ?? 0

        var seen = Set<String>()
        var result: [NewsItem] = []
        for index in 0..<maxCount {
            var wave: [NewsItem] = []
            for list in lists where index < list.count {
                wave.append(list[index])
            }
            wave.sort { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }
            for item in wave {
                let key = item.title.lowercased()
                if seen.contains(key) { continue }
                seen.insert(key)
                result.append(item)
                if result.count >= limit { return result }
            }
        }
        return result
    }

    /// 从搜索词里提取有效关键词（小写）：空白和「新闻 / 今天 / 国内」这类泛化词先剔除。
    static func queryTerms(_ query: String) -> [String] {
        let stopWords = [
            "新闻", "资讯", "消息", "要闻", "热点", "热榜", "头条",
            "今天", "今日", "最新", "国内", "实时", "刚刚"
        ]
        let separators = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: ",，、/|;；"))
        let rawTerms = query
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var terms: [String] = []
        for raw in rawTerms {
            var term = raw
            for stop in stopWords {
                term = term.replacingOccurrences(of: stop, with: "")
            }
            term = term.trimmingCharacters(in: .whitespacesAndNewlines)
            if !term.isEmpty { terms.append(term.lowercased()) }
        }
        return terms
    }

    /// 按关键词筛新闻。空白和「新闻 / 今天 / 国内」这类泛化词会先剔除：
    /// 剔完没有剩余词就返回全部，避免用户问「今天国内新闻」时反被筛空。
    /// 多个词之间是「任一命中」；标题、摘要、来源都参与匹配，忽略大小写。
    static func filterNews(_ items: [NewsItem], matching query: String) -> [NewsItem] {
        let terms = queryTerms(query)
        guard !terms.isEmpty else { return items }

        return items.filter { item in
            let haystack = (item.title + " " + item.summary + " " + item.source).lowercased()
            return terms.contains { haystack.contains($0) }
        }
    }

    /// 网易新闻（3g 频道 JSONP，公开接口）
    static func parseNetEase(_ data: Data) -> [NewsItem] {
        guard var text = String(data: data, encoding: .utf8) else { return [] }
        // 响应形如 artiList({"BBM54PGAwangning":[...]})，先剥掉 JSONP 外壳
        if let start = text.firstIndex(of: "("),
           let end = text.lastIndex(of: ")"),
           start < end {
            text = String(text[text.index(after: start)..<end])
        }
        guard let root = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            return []
        }
        let rows: [[String: Any]]
        if let list = root["BBM54PGAwangning"] as? [[String: Any]] {
            rows = list
        } else if let first = root.values.compactMap({ $0 as? [[String: Any]] }).first {
            rows = first
        } else {
            return []
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        // 网易 ptime 是北京时间且不带时区；显式按 +0800 解析，别的时区也能正确排序
        formatter.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"

        return rows.compactMap { row in
            guard let title = nonEmptyString(row["title"]) else { return nil }
            let media = nonEmptyString(row["source"])
            let source = media.map { "网易新闻 · \($0)" } ?? "网易新闻"
            let docid = nonEmptyString(row["docid"]) ?? ""
            let linkString = nonEmptyString(row["url"])
                ?? (docid.isEmpty ? nil : "https://www.163.com/news/article/\(docid).html")
            let digest = HTMLText.plain(nonEmptyString(row["digest"]) ?? "")
            let extra = row["imgextra"] as? [[String: Any]]
            let image = NewsImage.url(row["imgsrc"] as? String)
                ?? extra?.lazy.compactMap { NewsImage.url($0["imgsrc"] as? String) }.first
            return NewsItem(
                title: title,
                summary: String(digest.prefix(220)),
                link: linkString.flatMap { URL(string: $0) },
                source: source,
                publishedAt: nonEmptyString(row["ptime"]).flatMap { formatter.date(from: $0) },
                imageURL: image
            )
        }
    }

    private static func fetchNetEaseNews(timeout: TimeInterval) async throws -> [NewsItem] {
        guard let url = URL(string: "https://3g.163.com/touch/reconstruct/article/list/BBM54PGAwangning/0-20.html") else {
            throw NewsError.badURL
        }
        let data = try await HTTP.get(url, accept: "application/json, text/plain, */*", timeout: timeout)
        let items = parseNetEase(data)
        if items.isEmpty { throw NewsError.empty }
        return items
    }

    /// 澎湃新闻：首页右侧栏 hotNews JSON（公开接口，无需 Key）
    static func parseThePaper(_ data: Data) -> [NewsItem] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = root["data"] as? [String: Any],
              let rows = payload["hotNews"] as? [[String: Any]] else {
            return []
        }

        return rows.compactMap { row in
            guard let title = nonEmptyString(row["name"]) else { return nil }
            let contId = intValue(row["contId"]).map(String.init)
                ?? nonEmptyString(row["contId"])
            guard let contId, !contId.isEmpty else { return nil }

            let node = (row["nodeInfo"] as? [String: Any]).flatMap { nonEmptyString($0["name"]) }
            let source = node.map { "澎湃新闻 · \($0)" } ?? "澎湃新闻"

            var date: Date?
            if let ms = doubleValue(row["pubTimeLong"]), ms > 0 {
                date = Date(timeIntervalSince1970: ms / 1000)
            }

            let image = NewsImage.url(row["pic"] as? String) ?? NewsImage.url(row["smallPic"] as? String)
            return NewsItem(
                title: title,
                summary: "",
                link: URL(string: "https://www.thepaper.cn/newsDetail_forward_\(contId)"),
                source: source,
                publishedAt: date,
                imageURL: image
            )
        }
    }

    private static func fetchThePaperNews(timeout: TimeInterval = 20) async throws -> [NewsItem] {
        guard let url = URL(string: "https://cache.thepaper.cn/contentapi/wwwIndex/rightSidebar") else {
            throw NewsError.badURL
        }
        let data = try await HTTP.get(url, accept: "application/json", timeout: timeout)
        let items = parseThePaper(data)
        if items.isEmpty { throw NewsError.empty }
        return items
    }

    private static func nonEmptyString(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String { return Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String { return Double(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    /// 新浪财经滚动新闻，给股市页用
    static func fetchFinanceNews() async throws -> [NewsItem] {
        try await fetchSinaRoll(lid: 2516, fallbackSource: "新浪财经")
    }

    private static func fetchSinaRoll(
        lid: Int,
        fallbackSource: String,
        timeout: TimeInterval = 20,
        platformPrefixed: Bool = false
    ) async throws -> [NewsItem] {
        guard let url = URL(string: "https://feed.mix.sina.com.cn/api/roll/get?pageid=153&lid=\(lid)&num=30&page=1") else {
            throw NewsError.badURL
        }
        let data = try await HTTP.get(url, timeout: timeout)
        return try parseSinaRoll(data, fallbackSource: fallbackSource, platformPrefixed: platformPrefixed)
    }

    static func parseSinaRoll(_ data: Data, fallbackSource: String, platformPrefixed: Bool = false) throws -> [NewsItem] {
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

            let images = row["img"] as? [Any] ?? []
            let image = NewsImage.url(row["img"] as? String) ?? images.lazy.compactMap { value in
                let raw = (value as? String) ?? ((value as? [String: Any])?["url"] as? String)
                return NewsImage.url(raw)
            }.first

            let media = nonEmptyString(row["media_name"])
            let source: String
            if platformPrefixed {
                if let media, media != fallbackSource {
                    source = "\(fallbackSource) · \(media)"
                } else {
                    source = fallbackSource
                }
            } else {
                source = media ?? fallbackSource
            }
            let intro = HTMLText.plain((row["intro"] as? String) ?? "")

            return NewsItem(
                title: title,
                summary: String(intro.prefix(220)),
                link: (row["url"] as? String).flatMap { URL(string: $0) },
                source: source,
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

    static func dedupeAndSort(_ items: [NewsItem], limit: Int) -> [NewsItem] {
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
        case .games: return "news.games.v2"
        case .nvidia: return "news.nvidia"
        case .aiTech: return "news.aitech.v2"
        case .finance: return "news.finance"
        case .llm: return "news.llm.\(keywords.lowercased())"
        }
    }
}
