import Foundation
import Observation

enum HotSearchError: LocalizedError {
    case badResponse(Int)
    case empty

    var errorDescription: String? {
        switch self {
        case .badResponse(let code): return "热搜接口返回 \(code)"
        case .empty: return "暂时没有拿到热搜数据"
        }
    }
}

enum HotSearchService {
    private static let browserUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    static func fetch(_ source: HotSource) async throws -> [HotTopic] {
        switch source {
        case .weibo: return try await fetchWeibo()
        case .zhihu: return try await fetchZhihu()
        case .baidu: return try await fetchBaidu()
        case .toutiao: return try await fetchToutiao()
        case .tencent: return try await fetchTencent()
        case .thepaper: return try await fetchThePaper()
        }
    }

    // MARK: - 微博

    private static func fetchWeibo() async throws -> [HotTopic] {
        guard let url = URL(string: "https://weibo.com/ajax/side/hotSearch") else {
            throw HotSearchError.empty
        }

        let data = try await HTTP.get(
            url,
            accept: "application/json, text/plain, */*",
            headers: ["Referer": "https://weibo.com/"],
            timeout: 20
        )

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = root["data"] as? [String: Any],
              let realtime = payload["realtime"] as? [[String: Any]] else {
            throw HotSearchError.empty
        }

        var topics: [HotTopic] = []
        for item in realtime {
            guard let word = item["word"] as? String, !word.isEmpty else { continue }
            let heat = item["num"] as? Int ?? 0
            let label = (item["label_name"] as? String) ?? ""
            let scheme = (item["word_scheme"] as? String) ?? word
            let query = scheme.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            topics.append(
                HotTopic(
                    id: "weibo-\(topics.count)-\(word)",
                    rank: topics.count + 1,
                    title: word,
                    detail: heat > 0 ? "\(formatHeat(heat)) 热度" : "",
                    badge: label.isEmpty ? nil : label,
                    link: URL(string: "https://s.weibo.com/weibo?q=\(query)")
                )
            )
            if topics.count >= 50 { break }
        }

        if topics.isEmpty { throw HotSearchError.empty }
        return topics
    }

    // MARK: - 知乎

    private static func fetchZhihu() async throws -> [HotTopic] {
        guard let url = URL(string: "https://api.zhihu.com/topstory/hot-lists/total?limit=50") else {
            throw HotSearchError.empty
        }

        let data = try await HTTP.get(url, accept: "application/json", timeout: 20)

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["data"] as? [[String: Any]] else {
            throw HotSearchError.empty
        }

        var topics: [HotTopic] = []
        for item in list {
            guard let target = item["target"] as? [String: Any],
                  let title = target["title"] as? String,
                  !title.isEmpty else { continue }

            let detail = (item["detail_text"] as? String) ?? ""
            let rawURL = (target["url"] as? String) ?? ""
            let labelType = (item["card_label"] as? [String: Any])?["type"] as? String
            topics.append(
                HotTopic(
                    id: "zhihu-\(topics.count)-\(title)",
                    rank: topics.count + 1,
                    title: title,
                    detail: detail,
                    badge: badgeText(for: labelType),
                    link: webURL(fromAPIURL: rawURL)
                )
            )
            if topics.count >= 50 { break }
        }

        if topics.isEmpty { throw HotSearchError.empty }
        return topics
    }

    // MARK: - 百度热搜

    private static func fetchBaidu() async throws -> [HotTopic] {
        guard let url = URL(string: "https://top.baidu.com/api/board?platform=pc&tab=realtime") else {
            throw HotSearchError.empty
        }
        let data = try await HTTP.get(
            url,
            accept: "application/json, text/plain, */*",
            headers: ["Referer": "https://top.baidu.com/"],
            timeout: 20
        )
        let topics = parseBaidu(data)
        if topics.isEmpty { throw HotSearchError.empty }
        return topics
    }

    /// 解析百度热搜 board 接口：PC 版是 cards[].component == "rankList"，
    /// 移动版是 cards[].content[].content 嵌套一层，两种形状都认。
    static func parseBaidu(_ data: Data) -> [HotTopic] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = root["data"] as? [String: Any],
              let cards = payload["cards"] as? [[String: Any]] else {
            return []
        }

