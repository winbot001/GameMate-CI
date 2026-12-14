import SwiftUI

struct StockView: View {
    enum Segment: String, CaseIterable, Identifiable {
        case market = "行情"
        case news = "财经新闻"

        var id: String { rawValue }
    }

    @State private var segment: Segment = .market
    @Environment(StockStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var router = AppRouter.shared

    @State private var indices: [StockQuote] = []
    @State private var indexTrends: [String: [Double]] = [:]
    @State private var sectors: [StockService.Sector] = []
    @State private var watchQuotes: [StockQuote] = []
    @State private var news = NewsFeedViewModel(kind: .finance)

    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var watchError: String?
    @State private var lastUpdated: Date?

    @State private var draft = ""
    @State private var hits: [StockService.SearchHit] = []
    @State private var isSearching = false
    @State private var addError: String?
    @FocusState private var inputFocused: Bool

    @State private var sheet: SheetTarget?

    private enum SheetTarget: Identifiable {
        case detail(StockQuote)
        case reading(ReadingLink)
        case voice

        var id: String {
            switch self {
            case .detail(let quote): return "detail-" + quote.code
            case .reading(let link): return "read-" + link.id
            case .voice: return "voice"
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            addSection

            SegmentedBar(items: Segment.allCases, title: { $0.rawValue }, selection: $segment)

            switch segment {
            case .market:
                marketContent
            case .news:
                newsContent
            }
        }
        .task { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: .stockRefreshRequested)) { _ in
            Task { await reload() }
        }
        .task(id: segment) {
            if segment == .news { await news.load() }
        }
        .onChange(of: store.codes) { _, _ in
            Task { await loadWatchQuotes() }
        }
        .sheet(item: $sheet) { target in
            switch target {
            case .detail(let quote):
                StockDetailView(quote: quote)
            case .reading(let link):
                SafariView(url: link.url)
                    .ignoresSafeArea()
            case .voice:
                // 说完把话填进搜索框，命中一只就直接加进自选
                VoiceInputSheet(hint: "说出股票名称或代码，比如「贵州茅台」") { spoken in
                    draft = spoken
                    Task { await performLookup() }
                }
            }
        }
    }

    // MARK: - 行情

    private var marketContent: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            watchSection
            marketSection
            sectorSection
            flashSection
        }
    }

    private var marketSection: some View {
        SectionBox("大盘", note: lastUpdated.map { Format.relative($0) }) {
            if indices.isEmpty {
                if let errorMessage {
                    ErrorCard(message: errorMessage) {
                        Task { await reload() }
                    }
                } else {
                    LoadingView().card()
                }
            } else {
                GroupCard {
                    ForEach(Array(indices.enumerated()), id: \.element.id) { index, quote in
                        GroupRow(showDivider: index < indices.count - 1) {
                            HStack(spacing: Space.m) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(quote.name)
                                        .font(.gmBody.weight(.medium))
                                        .foregroundStyle(Theme.textPrimary)
                                    Text(quote.priceText)
                                        .font(.gmMeta)
                                        .foregroundStyle(Theme.secondaryText)
                                        .monospacedDigit()
                                }
                                Spacer(minLength: Space.s)
                                Sparkline(points: indexTrends[quote.code] ?? [], color: GainColor.of(quote.change))
                                    .frame(width: 84, height: 28)
                                Text(quote.percentText)
                                    .font(.gmMeta.weight(.semibold))
                                    .foregroundStyle(GainColor.of(quote.change))
                                    .monospacedDigit()
                                    .frame(width: 62, alignment: .trailing)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 快讯

    @ViewBuilder
    private var flashSection: some View {
        SectionBox("快讯", note: news.lastUpdated.map { Format.relative($0) }) {
            if news.isLoading && news.items.isEmpty {
                LoadingView().card()
            } else if let error = news.errorMessage, news.items.isEmpty {
                ErrorCard(message: error) {
                    Task { await news.load(force: true) }
                }
            } else if news.items.isEmpty {
                Text("暂无快讯")
                    .font(.gmBody)
                    .foregroundStyle(Theme.tertiaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card()
            } else {
                GroupCard {
                    let items = Array(news.items.prefix(3))
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        GroupRow(showDivider: index < items.count - 1) {
                            Button {
                                if let link = item.link {
                                    sheet = .reading(ReadingLink(link))
                                }
                            } label: {
                                HStack(alignment: .top, spacing: Space.s) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.title)
                                            .font(.gmBody.weight(.medium))
                                            .foregroundStyle(Theme.textPrimary)
                                            .multilineTextAlignment(.leading)
                                            .lineLimit(2)
                                        Text(Format.relative(item.publishedAt))
                                            .font(.gmMeta)
                                            .foregroundStyle(Theme.tertiaryText)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right")
                                        .font(.gmIcon(12, weight: .semibold))
                                        .foregroundStyle(Theme.tertiaryText)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 板块

    @ViewBuilder
    private var sectorSection: some View {
        if !sectors.isEmpty {
            SectionBox("板块") {
                GroupCard {
                    let top = Array(sectors.prefix(4))
                    ForEach(Array(top.enumerated()), id: \.element.id) { index, sector in
                        GroupRow(showDivider: index < top.count - 1) {
                            HStack(spacing: Space.m) {
                                Text(sector.name)
                                    .font(.gmBody.weight(.medium))
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                                Spacer(minLength: Space.s)
                                if !sector.leaderName.isEmpty {
                                    Text("领涨 \(sector.leaderName)")
                                        .font(.gmMeta)
                                        .foregroundStyle(Theme.tertiaryText)
                                        .lineLimit(1)
                                }
                                Text(percentText(sector.changePercent))
                                    .font(.gmBody.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(GainColor.of(sector.changePercent))
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 自选

    private var watchSection: some View {
        SectionBox("自选股") {
            if store.isEmpty {
                HStack(spacing: Space.s) {
                    Image(systemName: "star")
                        .foregroundStyle(Theme.tertiaryText)
                    Text("还没有自选，下面搜名字或者输代码就能加")
                        .font(.gmBody)
                        .foregroundStyle(Theme.secondaryText)
                    Spacer(minLength: 0)
                }
                .card()
            } else if watchQuotes.isEmpty && isLoading {
                LoadingView().card()
            } else if watchQuotes.isEmpty, let watchError {
                ErrorCard(message: watchError) {
                    Task { await loadWatchQuotes() }
                }
            } else {
                VStack(alignment: .leading, spacing: Space.s) {
                    GroupCard {
                        ForEach(Array(watchQuotes.enumerated()), id: \.element.id) { index, quote in
                            GroupRow(showDivider: index < watchQuotes.count - 1) {
                                SwipeRow(
                                    showsComplete: false,
                                    onComplete: {},
                                    onDelete: { store.remove(quote.code) }
                                ) {
                                    Button {
                                        sheet = .detail(quote)
                                    } label: {
                                        watchRow(quote)
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button("移出自选", role: .destructive) {
                                            store.remove(quote.code)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    if let watchError {
                        Text(watchError)
                            .font(.gmMeta)
                            .foregroundStyle(Theme.warning)
                    }
                }
            }
        }
    }

    private func watchRow(_ quote: StockQuote) -> some View {
        HStack(spacing: Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(quote.name)
                    .font(.gmBody.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(quote.code.uppercased())
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
            }
            Spacer(minLength: Space.s)
            VStack(alignment: .trailing, spacing: 2) {
                Text(quote.priceText)
                    .font(.gmBody.weight(.semibold))
                    .foregroundStyle(GainColor.of(quote.change))
                Text(quote.percentText)
                    .font(.gmMeta)
                    .foregroundStyle(GainColor.of(quote.change))
            }
            Image(systemName: "chevron.right")
                .font(.gmIcon(12, weight: .semibold))
                .foregroundStyle(Theme.tertiaryText)
        }
        .contextMenu {
            Button {
                var context = AskContext(tab: "今天", pageDetail: "自选股")
                context.symbol = quote.code
                context.stockName = quote.name
                // 股票页本身在 sheet 里：先收起 sheet，再由根视图全屏打开对话，避免两个模态互相顶。
                dismiss()
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    ConversationRouter.open(.pageEntry(
                        prompt: "\(quote.name)今天为什么这样走？接下来要关注什么？",
                        autoSend: true,
                        context: context
                    ))
                }
            } label: {
                Label("问鲸", systemImage: "sparkles")
            }
        }
    }

    // MARK: - 添加

    private var addSection: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                HeaderIconButton(systemName: "waveform", iconSize: 26) {
                    sheet = .voice
                }
                .accessibilityLabel("语音搜索股票")

                TextField("搜名字或代码", text: $draft)
                    .font(.gmBody)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .focused($inputFocused)
                    .onSubmit {
                        inputFocused = false
                        Task { await performLookup() }
                    }
                    .padding(.horizontal, Space.m)
                    .padding(.vertical, Space.s)
                    .background {
                        Color.clear
                            .softInset(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                Button {
                    Task { await performLookup() }
                } label: {
                    Group {
                        if isSearching {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("添加")
                                .font(.gmControl)
                        }
                    }
                    .foregroundStyle(Theme.onAccent)
                    .frame(width: 62, height: 38)
                    .background(Capsule().fill(GlassSoft.selectionGradient))
                }
                .buttonStyle(.plain)
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || isSearching)
            }

            if let addError {
                Text(addError)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.warning)
            }

            if !hits.isEmpty {
                GroupCard {
                    ForEach(Array(hits.enumerated()), id: \.element.id) { index, hit in
                        GroupRow(showDivider: index < hits.count - 1) {
                            Button {
                                add(hit)
                            } label: {
                                HStack(spacing: Space.s) {
                                    Image(systemName: "plus.circle.fill")
                                        .foregroundStyle(Theme.accentText)
                                    Text(hit.name)
                                        .font(.gmBody.weight(.medium))
                                        .foregroundStyle(Theme.textPrimary)
                                    Text(hit.code.uppercased())
                                        .font(.gmMeta)
                                        .foregroundStyle(Theme.tertiaryText)
                                    Spacer(minLength: 0)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        // 边打边搜：输入停顿 300ms 再发请求，避免每敲一个字都查一次
        .task(id: draft) {
            let query = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else {
                hits = []
                addError = nil
                return
            }
            guard query.contains(where: { !$0.isNumber }) else {
                hits = []
                return
            }
            addError = nil
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }

            isSearching = true
            defer { isSearching = false }
            do {
                let found = try await StockService.search(query)
                guard !Task.isCancelled else { return }
                hits = found
                if found.isEmpty {
                    addError = "没搜到「\(query)」，换个名字试试"
                }
            } catch {
                guard !Task.isCancelled else { return }
                addError = FriendlyError.text(error)
            }
        }
    }

    /// 纯数字直接加；有汉字就去搜索，让用户点一下
    private func performLookup() async {
        addError = nil
        let input = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }

        if input.allSatisfy({ $0.isNumber }) {
            if let code = StockService.normalize(input) {
                finishAdd(code)
            } else {
                addError = StockError.badCode.errorDescription
            }
            return
        }

        // 列表已经出来了就让用户自己点，只有一个候选才替他们加
        if hits.count == 1 {
            finishAdd(hits[0].code)
            return
        }
        if !hits.isEmpty {
            inputFocused = false
            return
        }

        isSearching = true
        defer { isSearching = false }
        let found = (try? await StockService.search(input)) ?? []
        if found.isEmpty {
            addError = "没搜到「\(input)」，换个名字试试"
        } else if found.count == 1 {
            finishAdd(found[0].code)
        } else {
            hits = found
            inputFocused = false
        }
    }

    private func add(_ hit: StockService.SearchHit) {
        finishAdd(hit.code)
    }

    private func finishAdd(_ code: String) {
        if let message = store.add(code) {
            addError = message
        } else {
            inputFocused = false
            draft = ""
            hits = []
            Task { await loadWatchQuotes() }
        }
    }

    // MARK: - 新闻

    @ViewBuilder
    private var newsContent: some View {
        if news.isLoading && news.items.isEmpty {
            LoadingView().card()
        } else if let error = news.errorMessage, news.items.isEmpty {
            ErrorCard(message: error) {
                Task { await news.load(force: true) }
            }
        } else if news.items.isEmpty {
            EmptyStateView(icon: "newspaper", title: "暂时没有财经新闻")
                .card()
        } else {
            VStack(alignment: .leading, spacing: Space.l) {
                ForEach(newsGroups) { group in
                    VStack(alignment: .leading, spacing: Space.s) {
                        Text(group.id)
                            .font(.gmSection)
                            .foregroundStyle(Theme.secondaryText)
                            .padding(.leading, 2)

                        LazyVGrid(
                            columns: [
                                GridItem(.flexible(), spacing: Space.m),
                                GridItem(.flexible(), spacing: Space.m)
                            ],
                            spacing: Space.m
                        ) {
                            ForEach(group.items) { item in
                                newsCard(item)
                            }
                        }
                    }
                }
            }
        }
    }

    /// 按天分组，两列卡片，不再一整条竖排
    private struct NewsGroup: Identifiable {
        let id: String
        let items: [NewsItem]
    }

    private var newsGroups: [NewsGroup] {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"

        var order: [String] = []
        var buckets: [String: [NewsItem]] = [:]

        for item in news.items {
            let date = item.publishedAt ?? Date()
            let key: String
            if calendar.isDateInToday(date) {
                key = "今天"
            } else if calendar.isDateInYesterday(date) {
                key = "昨天"
            } else {
                key = formatter.string(from: date)
            }
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(item)
        }

        return order.map { NewsGroup(id: $0, items: buckets[$0] ?? []) }
    }

    private func newsCard(_ item: NewsItem) -> some View {
        Button {
            if let link = item.link { sheet = .reading(ReadingLink(link)) }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(item.title)
                    .font(.gmControl)
                    .foregroundStyle(Theme.textPrimary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)

                HStack(spacing: 6) {
                    Text(item.source)
                        .font(.gmMeta.weight(.medium))
                        .foregroundStyle(Theme.accentText)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(Format.relative(item.publishedAt))
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
            .glassRow(padding: Space.m, corner: 14)
        }
        .buttonStyle(.plain)
    }

    // MARK: - 数据

    @MainActor
    private func reload() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            indices = try await StockService.quotes(for: StockService.indexCodes)
            lastUpdated = Date()
        } catch {
            errorMessage = FriendlyError.text(error)
        }

        if let list = try? await StockService.sectors() {
            sectors = list
        }

        Task { await loadIndexTrends() }
        if news.items.isEmpty && !news.isLoading {
            Task { await news.load() }
        }

        await loadWatchQuotes()
    }

    private func loadIndexTrends() async {
        let codes = indices.map(\.code)
        guard !codes.isEmpty else { return }

        await withTaskGroup(of: (String, [Double]).self) { group in
            for code in codes {
                group.addTask {
                    let points = (try? await StockService.trend(code: code, points: 28, timeout: 6)) ?? []
                    return (code, points)
                }
            }

            var result: [String: [Double]] = [:]
            for await (code, points) in group {
                result[code] = points
            }
            indexTrends = result
        }
    }

    private func loadWatchQuotes() async {
        guard !store.codes.isEmpty else {
            watchQuotes = []
            return
        }
        do {
            watchQuotes = try await StockService.quotes(for: store.codes)
            watchError = nil
        } catch {
            watchError = FriendlyError.text(error)
        }
    }

    private func percentText(_ value: Double) -> String {
        let sign = value > 0 ? "+" : ""
        return "\(sign)\(String(format: "%.2f", value))%"
    }
}

// MARK: - 迷你走势

private struct Sparkline: View {
    let points: [Double]
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            if points.count > 1, let low = points.min(), let high = points.max() {
                let span = high - low
                Path { path in
                    for (index, value) in points.enumerated() {
                        let x = proxy.size.width * CGFloat(index) / CGFloat(points.count - 1)
                        let ratio = span == 0 ? 0.5 : (value - low) / span
                        let y = proxy.size.height * (1 - CGFloat(ratio))
                        if index == 0 {
                            path.move(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                }
                .stroke(color, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

// MARK: - 个股详情
/// 个股资料 5 分钟缓存：同一只股票反复打开时先出内容，再后台刷新
@MainActor
private final class StockDetailCache {
    static let shared = StockDetailCache()
    private var entries: [String: (data: StockDetailData, at: Date)] = [:]
    private let ttl: TimeInterval = 300

    func get(_ code: String) -> StockDetailData? {
        guard let entry = entries[code], Date().timeIntervalSince(entry.at) < ttl else {
            entries[code] = nil
            return nil
        }
        return entry.data
    }

    func set(_ code: String, _ data: StockDetailData) {
        entries[code] = (data, Date())
        if entries.count > 20 {
            for key in Array(entries.keys) {
                if let entry = entries[key], Date().timeIntervalSince(entry.at) >= ttl {
                    entries[key] = nil
                }
            }
        }
    }

    func remove(_ code: String) {
        entries[code] = nil
    }
}


struct StockDetailView: View {
    private enum DetailTab: String, CaseIterable, Identifiable, Hashable {
        case overview = "概况"
        case operation = "经营"
        case holders = "股东"
        case industry = "行业"

        var id: String { rawValue }
    }

    let quote: StockQuote

    @Environment(\.dismiss) private var dismiss
    @Environment(StockStore.self) private var stockStore
    @State private var flow: StockService.MoneyFlow?
    @State private var details: StockDetailData?
    @State private var loadingDetails = true
    @State private var tab: DetailTab = .overview
    @State private var detent: PresentationDetent = .large

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.m) {
                        header
                        if let flow {
                            flowCard(flow)
                        }

                        if loadingDetails {
                            LoadingView().card()
                        } else if let details, hasDetailContent(details) {
                            SegmentedBar(
                                items: DetailTab.allCases,
                                title: { $0.rawValue },
                                selection: $tab
                            )
                            .id("detailTabs")
                            detailTabContent(details)
                        } else {
                            ErrorCard(message: "公司资料暂时没有拿到，稍后再试") {
                                Task { await reload() }
                            }
                        }

                        Text("行情与资金数据来自腾讯财经、新浪财经，公司资料来自东方财富，可能有延迟")
                            .font(.gmMeta)
                            .foregroundStyle(Theme.tertiaryText)
                            .padding(.top, Space.xs)
                    }
                    .padding(Space.l)
                }
                .scrollIndicators(.hidden)
                .refreshable { await reload() }
                .onChange(of: tab) { _, _ in
                    // 切换页签时回到页签栏，避免停在上一页的滚动位置
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("detailTabs", anchor: .top)
                    }
                }
                .background(AppBackground())
                .navigationTitle(quote.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            toggleWatch()
                        } label: {
                            Image(systemName: isWatched ? "star.fill" : "star")
                                .foregroundStyle(isWatched ? Theme.orange : Theme.accentText)
                        }
                        .accessibilityLabel(isWatched ? "移出自选" : "加入自选")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("关闭") { dismiss() }
                    }
                }
                .task { await loadFlow() }
                .task { await loadDetails() }
            }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationCornerRadius(GlassSoft.rSheet)
        .presentationDragIndicator(.visible)
    }

    private var isWatched: Bool {
        stockStore.codes.contains(quote.code)
    }

    @MainActor
    private func toggleWatch() {
        if isWatched {
            stockStore.remove(quote.code)
        } else {
            _ = stockStore.add(quote.code)
        }
    }

    @MainActor
    private func loadFlow() async {
        flow = try? await StockService.moneyFlow(code: quote.code)
    }

    @MainActor
    private func loadDetails(force: Bool = false) async {
        if !force, let cached = StockDetailCache.shared.get(quote.code) {
            details = cached
            loadingDetails = false
            return
        }
        loadingDetails = true
        let data = await StockService.detail(code: quote.code)
        details = data
        StockDetailCache.shared.set(quote.code, data)
        loadingDetails = false
    }

    @MainActor
    private func reload() async {
        StockDetailCache.shared.remove(quote.code)
        await loadFlow()
        await loadDetails(force: true)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(quote.code.uppercased())
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
                Text(quote.priceText)
                    .scaledHeroText()
                    .foregroundStyle(color)
                HStack(spacing: Space.s) {
                    Text(quote.changeText)
                    Text(quote.percentText)
                }
                .font(.gmSection)
                .foregroundStyle(color)
                .monospacedDigit()

                if !quote.time.isEmpty {
                    Text("更新于 \(quote.time)")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                }
            }

            divider

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: Space.m),
                    GridItem(.flexible(), spacing: Space.m),
                    GridItem(.flexible(), spacing: Space.m)
                ],
                spacing: Space.m
            ) {
                statCell("今开", String(format: "%.2f", quote.open))
                statCell("昨收", String(format: "%.2f", quote.previousClose))
                statCell("最高", String(format: "%.2f", quote.high))
                statCell("最低", String(format: "%.2f", quote.low))
                statCell("成交量", volumeText(quote.volume))
                statCell("成交额", turnoverText(quote.turnover))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func statCell(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.gmMeta)
                .foregroundStyle(Theme.tertiaryText)
            Text(value)
                .font(.gmBody.weight(.medium))
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func volumeText(_ value: Double) -> String {
        if value >= 10_000 {
            return String(format: "%.1f万手", value / 10_000)
        }
        return String(format: "%.0f手", value)
    }

    private func turnoverText(_ value: Double) -> String {
        // quote.turnover 单位是万元
        if value >= 10_000 {
            return String(format: "%.2f亿", value / 10_000)
        }
        return String(format: "%.0f万", value)
    }

    private func flowCard(_ flow: StockService.MoneyFlow) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline) {
                Text("资金动向")
                    .font(.gmSection)
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Text(moneyText(flow.mainNet))
                    .font(.gmBody.weight(.bold))
                    .foregroundStyle(moneyColor(flow.mainNet))
                    .monospacedDigit()
            }

            HStack(spacing: Space.s) {
                flowChip("超大单", flow.superNet)
                flowChip("大单", flow.bigNet)
                flowChip("中单", flow.mediumNet)
                flowChip("小单", flow.smallNet)
            }
        }
        .card()
    }

    private func flowChip(_ title: String, _ value: Double) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.gmMeta)
                .foregroundStyle(Theme.tertiaryText)
            Text(moneyText(value))
                .font(.gmMeta.weight(.semibold))
                .foregroundStyle(moneyColor(value))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .background {
            Color.clear
                .softInset(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func hasDetailContent(_ data: StockDetailData) -> Bool {
        data.company != nil
            || !data.metrics.isEmpty
            || data.business != nil
            || !data.performance.isEmpty
            || !data.events.isEmpty
            || data.shareholders != nil
            || data.industry != nil
    }

    @ViewBuilder
    private func detailTabContent(_ data: StockDetailData) -> some View {
        switch tab {
        case .overview:
            if !data.events.isEmpty {
                eventsCard(data.events)
            }
            if !data.metrics.isEmpty {
                metricsCard(data.metrics, report: data.metricReport)
            }
            if let company = data.company {
                companyCard(company)
            }
            if data.events.isEmpty && data.metrics.isEmpty && data.company == nil {
                emptyTabCard("概况")
            }

        case .operation:
            if let business = data.business {
                businessCard(business)
            }
            if !data.performance.isEmpty {
                performanceCard(data.performance)
            }
            if data.business == nil && data.performance.isEmpty {
                emptyTabCard("经营")
            }

        case .holders:
            if let holders = data.shareholders {
                shareholdersCard(holders)
            } else {
                emptyTabCard("股东")
            }

        case .industry:
            if let industry = data.industry {
                industryCard(industry)
            } else {
                emptyTabCard("行业")
            }
        }
    }

    private func emptyTabCard(_ title: String) -> some View {
        Text("\(title)资料暂时没有")
            .font(.gmBody)
            .foregroundStyle(Theme.tertiaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
    }

    private func detailCard<Content: View>(
        _ title: String,
        subtitle: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(title)
                    .font(.gmSection)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                }
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func eventsCard(_ events: [StockEvent]) -> some View {
        detailCard("大事提醒") {
            VStack(spacing: 0) {
                ForEach(Array(events.enumerated()), id: \.element.id) { index, event in
                    HStack(alignment: .top, spacing: Space.m) {
                        Text(event.date)
                            .font(.gmMeta)
                            .foregroundStyle(Theme.tertiaryText)
                            .monospacedDigit()
                            .frame(width: 44, alignment: .leading)
                        Text(event.title)
                            .font(.gmBody)
                            .foregroundStyle(Theme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 7)
                    if index < events.count - 1 { divider }
                }
            }
        }
    }

    private func metricsCard(_ metrics: [StockMetric], report: String) -> some View {
        detailCard("主要指标", subtitle: report) {
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: Space.s),
                    GridItem(.flexible(), spacing: Space.s)
                ],
                spacing: Space.s
            ) {
                ForEach(metrics) { metric in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(metric.name)
                            .font(.gmMeta)
                            .foregroundStyle(Theme.secondaryText)
                        Text(metric.value)
                            .font(.gmBody.weight(.semibold))
                            .foregroundStyle(metric.change.map { GainColor.of($0) } ?? Theme.textPrimary)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background {
                        Color.clear
                            .softControl(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
            }
        }
    }

    private func companyCard(_ company: StockCompany) -> some View {
        let rows: [(String, String)] = [
            ("公司全称", company.name),
            ("所属行业", company.industry),
            ("成立 / 上市", [company.founded, company.listed].filter { !$0.isEmpty }.joined(separator: " / ")),
            ("董事长", company.chairman),
            ("员工", company.employees > 0 ? "\(company.employees) 人" : ""),
            ("注册资本", company.registeredCapital > 0 ? capitalText(company.registeredCapital) : ""),
            ("官网", company.website)
        ].filter { !$0.1.isEmpty }

        return detailCard("公司简介") {
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    infoRow(row.0, row.1)
                    if index < rows.count - 1 { divider }
                }

                if !company.profile.isEmpty {
                    if !rows.isEmpty { divider }
                    ExpandableText(text: company.profile, collapsedLines: 4)
                        .padding(.top, 8)
                }
            }
        }
    }

    private func businessCard(_ business: StockBusiness) -> some View {
        detailCard("经营分析", subtitle: business.reportDate) {
            VStack(alignment: .leading, spacing: Space.s) {
                if !business.review.isEmpty {
                    ExpandableText(text: business.review, collapsedLines: 5)
                }
                if !business.products.isEmpty {
                    segmentBlock("按产品", business.products)
                }
                if !business.regions.isEmpty {
                    segmentBlock("按地区", business.regions)
                }
                if !business.scope.isEmpty {
                    Text("经营范围")
                        .font(.gmSection)
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.top, 4)
                    ExpandableText(text: business.scope, collapsedLines: 3)
                }
            }
        }
    }

    private func segmentBlock(_ title: String, _ items: [StockSegment]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.gmSection)
                .foregroundStyle(Theme.secondaryText)

            ForEach(items) { item in
                HStack(spacing: Space.s) {
                    Text(item.name)
                        .font(.gmBody)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: Space.s)
                    Text(amountText(item.income))
                        .font(.gmMeta)
                        .foregroundStyle(Theme.secondaryText)
                        .monospacedDigit()
                    Text(String(format: "%.1f%%", item.ratio))
                        .font(.gmMeta.weight(.semibold))
                        .foregroundStyle(Theme.accentText)
                        .monospacedDigit()
                        .frame(width: 52, alignment: .trailing)
                }
            }
        }
        .padding(.top, 4)
    }

    private func performanceCard(_ items: [StockYearPerformance]) -> some View {
        detailCard("业绩趋势") {
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    HStack(alignment: .center, spacing: Space.m) {
                        HStack(spacing: 4) {
                            Text(String(item.year))
                                .font(.gmBody.weight(.semibold))
                                .foregroundStyle(Theme.textPrimary)
                                .monospacedDigit()
                            if item.isEstimate {
                                Text("E")
                                    .font(.gmMicroBadge)
                                    .foregroundStyle(Theme.accentText)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Theme.accentSoft))
                            }
                        }
                        .frame(width: 66, alignment: .leading)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("营收 \(amountText(item.revenue))")
                                .font(.gmBody.weight(.medium))
                                .foregroundStyle(Theme.textPrimary)
                            Text("净利 \(amountText(item.profit))")
                                .font(.gmMeta)
                                .foregroundStyle(Theme.secondaryText)
                        }

                        Spacer(minLength: Space.s)

                        VStack(alignment: .trailing, spacing: 2) {
                            Text(String(format: "ROE %.2f%%", item.roe))
                                .font(.gmMeta)
                                .foregroundStyle(Theme.secondaryText)
                            Text(String(format: "EPS %.2f", item.eps))
                                .font(.gmMeta)
                                .foregroundStyle(Theme.tertiaryText)
                        }
                    }
                    .padding(.vertical, 7)
                    if index < items.count - 1 { divider }
                }
            }
        }
    }

    private func shareholdersCard(_ holders: StockShareholderInfo) -> some View {
        let rows: [(String, String)] = [
            ("股东户数", holders.count > 0 ? holderCountText(holders.count) : ""),
            ("较上期", holders.countChange != 0 ? String(format: "%+.2f%%", holders.countChange) : ""),
            ("筹码集中度", holders.focus),
            ("实际控制人", holders.controller),
            ("十大股东 / 其他流通", String(format: "%.2f%% / %.2f%%", holders.topRatio, holders.otherFloatRatio))
        ].filter { !$0.1.isEmpty }

        return detailCard("股本股东") {
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    infoRow(row.0, row.1)
                    if index < rows.count - 1 { divider }
                }

                if !holders.top.isEmpty {
                    if !rows.isEmpty { divider }
                    Text("前五大流通股东")
                        .font(.gmSection)
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.top, 8)

                    ForEach(Array(holders.top.enumerated()), id: \.element.id) { index, holder in
                        HStack(alignment: .top, spacing: Space.s) {
                            Text("\(index + 1)")
                                .font(.gmMeta)
                                .foregroundStyle(Theme.tertiaryText)
                                .frame(width: 16, alignment: .leading)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(holder.name)
                                    .font(.gmBody)
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                                if !holder.change.isEmpty {
                                    Text(holder.change)
                                        .font(.gmMeta)
                                        .foregroundStyle(Theme.tertiaryText)
                                }
                            }
                            Spacer(minLength: Space.s)
                            Text(String(format: "%.2f%%", holder.ratio))
                                .font(.gmBody.weight(.medium))
                                .foregroundStyle(Theme.textPrimary)
                                .monospacedDigit()
                        }
                        .padding(.vertical, 6)
                        if index < holders.top.count - 1 { divider }
                    }
                }
            }
        }
    }

    private func industryCard(_ industry: StockIndustryComparison) -> some View {
        detailCard("行业对比", subtitle: industry.industry) {
            VStack(spacing: 0) {
                compareRow("市盈率", stock: industry.pe, average: industry.industryPE, unit: "")
                divider
                compareRow("市净率", stock: industry.pb, average: industry.industryPB, unit: "")
                divider
                compareRow("ROE", stock: industry.roe, average: industry.industryROE, unit: "%")
                divider
                compareRow("净利率", stock: industry.netMargin, average: industry.industryNetMargin, unit: "%")

                if industry.capRank > 0 || industry.revenueRank > 0 || industry.profitRank > 0 {
                    divider
                    HStack(spacing: Space.s) {
                        Text("行业排名")
                            .font(.gmBody)
                            .foregroundStyle(Theme.secondaryText)
                        Spacer(minLength: Space.s)
                        Text(rankText(industry))
                            .font(.gmMeta.weight(.semibold))
                            .foregroundStyle(Theme.accentText)
                            .multilineTextAlignment(.trailing)
                    }
                    .padding(.vertical, 8)
                }

                if !industry.peers.isEmpty {
                    divider
                    Text("同业对比")
                        .font(.gmSection)
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.top, 8)

                    ForEach(Array(industry.peers.enumerated()), id: \.element.id) { index, peer in
                        HStack(alignment: .center, spacing: Space.s) {
                            Text(peer.name)
                                .font(.gmBody)
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: Space.s)
                            VStack(alignment: .trailing, spacing: 1) {
                                Text("市值 \(amountText(peer.marketCap))")
                                    .font(.gmMeta)
                                    .foregroundStyle(Theme.secondaryText)
                                    .monospacedDigit()
                                Text("净利 \(amountText(peer.profit))")
                                    .font(.gmMeta)
                                    .foregroundStyle(Theme.tertiaryText)
                                    .monospacedDigit()
                            }
                        }
                        .padding(.vertical, 6)
                        if index < industry.peers.count - 1 { divider }
                    }
                }
            }
        }
    }

    private func compareRow(_ label: String, stock: Double, average: Double, unit: String) -> some View {
        HStack(spacing: Space.s) {
            Text(label)
                .font(.gmBody)
                .foregroundStyle(Theme.secondaryText)
            Spacer(minLength: Space.s)
            Text(compareText(stock, unit: unit))
                .font(.gmBody.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
            Text("行业 \(compareText(average, unit: unit))")
                .font(.gmMeta)
                .foregroundStyle(Theme.tertiaryText)
                .monospacedDigit()
        }
        .padding(.vertical, 8)
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: Space.m) {
            Text(label)
                .font(.gmBody)
                .foregroundStyle(Theme.secondaryText)
            Spacer(minLength: Space.m)
            Text(value)
                .font(.gmBody.weight(.medium))
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 7)
    }

    private func compareText(_ value: Double, unit: String) -> String {
        unit == "%" ? String(format: "%.2f%%", value) : String(format: "%.2f", value)
    }

    private func rankText(_ industry: StockIndustryComparison) -> String {
        var parts: [String] = []
        if industry.capRank > 0 { parts.append("市值 #\(industry.capRank)") }
        if industry.revenueRank > 0 { parts.append("营收 #\(industry.revenueRank)") }
        if industry.profitRank > 0 { parts.append("净利 #\(industry.profitRank)") }
        return parts.joined(separator: " · ")
    }

    private func holderCountText(_ count: Int) -> String {
        if count >= 10_000 {
            return String(format: "%.2f 万户", Double(count) / 10_000)
        }
        return "\(count) 户"
    }

    private func capitalText(_ value: Double) -> String {
        // 东方财富的注册资本单位是万元
        String(format: "%.2f 亿元", value / 10_000)
    }

    private func amountText(_ value: Double) -> String {
        let sign = value < 0 ? "-" : ""
        let magnitude = abs(value)
        if magnitude >= 100_000_000 {
            return sign + String(format: "%.2f亿", magnitude / 100_000_000)
        }
        if magnitude >= 10_000 {
            return sign + String(format: "%.2f万", magnitude / 10_000)
        }
        return sign + String(format: "%.0f", magnitude)
    }

    private var divider: some View {
        Rectangle()
            .fill(Theme.stroke.opacity(0.5))
            .frame(height: 1)
            .padding(.leading, Space.l)
    }

    private func moneyText(_ value: Double) -> String {
        let sign = value > 0 ? "+" : (value < 0 ? "-" : "")
        let magnitude = abs(value)
        if magnitude >= 100_000_000 {
            return "\(sign)\(String(format: "%.2f", magnitude / 100_000_000))亿"
        }
        if magnitude >= 10_000 {
            return "\(sign)\(String(format: "%.0f", magnitude / 10_000))万"
        }
        return "\(sign)\(String(format: "%.0f", magnitude))"
    }

    private func moneyColor(_ value: Double) -> Color {
        value == 0 ? Theme.secondaryText : GainColor.of(value)
    }

    private var color: Color {
        quote.isUp || quote.isDown ? GainColor.of(quote.change) : Theme.textPrimary
    }
}
private struct ExpandableText: View {
    let text: String
    let collapsedLines: Int

    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text)
                .font(.gmBody)
                .foregroundStyle(Theme.secondaryText)
                .lineSpacing(3)
                .lineLimit(expanded ? nil : collapsedLines)
                .fixedSize(horizontal: false, vertical: true)

            Button(expanded ? "收起" : "展开") {
                withAnimation(.snappy) {
                    expanded.toggle()
                }
            }
            .font(.gmMeta.weight(.semibold))
            .foregroundStyle(Theme.accentText)
        }
    }
}

extension Notification.Name {
    static let stockRefreshRequested = Notification.Name("gm.stock.refresh")
}
