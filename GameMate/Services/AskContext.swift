import Foundation

/// 跨页上下文：主页面把「用户此刻在看什么」推给 Ask 层。
/// 只存展示所需的最少事实，不依赖任何 View。
struct AskContext: Equatable {
    struct Chip: Identifiable, Equatable {
        let id: String
        let label: String
        let icon: String
    }

    /// 当前一级页面：「今天」「探索」「足迹」
    var tab: String = ""
    /// 页面内的细分位置：「游戏资讯」「榜单」「GitHub」「日记」
    var pageDetail: String?
    /// 正在看的条目标题（文章 / 仓库 / 榜单名 / 待办）
    var itemTitle: String?
    var itemSubtitle: String?
    var itemURL: URL?
    /// 正在看的股票
    var symbol: String?
    var stockName: String?
    /// 正在看的待办
    var todoTitle: String?
    /// 正在播放的歌
    var musicTitle: String?
    /// 今日活动快照（足迹 › 状态一键注入）
    var activitySummary: String?
    var workTopic: WorkTopic?
    var itemImageURL: URL?
    var itemDocumentID: String?
    var itemStoryID: Int?

    var workSource: WorkSource? {
        let source = WorkSource(topic: workTopic, title: itemTitle, url: itemURL,
                                documentID: itemDocumentID, storyID: itemStoryID)
        return source.isEmpty ? nil : source
    }

    static let empty = AskContext()

    var isEmpty: Bool {
        tab.isEmpty && pageDetail == nil && itemTitle == nil && itemURL == nil
            && symbol == nil && todoTitle == nil && musicTitle == nil
    }

    /// Ask 顶栏的可点删上下文 chips
    var chips: [Chip] {
        var result: [Chip] = []

        if !tab.isEmpty {
            var label = tab
            if let pageDetail, !pageDetail.isEmpty { label += " · \(pageDetail)" }
            result.append(Chip(id: "tab", label: label, icon: iconForTab(tab)))
        }

        if let itemTitle, !itemTitle.isEmpty {
            result.append(Chip(id: "item", label: shortLabel(itemTitle), icon: "doc.text"))
        }

        if let symbol, !symbol.isEmpty {
            result.append(Chip(
                id: "stock",
                label: stockName.map { "\($0) \(symbol)" } ?? symbol,
                icon: "chart.line.uptrend.xyaxis"
            ))
        }

        if let todoTitle, !todoTitle.isEmpty {
            result.append(Chip(id: "todo", label: shortLabel(todoTitle), icon: "checklist"))
        }

        if let musicTitle, !musicTitle.isEmpty {
            result.append(Chip(id: "music", label: shortLabel(musicTitle), icon: "music.note"))
        }

        if let activitySummary, !activitySummary.isEmpty {
            result.append(Chip(id: "activity", label: "今日活动", icon: "figure.walk"))
        }

        return result
    }

    mutating func removeChip(_ id: String) {
        switch id {
        case "tab":
            tab = ""
            pageDetail = nil
        case "item":
            itemTitle = nil
            itemSubtitle = nil
            itemURL = nil
            itemImageURL = nil
            itemDocumentID = nil
            itemStoryID = nil
            workTopic = nil
        case "stock":
            symbol = nil
            stockName = nil
        case "todo":
            todoTitle = nil
        case "music":
            musicTitle = nil
        case "activity":
            activitySummary = nil
        default:
            break
        }
    }

    /// 注入系统提示词的中文事实；空上下文返回空数组
    var promptLines: [String] {
        var lines: [String] = []

        if !tab.isEmpty {
            var line = "用户此刻在「\(tab)」页"
            if let pageDetail, !pageDetail.isEmpty { line += "的\(pageDetail)" }
            lines.append(line)
        }

        if let itemTitle, !itemTitle.isEmpty {
            var line = "正在看：\(itemTitle)"
            if let itemSubtitle, !itemSubtitle.isEmpty { line += "（\(itemSubtitle)）" }
            if let itemURL { line += " \(itemURL.absoluteString)" }
            lines.append(line)
        }

        if let symbol, !symbol.isEmpty {
            lines.append("正在看的股票：\(stockName ?? "") \(symbol)")
        }

        if let todoTitle, !todoTitle.isEmpty {
            lines.append("正在看这条待办：\(todoTitle)")
        }

        if let musicTitle, !musicTitle.isEmpty {
            lines.append("正在播放：\(musicTitle)")
        }

        if let activitySummary, !activitySummary.isEmpty {
            lines.append("用户今天的活动快照：\n\(activitySummary)")
        }

        return lines
    }

    private func iconForTab(_ tab: String) -> String {
        switch tab {
        case "今天": return "sun.max.fill"
        case "探索": return "square.grid.2x2.fill"
        case "足迹": return "note.text"
        case "行动": return "checkmark.square.fill"
        default: return "circle.dashed"
        }
    }

    private func shortLabel(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > 16 ? String(trimmed.prefix(16)) + "…" : trimmed
    }
}