        var rows: [[String: Any]] = []
        for card in cards {
            guard let content = card["content"] as? [[String: Any]] else { continue }
            if content.first?["word"] != nil || (card["component"] as? String) == "rankList" {
                rows.append(contentsOf: content)
            } else if let nested = content.first?["content"] as? [[String: Any]] {
                rows.append(contentsOf: nested)
            }
        }

        var topics: [HotTopic] = []
        for row in rows {
            guard let word = nonEmpty(row["word"]) ?? nonEmpty(row["query"]) else { continue }
            let heat = intValue(row["hotScore"]) ?? 0
            let badge = nonEmpty(row["newHotName"]) ?? nonEmpty(row["labelTagName"])
            let rawLink = nonEmpty(row["url"]) ?? nonEmpty(row["rawUrl"])
            let fallback = "https://www.baidu.com/s?wd="
                + (word.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")
            topics.append(
                HotTopic(
                    id: "baidu-\(topics.count)-\(word)",
                    rank: topics.count + 1,
                    title: word,
                    detail: heat > 0 ? "\(formatHeat(heat)) 热度" : "",
                    badge: badge,
                    link: URL(string: rawLink ?? fallback)
                )
            )
            if topics.count >= 50 { break }
        }
        return topics
    }

    // MARK: - 今日头条热榜

    private static func fetchToutiao() async throws -> [HotTopic] {
        guard let url = URL(string: "https://www.toutiao.com/hot-event/hot-board/?origin=toutiao_pc") else {
            throw HotSearchError.empty
        }
        let data = try await HTTP.get(
            url,
            accept: "application/json, text/plain, */*",
            headers: ["Referer": "https://www.toutiao.com/"],
            timeout: 20
        )
        let topics = parseToutiao(data)
        if topics.isEmpty { throw HotSearchError.empty }
        return topics
    }

    static func parseToutiao(_ data: Data) -> [HotTopic] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = root["data"] as? [[String: Any]] else {
            return []
        }

