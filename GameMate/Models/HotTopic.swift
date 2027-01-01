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
    case baidu = "百度热搜"
    case toutiao = "今日头条热榜"
    case tencent = "腾讯新闻热榜"
    case thepaper = "澎湃热榜"

    var id: String { rawValue }

    /// 工具参数里用的英文 kind，和模型 schema 的 enum 一一对应
    var kind: String {
        switch self {
        case .weibo: return "weibo"
        case .zhihu: return "zhihu"
        case .baidu: return "baidu"
        case .toutiao: return "toutiao"
        case .tencent: return "tencent"
        case .thepaper: return "thepaper"
        }
    }

    /// 从工具参数解析；兼容常见别名，认不出返回 nil
    static func from(kind raw: String) -> HotSource? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "weibo": return .weibo
        case "zhihu": return .zhihu
        case "baidu", "baidu_hot", "baiduhot": return .baidu
        case "toutiao", "toutiao_hot", "toutiaohot", "headline": return .toutiao
        case "tencent", "tencent_hot", "tencenthot", "qq", "qqnews": return .tencent
        case "thepaper", "thepaper_hot", "thepaperhot", "pengpai": return .thepaper
        default: return nil
        }
    }
}
