import Foundation

struct TrendingRepo: Identifiable, Hashable, Codable {
    let owner: String
    let name: String
    let description: String
    let language: String?
    let stars: String
    let todayStars: String?
    let url: URL?
    /// 今日新增星数的数值形式，用于 Top 10 排序；旧缓存/兜底榜单可能为 nil
    var todayCount: Int? = nil

    var id: String { "\(owner)/\(name)" }
    var fullName: String { "\(owner)/\(name)" }
}

struct AppRankItem: Identifiable, Hashable, Codable {
    let id: String
    let rank: Int
    let name: String
    let developer: String
    let artworkURL: URL?
    let link: URL?
    /// App Store 的数字 id，用来查详情
    var trackId: String? = nil
}

enum AppChart: String, CaseIterable, Identifiable {
    case free = "免费榜"
    case grossing = "畅销榜"

    var id: String { rawValue }

    var legacyPath: String {
        switch self {
        case .free: return "topfreeapplications"
        case .grossing: return "topgrossingapplications"
        }
    }
}

struct SteamItem: Identifiable, Hashable, Codable {
    let id: Int
    let rank: Int
    let name: String
    let imageURL: URL?
    let finalPrice: Int?
    let originalPrice: Int?
    let discount: Int?
    let currency: String?
}

enum SteamCategory: String, CaseIterable, Identifiable, Codable {
    case topSellers = "畅销"
    case newReleases = "新品"
    case specials = "特惠"

    var id: String { rawValue }

    var key: String {
        switch self {
        case .topSellers: return "top_sellers"
        case .newReleases: return "new_releases"
        case .specials: return "specials"
        }
    }
}