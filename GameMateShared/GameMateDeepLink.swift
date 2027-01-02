import Foundation

/// `gamemate://` 统一深链。小组件、锁屏、实时活动、通知和 Siri 都走这一套，
/// 与通知深链（router.pendingLightRecordOpen 等）互不覆盖。
enum GameMateRoute: Equatable {
    case today
    case ask(prompt: String?)
    case capture
    case footprint
    case actions
    case ritual
    /// 鲸的记忆中心：`gamemate://memory`
    case memory
    /// 统一动作：`gamemate://action/<id>`，由主 App 的分发器执行
    case action(id: String)
    /// 实时活动上的「完成」：完成今天那件事并结束上岛（App 内消费）
    case completeOneThing
    /// 实时活动上的「收起」：只结束上岛
    case endFocus
    /// 简报收件箱（Phase 3）：通知点击直达
    case inbox
    /// 资料库里某一篇（Phase 3）：回答里的「资料库 · 《xxx》第 4 页」点开就是它
    case knowledge(documentID: String?)
}

enum GameMateDeepLink {
    static let scheme = "gamemate"

    /// 小组件里直接用的固定链接
    static let todayURL = URL(string: "gamemate://today")!
    static let askURL = URL(string: "gamemate://ask")!
    /// 小组件专用：多带 `source=widget` 标注入口；老 `ask` 链接仍然完全可用。
    static let widgetAskURL = URL(string: "gamemate://ask?source=widget")!
    static let captureURL = URL(string: "gamemate://capture")!
    static let footprintURL = URL(string: "gamemate://footprint")!
    static let actionsURL = URL(string: "gamemate://actions")!
    static let ritualURL = URL(string: "gamemate://ritual")!
    /// 鲸的记忆中心；旧入口不再暴露，内部路由保留。
    static let memoryURL = URL(string: "gamemate://memory")!
    static let completeOneThingURL = URL(string: "gamemate://complete-one-thing")!
    static let endFocusURL = URL(string: "gamemate://end-focus")!
    /// 简报收件箱：通知深链与今天页入口卡共用这一条
    static let inboxURL = URL(string: "gamemate://inbox")!

    /// 资料库文档深链：没给 id 就只打开资料库列表
    static func knowledgeURL(documentID: String? = nil) -> URL {
        guard let documentID, !documentID.isEmpty,
              let url = URL(string: "gamemate://knowledge?id=" + documentID) else {
            return URL(string: "gamemate://knowledge")!
        }
        return url
    }

    /// 动作深链：id 保持大小写（自定义技能 id 可能含大写），只做精确查找。
    static func actionURL(id: String) -> URL? {
        URL(string: "\(scheme)://action/\(id)")
    }

    /// 解析失败返回 nil；调用方保持原页面不动，绝不因为一条坏链接切走用户。
    static func route(for url: URL) -> GameMateRoute? {
        guard url.scheme?.lowercased() == scheme else { return nil }

        // `gamemate://today` 用 host；极少数系统会传 `gamemate:today`，用 path 兜底。
        let host = (url.host ?? "").lowercased()
        let rawPath = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let path = rawPath.lowercased()
        var target = host.isEmpty ? path : host
        if target.isEmpty {
            // `gamemate:inbox` 是 opaque URL，host / path 都可能为空：退回到冒号后的部分
            let absolute = url.absoluteString
            if let colon = absolute.firstIndex(of: ":") {
                target = String(absolute[absolute.index(after: colon)...])
                    .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    .lowercased()
            }
        }
        guard !target.isEmpty else { return nil }

        // 动作 id 不做小写化：注册表按 id 精确查找。
        if target == "action" {
            guard !rawPath.isEmpty else { return nil }
            return .action(id: rawPath)
        }

        switch target {
        case "today":
            return .today
        case "ask":
            return .ask(prompt: prompt(from: url))
        case "capture":
            return .capture
        case "footprint":
            return .footprint
        case "actions":
            return .actions
        case "ritual":
            return .ritual
        case "memory":
            return .memory
        case "complete-one-thing", "complete_onething", "completeonething":
            return .completeOneThing
        case "end-focus", "endfocus":
            return .endFocus
        case "inbox":
            return .inbox
        case "knowledge":
            return .knowledge(documentID: documentID(from: url))
        default:
            return nil
        }
    }

    /// `?id=...`：资料库文档 id；没有就返回 nil（只打开列表）
    static func documentID(from url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        guard let value = components.queryItems?.first(where: { $0.name.lowercased() == "id" })?.value else {
            return nil
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// `?prompt=...` 支持中文、空格与 URL 编码；空字符串按「只打开对话」处理。
    static func prompt(from url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        guard let value = components.queryItems?.first(where: { $0.name.lowercased() == "prompt" })?.value else {
            return nil
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
