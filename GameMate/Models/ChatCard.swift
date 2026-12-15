import Foundation

// MARK: - 10 类结构化卡片的数据模型
// 所有卡片都随消息落盘（ChatMessagePart.cards），重启后还能画出来。
// 新增字段一律给默认值，旧数据解码不受影响。

struct StockCardRow: Codable, Hashable {
    let name: String
    let price: String
    let percent: String
    /// 涨跌值，用来决定红绿
    let change: Double
    /// 持有这只股票时才有：成本 · 盈亏
    var note: String? = nil
    /// 盈亏百分比，决定备注的红绿
    var noteChange: Double = 0
}

struct StockCard: Codable, Hashable {
    let title: String
    let rows: [StockCardRow]
    let footnote: String?
    /// 迷你走势用的收盘价序列
    var trend: [Double]? = nil
}

struct TodoCard: Codable, Hashable {
    enum State: String, Codable {
        case added
        case completed
        case rescheduled
        case deleted
    }

    let title: String
    let detail: String?
    let state: State
    /// 对应本机待办，卡片可以直接勾选完成
    var todoID: UUID? = nil
}

struct DiaryCard: Codable, Hashable {
    let title: String
    let detail: String?
    /// 对应本机日记，用来跳去足迹查看
    var entryID: UUID? = nil
}

struct WeatherCard: Codable, Hashable {
    let city: String
    let temperature: Int
    let condition: String
    let high: Int
    let low: Int
    var aqi: Int? = nil
    var aqiLevel: String? = nil
    var windDirection: String? = nil
    var windForce: Int? = nil
    /// 明早的提醒时间，卡片上直接给「设提醒」
    var tip: String? = nil
}

/// 资讯卡：游戏 / AI / Nvidia / 热搜都能复用
struct NewsCard: Codable, Hashable {
    let title: String
    let source: String
    var summary: String? = nil
    var imageURL: URL? = nil
    var link: URL? = nil
    var publishedAt: Date? = nil
    /// games / llm / nvidia / weibo / zhihu
    var kind: String? = nil
}

struct RankingCardRow: Codable, Hashable {
    let rank: Int
    let name: String
    var subtitle: String? = nil
    /// 价格、热度这类右侧信息
    var note: String? = nil
    var artworkURL: URL? = nil
    var link: URL? = nil
}

/// 榜单卡：App Store 免费/畅销、Steam、微博/知乎热搜
struct RankingCard: Codable, Hashable {
    let title: String
    /// appFree / appGrossing / steam / weibo / zhihu
    let kind: String
    let rows: [RankingCardRow]
    var footnote: String? = nil
}

struct GitHubCardRow: Codable, Hashable {
    let fullName: String
    var language: String? = nil
    var stars: String = ""
    var todayStars: String? = nil
    var summary: String? = nil
    var link: URL? = nil
}

struct GitHubCard: Codable, Hashable {
    let title: String
    let rows: [GitHubCardRow]
    var footnote: String? = nil
}

struct MusicCard: Codable, Hashable {
    let title: String
    let subtitle: String
    let isPlaying: Bool
}

struct PlaceCard: Codable, Hashable {
    let name: String
    var address: String? = nil
    var distanceMeters: Int? = nil
    let latitude: Double
    let longitude: Double

    var mapsURL: URL? {
        var components = URLComponents(string: "https://maps.apple.com/")
        components?.queryItems = [
            URLQueryItem(name: "ll", value: "\(latitude),\(longitude)"),
            URLQueryItem(name: "q", value: name)
        ]
        return components?.url
    }
}

struct PlanItem: Codable, Hashable {
    let title: String
    var start: Date? = nil
    var note: String? = nil
    /// 0 低 / 1 普通 / 2 紧急，对齐 TodoItem.Priority
    var priority: Int = 1
}

/// 日程提案卡：模型给时间块，用户在卡上「全部写入」→ 直写待办 + 4 秒撤销
struct PlanCard: Codable, Hashable {
    let title: String
    var intro: String? = nil
    let items: [PlanItem]
    var footnote: String? = nil
}

enum ChatCard: Hashable {
    case stock(StockCard)
    case todo(TodoCard)
    case diary(DiaryCard)
    case weather(WeatherCard)
    case news(NewsCard)
    case ranking(RankingCard)
    case github(GitHubCard)
    case music(MusicCard)
    case place(PlaceCard)
    case plan(PlanCard)
}

extension ChatCard: Codable {
    private enum CodingKeys: String, CodingKey {
        case type, stock, todo, diary, weather, news, ranking, github, music, place, plan
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .type) {
        case "stock":
            self = .stock(try container.decode(StockCard.self, forKey: .stock))
        case "todo":
            self = .todo(try container.decode(TodoCard.self, forKey: .todo))
        case "diary":
            self = .diary(try container.decode(DiaryCard.self, forKey: .diary))
        case "weather":
            self = .weather(try container.decode(WeatherCard.self, forKey: .weather))
        case "news":
            self = .news(try container.decode(NewsCard.self, forKey: .news))
        case "ranking":
            self = .ranking(try container.decode(RankingCard.self, forKey: .ranking))
        case "github":
            self = .github(try container.decode(GitHubCard.self, forKey: .github))
        case "music":
            self = .music(try container.decode(MusicCard.self, forKey: .music))
        case "place":
            self = .place(try container.decode(PlaceCard.self, forKey: .place))
        case "plan":
            self = .plan(try container.decode(PlanCard.self, forKey: .plan))
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type,
                in: container,
                debugDescription: "未知的卡片类型"
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .stock(let card):
            try container.encode("stock", forKey: .type)
            try container.encode(card, forKey: .stock)
        case .todo(let card):
            try container.encode("todo", forKey: .type)
            try container.encode(card, forKey: .todo)
        case .diary(let card):
            try container.encode("diary", forKey: .type)
            try container.encode(card, forKey: .diary)
        case .weather(let card):
            try container.encode("weather", forKey: .type)
            try container.encode(card, forKey: .weather)
        case .news(let card):
            try container.encode("news", forKey: .type)
            try container.encode(card, forKey: .news)
        case .ranking(let card):
            try container.encode("ranking", forKey: .type)
            try container.encode(card, forKey: .ranking)
        case .github(let card):
            try container.encode("github", forKey: .type)
            try container.encode(card, forKey: .github)
        case .music(let card):
            try container.encode("music", forKey: .type)
            try container.encode(card, forKey: .music)
        case .place(let card):
            try container.encode("place", forKey: .type)
            try container.encode(card, forKey: .place)
        case .plan(let card):
            try container.encode("plan", forKey: .type)
            try container.encode(card, forKey: .plan)
        }
    }
}

/// 这一轮里工具产出的卡片。和地点、来源一样，回合结束时快照进消息。
@MainActor
enum CardRegistry {
    /// 一轮最多挂三张，避免模型连环查询时刷屏
    private static let limit = 3
    private(set) static var items: [ChatCard] = []

    static func reset() {
        items = []
    }

    static func add(_ card: ChatCard) {
        guard items.count < limit else { return }
        items.append(card)
    }
}