        var topics: [HotTopic] = []
        for row in rows {
            guard let title = nonEmpty(row["Title"]) else { continue }
            let heat = intValue(row["HotValue"]) ?? 0
            let badge: String?
            switch (nonEmpty(row["Label"]) ?? "").lowercased() {
            case "hot": badge = "热"
            case "new": badge = "新"
            case "interpretation": badge = "解读"
            case "refuterumors": badge = "辟谣"
            default: badge = nil
            }

            // 热榜条目的 Url 带着一大串 log_pb 参数，换成短链；文章链接保持原样
            var link: URL?
            if let raw = nonEmpty(row["Url"]) {
                if raw.contains("/trending/"), let cluster = nonEmpty(row["ClusterIdStr"]) {
                    link = URL(string: "https://www.toutiao.com/trending/\(cluster)/")
                } else {
                    link = URL(string: raw)
                }
            }

            topics.append(
                HotTopic(
                    id: "toutiao-\(topics.count)-\(title)",
                    rank: topics.count + 1,
                    title: title,
                    detail: heat > 0 ? "\(formatHeat(heat)) 热度" : "",
                    badge: badge,
                    link: link
                )
            )
            if topics.count >= 50 { break }
        }
        return topics
    }

    // MARK: - 腾讯新闻热榜

    private static func fetchTencent() async throws -> [HotTopic] {
        guard let url = URL(string: "https://r.inews.qq.com/gw/event/hot_ranking_list?page_size=20") else {
            throw HotSearchError.empty
        }
        let data = try await HTTP.get(url, accept: "application/json, text/plain, */*", timeout: 20)
        let topics = parseTencent(data)
        if topics.isEmpty { throw HotSearchError.empty }
        return topics
    }

    static func parseTencent(_ data: Data) -> [HotTopic] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let idlist = root["idlist"] as? [[String: Any]] else {
            return []
        }

        var topics: [HotTopic] = []
        for list in idlist {
            guard let news = list["newslist"] as? [[String: Any]] else { continue }
            for item in news {
                // articletype 560 是接口自带的说明条，不是新闻
                if (item["articletype"] as? String) == "560" { continue }
                guard let title = nonEmpty(item["title"]) else { continue }
                let rawLink = nonEmpty(item["url"]) ?? nonEmpty(item["surl"])
                let id = nonEmpty(item["id"])
                guard let linkString = rawLink ?? id.map({ "https://view.inews.qq.com/a/\($0)" }) else { continue }

                let detailParts = [nonEmpty(item["chlname"]), shortTime(nonEmpty(item["time"]))]
                    .compactMap { $0 }
                topics.append(
                    HotTopic(
                        id: "tencent-\(topics.count)-\(title)",
                        rank: topics.count + 1,
                        title: title,
                        detail: detailParts.joined(separator: " · "),
                        badge: nil,
                        link: URL(string: linkString)
                    )
                )
                if topics.count >= 50 { return topics }
            }
        }
        return topics
    }

    // MARK: - 澎湃热榜

    private static func fetchThePaper() async throws -> [HotTopic] {
        guard let url = URL(string: "https://cache.thepaper.cn/contentapi/wwwIndex/rightSidebar") else {
            throw HotSearchError.empty
        }
        let data = try await HTTP.get(url, accept: "application/json", timeout: 20)
        let items = NewsService.parseThePaper(data)
        let topics: [HotTopic] = items.prefix(50).enumerated().map { index, item in
            HotTopic(
                id: "thepaper-\(index)-\(item.title)",
                rank: index + 1,
                title: item.title,
                detail: item.source,
                badge: nil,
                link: item.link
            )
        }
        if topics.isEmpty { throw HotSearchError.empty }
        return topics
    }

    // MARK: - 解析工具

    private static func nonEmpty(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String { return Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    /// "2026-12-19 15:32:18" -> "12-19 15:32"，只做字符串裁剪，不换算时区
    private static func shortTime(_ raw: String?) -> String? {
        guard let raw, raw.count >= 16 else { return raw }
        return String(raw.dropFirst(5).prefix(11))
    }

    private static func badgeText(for type: String?) -> String? {
        switch type {
        case "boiling": return "沸"
        case "new": return "新"
        case "hot": return "热"
        case "trending": return "升"
        default: return nil
        }
    }

    private static func webURL(fromAPIURL raw: String) -> URL? {
        if raw.contains("/questions/") {
            let web = raw.replacingOccurrences(of: "api.zhihu.com/questions/", with: "www.zhihu.com/question/")
            return URL(string: web)
        }
        if raw.contains("/articles/") {
            let identifier = raw.components(separatedBy: "/").last ?? ""
            return URL(string: "https://zhuanlan.zhihu.com/p/\(identifier)")
        }
        return URL(string: raw)
    }

    private static func formatHeat(_ value: Int) -> String {
        if value >= 100_000_000 {
            return String(format: "%.1f亿", Double(value) / 100_000_000)
        }
        if value >= 10_000 {
            return String(format: "%.1f万", Double(value) / 10_000)
        }
        return "\(value)"
    }
}

@MainActor
@Observable
final class HotListViewModel {
    let source: HotSource
    var topics: [HotTopic] = []
    var isLoading = false
    var errorMessage: String?
    var lastUpdated: Date?
    private var hasLoadedFromNetwork = false

    init(source: HotSource) {
        self.source = source
    }

    func load(force: Bool = false) async {
        if !force && hasLoadedFromNetwork && !topics.isEmpty { return }

        let key = "hot.\(source.rawValue)"
        if topics.isEmpty, let cached = FeedCache.load([HotTopic].self, key: key) {
            topics = Array(cached.value.prefix(10))
            lastUpdated = cached.savedAt
        }

        if isLoading { return }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let fetched = try await HotSearchService.fetch(source)
            topics = Array(fetched.prefix(10))
            hasLoadedFromNetwork = true
            lastUpdated = Date()
            FeedCache.save(topics, key: key)
            if topics.isEmpty { errorMessage = "暂时没有拿到热搜数据" }
        } catch {
            errorMessage = "加载失败：\(FriendlyError.text(error))"
        }
    }
}