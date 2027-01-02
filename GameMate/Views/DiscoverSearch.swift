import Foundation

/// 探索页本地过滤（保留给单测与后续可能的筛选复用；探索页界面已不提供搜索框）。
struct DiscoverFilter {
    private let term: String
    var isEmpty: Bool { term.isEmpty }

    init(_ query: String) {
        term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func matches(_ fields: String...) -> Bool {
        isEmpty || fields.contains { $0.localizedStandardContains(term) }
    }

    func news(_ items: [NewsItem]) -> [NewsItem] {
        items.filter { matches($0.title, $0.summary, $0.source) }
    }

    func repos(_ items: [TrendingRepo]) -> [TrendingRepo] {
        items.filter { matches($0.fullName, $0.description, $0.language ?? "") }
    }

    func apps(_ items: [AppRankItem]) -> [AppRankItem] {
        items.filter { matches($0.name, $0.developer) }
    }

    func steam(_ items: [SteamItem]) -> [SteamItem] {
        items.filter { matches($0.name) }
    }

    func topics(_ items: [HotTopic]) -> [HotTopic] {
        items.filter { matches($0.title, $0.detail) }
    }
}
