import SwiftUI

/// 文库：按书分组浏览，可按类别筛选、按正文或出处搜索
struct QuoteLibraryView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var category: DailyQuote.Category?
    @State private var query = ""

    private struct Row: Identifiable {
        let id: String
        let title: String?
        let count: Int
        let quote: DailyQuote?
    }

    private var quotes: [DailyQuote] {
        var list = DailyQuotes.all
        if let category {
            list = list.filter { $0.category == category }
        }
        if !query.isEmpty {
            list = list.filter {
                $0.text.localizedCaseInsensitiveContains(query)
                    || $0.source.localizedCaseInsensitiveContains(query)
            }
        }
        return list
    }

    /// 按出处分组，句数多的书排前面；同样多的按第一次出现的顺序
    private var rows: [Row] {
        var order: [String] = []
        var buckets: [String: [DailyQuote]] = [:]

        for quote in quotes {
            let book = bookName(quote)
            if buckets[book] == nil { order.append(book) }
            buckets[book, default: []].append(quote)
        }

        let sorted = order.enumerated().sorted { left, right in
            let leftCount = buckets[left.element]?.count ?? 0
            let rightCount = buckets[right.element]?.count ?? 0
            return leftCount == rightCount ? left.offset < right.offset : leftCount > rightCount
        }.map(\.element)

        var result: [Row] = []
        for book in sorted {
            let items = buckets[book] ?? []
            result.append(Row(id: "h-\(book)", title: book, count: items.count, quote: nil))
            for quote in items {
                result.append(Row(id: "q-\(quote.id)", title: nil, count: 0, quote: quote))
            }
        }
        return result
    }

    private var bookCount: Int {
        Set(quotes.map(bookName)).count
    }

    /// 「《论语·学而》」归到「《论语》」；作者署名的归到作者名下。
    /// 名人名句有明确作品就按作品归类，没有就按作者归类。
    private func bookName(_ quote: DailyQuote) -> String {
        let source = quote.source
        if quote.category == .famousQuotes {
            if let start = source.firstIndex(of: "《"),
               let end = source[start...].firstIndex(of: "》") {
                return String(source[start...end])
            }
            return source
        }
        for author in ["毛泽东", "王阳明", "朱熹", "马克·吐温"] where source.hasPrefix(author) {
            return author
        }
        if source.hasPrefix("《毛泽东选集") {
            return "毛泽东"
        }
        if source.hasPrefix("《") {
            if let dot = source.range(of: "·") {
                return source[source.startIndex..<dot.lowerBound] + "》"
            }
            return source
        }
        return quote.category == .world ? "海外名篇" : "诗词名篇"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.m) {
                    searchField
                    categoryRow

                    if quotes.isEmpty {
                        EmptyStateView(
                            icon: "text.book.closed",
                            title: "没有找到相关的句子",
                            message: "换个关键词，或者切回「全部」"
                        )
                        .card()
                    } else {
                        Text("共 \(quotes.count) 句 · \(bookCount) 种出处")
                            .font(.gmMeta)
                            .foregroundStyle(Theme.tertiaryText)

                        ForEach(rows) { row in
                            if let quote = row.quote {
                                quoteCard(quote)
                            } else if let title = row.title {
                                Text("\(title) · \(row.count) 句")
                                    .font(.gmMeta.weight(.semibold))
                                    .foregroundStyle(Theme.secondaryText)
                                    .padding(.top, Space.s)
                            }
                        }
                    }
                }
                .padding(.horizontal, Space.l)
                .padding(.top, Space.s)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardOnTap()
            .background(AppBackground())
            .navigationTitle("文库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "magnifyingglass")
                .font(.gmIcon(15, weight: .medium))
                .foregroundStyle(Theme.tertiaryText)
            TextField("搜句子或书名", text: $query)
                .font(.gmBody)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.tertiaryText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .background {
            Color.clear
                .softInset(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private var categoryRow: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Space.s) {
                chip("全部", isOn: category == nil) { category = nil }
                ForEach(DailyQuote.Category.allCases) { item in
                    chip(item.rawValue, isOn: category == item) { category = item }
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    private func chip(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.gmMeta.weight(.medium))
                .foregroundStyle(isOn ? Theme.onAccent : Theme.textPrimary)
                .padding(.horizontal, Space.m)
                .padding(.vertical, 7)
                .background(Capsule().fill(isOn ? Theme.accent : Theme.cardHigh))
        }
        .buttonStyle(.plain)
    }

    private func quoteCard(_ quote: DailyQuote) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("「\(quote.text)」")
                .font(.gmSerif(17).weight(.medium))
                .lineSpacing(6)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            HStack(spacing: Space.s) {
                Text("—— \(quote.source)")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.secondaryText)
                Spacer(minLength: 0)
                Text(quote.category.rawValue)
                    .font(.gmMeta.weight(.medium))
                    .foregroundStyle(Theme.accentText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Theme.accentAlt.opacity(0.12)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}
