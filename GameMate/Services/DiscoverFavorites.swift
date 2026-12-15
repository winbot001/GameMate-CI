import Foundation
import Observation

/// 探索卡片的一条收藏快照。
///
/// 说明：探索页已经彻底移除「收藏 / 已收藏」入口，这里的模型只作为**旧数据兼容层**保留：
/// 1. 老用户盘里可能还留着 `discover_favorites.json`；
/// 2. 老收据（`ActionReceipt`）里可能还挂着 `restoreFavorite(DiscoverFavorite)` 的回滚数据。
/// 两者都必须能无损解码，升级后不能崩、不能把整份文件丢掉。
/// 解码一律走 `decodeIfPresent`，缺字段补默认值。
struct DiscoverFavorite: Codable, Identifiable, Hashable {
    /// 稳定 id：新闻看链接（没有链接就看标题），GitHub 看仓库名，榜单看条目名
    var id: String
    var title: String
    var subtitle: String?
    var source: String?
    /// news / github / appGrossing / appFree / steam / weibo / zhihu
    var kind: String
    var link: String?
    var savedAt: Date = Date()

    init(
        id: String,
        title: String,
        subtitle: String? = nil,
        source: String? = nil,
        kind: String,
        link: String? = nil,
        savedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.source = source
        self.kind = kind
        self.link = link
        self.savedAt = savedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, subtitle, source, kind, link, savedAt
    }

    /// 逐字段 decodeIfPresent：早期版本写下的 JSON 可能缺 `savedAt` / `subtitle` / `link`，
    /// 以前会让整份数组解码失败，收藏静默清零；现在缺什么补什么。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        subtitle = try container.decodeIfPresent(String.self, forKey: .subtitle)
        source = try container.decodeIfPresent(String.self, forKey: .source)
        kind = try container.decodeIfPresent(String.self, forKey: .kind) ?? "news"
        link = try container.decodeIfPresent(String.self, forKey: .link)
        savedAt = try container.decodeIfPresent(Date.self, forKey: .savedAt) ?? Date(timeIntervalSince1970: 0)
    }

    static func newsID(link: URL?, title: String) -> String {
        "news:" + (link?.absoluteString ?? title)
    }

    static func news(_ card: NewsCard) -> DiscoverFavorite {
        DiscoverFavorite(
            id: newsID(link: card.link, title: card.title),
            title: card.title,
            subtitle: card.summary,
            source: card.source,
            kind: card.kind ?? "news",
            link: card.link?.absoluteString
        )
    }

    static func github(_ card: GitHubCard) -> DiscoverFavorite {
        let top = card.rows.first
        return DiscoverFavorite(
            id: "github:" + (top?.fullName ?? card.title),
            title: top?.fullName ?? card.title,
            subtitle: top?.summary,
            source: "GitHub",
            kind: "github",
            link: top?.link?.absoluteString
        )
    }

    static func ranking(_ card: RankingCard) -> DiscoverFavorite {
        let top = card.rows.first
        return DiscoverFavorite(
            id: "ranking:\(card.kind):" + (top?.name ?? card.title),
            title: top?.name ?? card.title,
            subtitle: top?.subtitle,
            source: card.title,
            kind: card.kind,
            link: top?.link?.absoluteString
        )
    }
}

/// 旧收藏数据的读写层。
/// 探索页不再读它、也不再写它；留着是因为老收据的撤销路径
/// （`ReceiptUndo.removeFavorite` / `.restoreFavorite`）还要按 id 操作这份数据。
@MainActor
@Observable
final class DiscoverFavoriteStore {
    static let shared = DiscoverFavoriteStore()

    private(set) var items: [DiscoverFavorite] = []

    private let fileURL: URL
    private let limit = 200

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL
        load()
    }

    private static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("discover_favorites.json")
    }

    func isFavorite(_ id: String) -> Bool {
        items.contains { $0.id == id }
    }

    /// 返回是否真的新增了；同一张卡片重复收藏不会写第二条。
    @discardableResult
    func add(_ item: DiscoverFavorite) -> Bool {
        guard !isFavorite(item.id) else { return false }
        items.insert(item, at: 0)
        if items.count > limit {
            items.removeLast(items.count - limit)
        }
        save()
        return true
    }

    @discardableResult
    func remove(id: String) -> DiscoverFavorite? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = items.remove(at: index)
        save()
        return removed
    }

    /// 撤销「取消收藏」：放回列表；已有同 id 时不重复插入。
    func restore(_ item: DiscoverFavorite) {
        guard !isFavorite(item.id) else { return }
        items.insert(item, at: 0)
        if items.count > limit {
            items.removeLast(items.count - limit)
        }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        if let decoded = try? JSONDecoder().decode([DiscoverFavorite].self, from: data) {
            // 脏条目（缺 id / 缺标题）直接跳过，别让它出现在任何列表里
            items = decoded.filter { !$0.id.isEmpty && !$0.title.isEmpty }
        } else {
            AppLog.error("探索收藏读取失败，已忽略旧文件")
        }
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(items)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            AppLog.error("探索收藏保存失败：\(error.localizedDescription)")
        }
    }
}