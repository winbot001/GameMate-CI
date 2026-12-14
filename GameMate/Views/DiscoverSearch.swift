import SwiftUI

struct DiscoverSearchField: View {
    @Binding var query: String
    let scope: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.secondaryText)
                .accessibilityHidden(true)
            TextField(scope == "全部" ? "搜索推荐内容" : "搜索\(scope)", text: $query)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .focused($focused)
                .onSubmit { focused = false }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.leading, Space.m)
        .frame(minHeight: 44)
        .background(Theme.surface, in: Capsule())
    }
}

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
