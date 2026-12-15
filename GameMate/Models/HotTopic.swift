import Foundation

struct HotTopic: Identifiable, Hashable, Codable {
    let id: String
    let rank: Int
    let title: String
    let detail: String
    let badge: String?
    let link: URL?
}

enum HotSource: String, CaseIterable, Identifiable {
    case weibo = "微博热搜"
    case zhihu = "知乎热榜"

    var id: String { rawValue }
}