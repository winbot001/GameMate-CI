import SwiftUI
import UIKit

// MARK: - 卡片通用零件

/// 卡内动作条：卡片自己带「下一步」，用户不用再打字
struct CardActionButton: View {
    let title: String
    var icon: String? = nil
    var destructive: Bool = false
    var filled: Bool = false
    /// 窄卡里用紧凑尺寸：11pt + 更小 padding，文字整行完整不截字
    var compact: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: compact ? 3 : 4) {
                if let icon {
                    Image(systemName: icon)
                        .font(.gmIcon(compact ? 9 : 10, weight: .bold))
                }
                Text(title)
                    .font(compact ? Font.gmCompactControl : Font.gmControl)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, compact ? 8 : 10)
            .padding(.vertical, compact ? 5 : 6)
            .background {
                if filled {
                    Capsule().fill(GlassSoft.selectionGradient)
                } else {
                    Capsule().fill(tint.opacity(0.10))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var tint: Color {
        if destructive { return Theme.coral }
        return Theme.accent
    }

    private var foreground: Color {
        if filled { return Theme.onAccent }
        return tint
    }
}

/// 卡片标题行：左边小标题，右边脚注（时间、来源）
struct CardHeader: View {
    let title: String
    var note: String? = nil
    var icon: String? = nil

    var body: some View {
        HStack(spacing: Space.s) {
            if let icon {
                Image(systemName: icon)
                    .font(.gmIcon(12, weight: .semibold))
                    .foregroundStyle(Theme.accentText)
            }
            Text(title)
                .font(.gmCardTitle)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
            Spacer(minLength: 0)
            if let note {
                Text(note)
                    .font(.gmNumeric(13, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
            }
        }
    }
}

/// 卡片底部的动作行
struct CardActions<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Theme.line)
                .frame(height: 0.5)
                .padding(.top, Space.s)
            HStack(spacing: Space.s) {
                content
                Spacer(minLength: 0)
            }
            .padding(.top, Space.s)
        }
    }
}

/// 卡片里「存为待办」这类轻操作：写本地 + 出收据（4 秒可撤销）
@MainActor
enum CardQuickActions {
    static func saveTodo(title: String, notes: String?, todos: TodoStore) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var item = TodoItem()
        item.title = trimmed.count > 60 ? String(trimmed.prefix(60)) : trimmed
        item.notes = notes ?? ""
        todos.add(item)
        ActionReceiptStore.shared.record(
            action: "todo.add",
            target: item.title,
            summary: "新建待办「\(item.title)」",
            payload: .removeTodo(item.id)
        )
    }

    static func ask(_ prompt: String?, context: AskContext, autoSend: Bool = false) {
        ConversationRouter.open(.pageEntry(prompt: prompt, autoSend: autoSend, context: context))
    }
}

// MARK: - 1 · 行情卡

struct StockCardView: View {
    let card: StockCard

    @State private var router = AppRouter.shared
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: card.title, note: card.footnote, icon: "chart.line.uptrend.xyaxis")
                .padding(.horizontal, Space.m)
                .padding(.top, Space.m)
                .padding(.bottom, Space.s)

            if let trend = card.trend, trend.count > 1 {
                sparkline(trend)
                    .padding(.horizontal, Space.m)
                    .padding(.bottom, Space.s)
            }

            ForEach(Array(card.rows.enumerated()), id: \.offset) { index, row in
                rowView(row)

                if index < card.rows.count - 1 {
                    Rectangle()
                        .fill(Theme.line.opacity(0.6))
                        .frame(height: 0.5)
                        .padding(.leading, Space.m)
                }
            }

            CardActions {
                CardActionButton(title: "问异动", icon: "sparkles") {
                    let first = card.rows.first
                    var context = AskContext(tab: "今天", pageDetail: "自选股")
                    context.stockName = first?.name
                    context.symbol = first?.name
                    CardQuickActions.ask(
                        "这几只今天为什么这样走？挑一个说重点。",
                        context: context,
                        autoSend: true
                    )
                }
                CardActionButton(title: "看详情", icon: "chevron.right") {
                    router.tab = .home
                    router.pendingStockOpen = true
                }
            }
            .padding(.horizontal, Space.m)
            .padding(.bottom, Space.m)
        }
        .opaqueCard(corner: 20, padding: 0)
    }

    private func rowView(_ row: StockCardRow) -> some View {
        HStack(spacing: Space.s) {
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name)
                    .font(.gmCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)

                if let note = row.note {
                    Text(note)
                        .font(.gmMeta)
                        .foregroundStyle(GainColor.of(row.noteChange))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: Space.s)

            Text(row.price)
                .font(.gmNumeric(15, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)

            Text(row.percent)
                .font(.gmNumeric(13, weight: .medium))
                .foregroundStyle(GainColor.of(row.change))
                .frame(width: 68, alignment: .trailing)
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, 7)
    }

    /// 收盘价序列压成一条线，涨红跌绿，平盘用次要色
    private func sparkline(_ values: [Double]) -> some View {
        let points = normalized(values)
        let change = (values.last ?? 0) - (values.first ?? 0)

        return GeometryReader { geometry in
            Path { path in
                for (index, value) in points.enumerated() {
                    let x = geometry.size.width * CGFloat(index) / CGFloat(max(points.count - 1, 1))
                    let y = geometry.size.height * (1 - value)
                    if index == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
            }
            .stroke(
                GainColor.of(change),
                style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
            )
        }
        .frame(height: 36)
    }

    private func normalized(_ values: [Double]) -> [CGFloat] {
        guard let low = values.min(), let high = values.max(), high > low else {
            return values.map { _ in 0.5 }
        }
        return values.map { CGFloat(($0 - low) / (high - low)) }
    }
}

// MARK: - 2 · 待办卡

struct TodoCardView: View {
    let card: TodoCard

    @Environment(TodoStore.self) private var todos
    @State private var router = AppRouter.shared

    private var linked: TodoItem? {
        guard let id = card.todoID else { return nil }
        return todos.items.first { $0.id == id }
    }

    private var isDone: Bool { linked?.isDone ?? (card.state == .completed) }

    var body: some View {
        HStack(spacing: Space.m) {
            Button(action: toggle) {
                Image(systemName: isDone ? "checkmark.circle.fill" : icon)
                    .font(.gmIcon(15, weight: .semibold))
                    .foregroundStyle(isDone ? Theme.success : tint)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill((isDone ? Theme.success : tint).opacity(0.12)))
            }
            .buttonStyle(.plain)
            .disabled(linked == nil || card.state == .deleted)
            .accessibilityLabel(isDone ? "标记为未完成" : "标记为完成")

            VStack(alignment: .leading, spacing: 2) {
                Text(card.title)
                    .font(.gmCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)

                if let detail = card.detail {
                    Text(detail)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                }
            }

            Spacer(minLength: 0)

            if let linked {
                Button {
                    router.pendingWorkTodoID = linked.id
                    router.select(.actions)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.gmIcon(12, weight: .semibold))
                        .foregroundStyle(Theme.tertiaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("在行动中查看待办")
            }
        }
        .padding(Space.m)
        .opaqueCard(corner: 20, padding: 0)
    }

    private func toggle() {
        guard let linked else { return }
        todos.toggle(linked)
    }

    private var icon: String {
        switch card.state {
        case .added: return "plus"
        case .completed: return "checkmark"
        case .rescheduled: return "clock.arrow.circlepath"
        case .deleted: return "trash"
        }
    }

    private var tint: Color {
        switch card.state {
        case .added: return Theme.accent
        case .completed: return Theme.success
        case .rescheduled: return Theme.accent
        case .deleted: return Theme.coral
        }
    }
}

// MARK: - 3 · 日记卡

struct DiaryCardView: View {
    let card: DiaryCard

    @State private var router = AppRouter.shared

    var body: some View {
        HStack(spacing: Space.m) {
            Image(systemName: "book.closed.fill")
                .font(.gmIcon(15, weight: .semibold))
                .foregroundStyle(Theme.warm)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Theme.warm.opacity(0.12)))

            VStack(alignment: .leading, spacing: 2) {
                Text(card.title.isEmpty ? "日记" : card.title)
                    .font(.gmCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)

                if let detail = card.detail {
                    Text(detail)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                }
            }

            Spacer(minLength: 0)

            Button {
                router.pendingDiaryEntryID = card.entryID
                router.select(.notes)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.gmIcon(12, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("在足迹中查看日记")
        }
        .padding(Space.m)
        .opaqueCard(corner: 20, padding: 0)
    }
}

// MARK: - 4 · 天气卡

struct WeatherCardView: View {
    let card: WeatherCard

    @State private var router = AppRouter.shared

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.m) {
                Image(systemName: icon)
                    .font(.gmIcon(26, weight: .semibold))
                    .foregroundStyle(Theme.accentText)
                    .frame(width: 34)

                VStack(alignment: .leading, spacing: 2) {
                    Text(card.city)
                        .font(.gmMeta.weight(.medium))
                        .foregroundStyle(Theme.secondaryText)

                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(card.temperature)°")
                            .font(.gmKPI)
                            .foregroundStyle(Theme.textPrimary)
                            .monospacedDigit()
                        Text(card.condition)
                            .font(.gmMeta)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: Space.s)

                VStack(alignment: .trailing, spacing: 2) {
                    Text("最高 \(card.high)°")
                    Text("最低 \(card.low)°")
                }
                .font(.gmNumeric(13, weight: .medium))
                .foregroundStyle(Theme.secondaryText)
            }

            if hasDetails {
                Rectangle()
                    .fill(Theme.line.opacity(0.6))
                    .frame(height: 1)

                // 窄屏用竖排，避免 AQI 和风力挤在一起
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.s) {
                        airLabel
                        Spacer(minLength: Space.s)
                        windLabel
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        airLabel
                        windLabel
                    }
                }
                .font(.gmMeta)
            }

            CardActions {
                CardActionButton(title: "设个提醒", icon: "bell") {
                    var context = AskContext(tab: "今天", pageDetail: "天气")
                    context.itemTitle = "\(card.city) \(card.condition) \(card.temperature)°"
                    CardQuickActions.ask("明早按这个天气帮我提个醒：要不要带伞/加衣。", context: context, autoSend: true)
                }
                CardActionButton(title: "看三日预报", icon: "calendar") {
                    router.tab = .home
                }
            }
        }
        .opaqueCard(corner: 20, padding: Space.m)
        .frame(maxWidth: 320, alignment: .leading)
    }

    private var hasDetails: Bool {
        card.aqi != nil || card.windForce != nil
    }

    @ViewBuilder
    private var airLabel: some View {
        if let aqi = card.aqi {
            let level = card.aqiLevel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            Label(level.isEmpty ? "AQI \(aqi)" : "AQI \(aqi) \(level)", systemImage: "leaf.fill")
                .foregroundStyle(aqiColor(aqi))
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var windLabel: some View {
        if let force = card.windForce {
            Label(windText(force), systemImage: "wind")
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
        }
    }

    private func windText(_ force: Int) -> String {
        [card.windDirection, "\(force)级"]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private func aqiColor(_ aqi: Int) -> Color {
        switch aqi {
        case ..<51: return Theme.success
        case 51...100: return Theme.warm
        case 101...150: return Theme.warning
        case 151...200: return Theme.coral
        default: return Theme.coral
        }
    }

    private var icon: String {
        let condition = card.condition
        if condition.contains("雷") { return "cloud.bolt.rain.fill" }
        if condition.contains("雪") { return "cloud.snow.fill" }
        if condition.contains("雨") { return "cloud.rain.fill" }
        if condition.contains("雾") || condition.contains("霾") { return "cloud.fog.fill" }
        if condition.contains("风") { return "wind" }
        if condition.contains("云") || condition.contains("阴") { return "cloud.fill" }
        return "sun.max.fill"
    }
}

// MARK: - 5 · 资讯卡

struct NewsCardView: View {
    let card: NewsCard

    @State private var router = AppRouter.shared
    @Environment(TodoStore.self) private var todos
    @Environment(\.openURL) private var openURL

    private var context: AskContext {
        AskContext(
            tab: "探索",
            pageDetail: card.kind == "games" ? "游戏资讯" : "资讯",
            itemTitle: card.title,
            itemSubtitle: card.source,
            itemURL: card.link
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if let imageURL = card.imageURL {
                RemoteWideImage(url: imageURL, height: 96)
            }

            Text(card.title)
                .font(.gmCardTitle)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(3)
                .multilineTextAlignment(.leading)

            if let summary = card.summary, !summary.isEmpty {
                Text(summary)
                    .font(.gmBody)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
            }

            HStack(spacing: 5) {
                Text(card.source)
                    .font(.gmMicroBadge)
                    .foregroundStyle(Theme.accentText)
                    .lineLimit(1)
                if let date = card.publishedAt {
                    Text(Format.relative(date))
                        .font(.gmNumeric(13, weight: .regular))
                        .foregroundStyle(Theme.tertiaryText)
                }
                Spacer(minLength: 0)
            }

            CardActions {
                CardActionButton(title: "总结", icon: "text.alignleft", compact: true) {
                    CardQuickActions.ask(
                        "用三句话总结这条资讯，最后给一句对我的影响。",
                        context: context,
                        autoSend: true
                    )
                }
                CardActionButton(title: "问鲸", icon: "sparkles", compact: true) {
                    CardQuickActions.ask(nil, context: context)
                }
                CardActionButton(title: "存待办", icon: "plus", compact: true) {
                    CardQuickActions.saveTodo(
                        title: card.title,
                        notes: card.link?.absoluteString,
                        todos: todos
                    )
                }
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opaqueCard(corner: 20, padding: 0)
        .onTapGesture {
            if let link = card.link { openURL(link) }
        }
    }
}

/// 单列全宽图文卡：左图右文，底部两枚紧凑短按钮。
/// 探索页用它替代双列网格，375pt / 390pt 下标题、来源和按钮文字都完整不截断。
struct NewsRowCardView: View {
    let card: NewsCard

    @State private var router = AppRouter.shared
    @Environment(TodoStore.self) private var todos
    @Environment(\.openURL) private var openURL

    private var context: AskContext {
        AskContext(
            tab: "探索",
            pageDetail: card.kind == "games" ? "游戏资讯" : "资讯",
            itemTitle: card.title,
            itemSubtitle: card.source,
            itemURL: card.link
        )
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            thumbnail
                .frame(width: 86, height: 86)

            VStack(alignment: .leading, spacing: 4) {
                Text(card.title)
                    .font(.gmCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 5) {
                    Text(card.source)
                        .font(.gmMicroBadge)
                        .foregroundStyle(Theme.accentText)
                        .lineLimit(1)
                    if let date = card.publishedAt {
                        Text(Format.relative(date))
                            .font(.gmNumeric(13, weight: .regular))
                            .foregroundStyle(Theme.tertiaryText)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }

                HStack(spacing: 6) {
                    CardActionButton(title: "问鲸", icon: "sparkles", compact: true) {
                        CardQuickActions.ask(nil, context: context)
                    }
                    CardActionButton(title: "存待办", icon: "plus", compact: true) {
                        CardQuickActions.saveTodo(
                            title: card.title,
                            notes: card.link?.absoluteString,
                            todos: todos
                        )
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 2)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .opaqueCard(corner: 14, padding: 0)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture {
            if let link = card.link { openURL(link) }
        }
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let imageURL = card.imageURL {
            RemoteImage(url: imageURL, size: 86, corner: 10)
                .frame(width: 86, height: 86)
                .clipped()
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.cardHigh)
                Image(systemName: "newspaper")
                    .font(.gmIcon(22))
                    .foregroundStyle(Theme.tertiaryText)
            }
        }
    }
}

// MARK: - 6 · 榜单卡

struct RankingCardView: View {
    let card: RankingCard

    @State private var router = AppRouter.shared
    @Environment(\.openURL) private var openURL

    private var context: AskContext {
        AskContext(
            tab: "探索",
            pageDetail: card.title,
            itemTitle: card.rows.first?.name,
            itemSubtitle: card.title
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardHeader(
                title: card.title,
                note: card.footnote,
                icon: card.kind == "steam" ? "gamecontroller.fill" : "crown.fill"
            )
            .padding(.horizontal, Space.m)
            .padding(.top, Space.m)
            .padding(.bottom, Space.s)

            ForEach(Array(card.rows.enumerated()), id: \.offset) { index, row in
                Button {
                    if let link = row.link { openURL(link) }
                } label: {
                    HStack(spacing: Space.m) {
                        Text("\(row.rank)")
                            .font(.gmNumeric(13, weight: .bold))
                            .foregroundStyle(row.rank == 1 ? Theme.warm : Theme.tertiaryText)
                            .frame(width: 24, alignment: .leading)

                        if let artwork = row.artworkURL {
                            RemoteImage(url: artwork, size: 34, corner: 9)
                        }

                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.name)
                                .font(.gmControl)
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            if let subtitle = row.subtitle, !subtitle.isEmpty {
                                Text(subtitle)
                                    .font(.gmMeta)
                                    .foregroundStyle(Theme.tertiaryText)
                                    .lineLimit(1)
                            }
                        }

                        Spacer(minLength: Space.s)

                        if let note = row.note {
                            Text(note)
                                .font(.gmNumeric(13, weight: .medium))
                                .foregroundStyle(Theme.secondaryText)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, Space.m)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if index < card.rows.count - 1 {
                    Rectangle()
                        .fill(Theme.line.opacity(0.6))
                        .frame(height: 0.5)
                        .padding(.leading, Space.m + 24)
                }
            }

            CardActions {
                CardActionButton(title: "问鲸", icon: "sparkles") {
                    CardQuickActions.ask(
                        "这个榜单有什么值得注意的？挑前三条说。",
                        context: context,
                        autoSend: true
                    )
                }
            }
            .padding(.horizontal, Space.m)
            .padding(.bottom, Space.m)
        }
        .opaqueCard(corner: 20, padding: 0)
    }
}

// MARK: - 7 · GitHub 卡

struct GitHubCardView: View {
    let card: GitHubCard

    @State private var router = AppRouter.shared
    @Environment(\.openURL) private var openURL
    @Environment(TodoStore.self) private var todos

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: card.title, note: card.footnote, icon: "chevron.left.forwardslash.chevron.right")
                .padding(.horizontal, Space.m)
                .padding(.top, Space.m)
                .padding(.bottom, Space.s)

            ForEach(Array(card.rows.enumerated()), id: \.offset) { index, row in
                rowView(rank: index + 1, row: row)

                if index < card.rows.count - 1 {
                    Rectangle()
                        .fill(Theme.line.opacity(0.6))
                        .frame(height: 0.5)
                        .padding(.leading, Space.m + 38)
                }
            }

            CardActions {
                CardActionButton(title: "这 10 个能干什么", icon: "sparkles", compact: true) {
                    CardQuickActions.ask(
                        "按今日涨星排的这 10 个仓库分别解决什么问题？挑两个和我相关的说。",
                        context: AskContext(tab: "探索", pageDetail: "GitHub 每日涨星 Top 10"),
                        autoSend: true
                    )
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.m)
            .padding(.bottom, Space.m)
        }
        .opaqueCard(corner: 20, padding: 0)
    }

    /// 单列榜单行：整行主点击唤起鲸分析；角落保留「源码 / +待办」紧凑小按钮
    private func rowView(rank: Int, row: GitHubCardRow) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Button {
                analyze(row)
            } label: {
                rowContent(rank: rank, row: row)
            }
            .buttonStyle(.plain)

            VStack(alignment: .trailing, spacing: 6) {
                Button("源码") {
                    if let link = row.link { openURL(link) }
                }
                .accessibilityLabel("在 Safari 打开 \(row.fullName) 源码页")

                Button("+ 待办") {
                    saveTodo(row)
                }
                .accessibilityLabel("把 \(row.fullName) 存为待办")
            }
            .font(.gmMeta.weight(.medium))
            .foregroundStyle(Theme.accentText)
            .fixedSize()
            .padding(.top, 2)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, 8)
    }

    private func rowContent(rank: Int, row: GitHubCardRow) -> some View {
        HStack(alignment: .top, spacing: 10) {
            rankBadge(rank)

            VStack(alignment: .leading, spacing: 4) {
                Text(row.fullName)
                    .font(.gmCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if let summary = row.summary, !summary.isEmpty {
                    Text(summary)
                        .font(.gmBody)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                HStack(spacing: 6) {
                    if let language = row.language, !language.isEmpty {
                        Text(language)
                            .font(.gmMeta.weight(.medium))
                            .foregroundStyle(Theme.secondaryText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Theme.secondaryText.opacity(0.10)))
                            .lineLimit(1)
                    }

                    Text("★ \(row.stars)")
                        .font(.gmNumeric(13, weight: .semibold))
                        .foregroundStyle(Theme.warm)
                        .lineLimit(1)

                    if let today = row.todayStars, !today.isEmpty {
                        Text("今日 \(today.hasPrefix("+") ? today : "+\(today)") ★")
                            .font(.gmNumeric(13, weight: .semibold))
                            .foregroundStyle(Theme.accentText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Theme.accentSoft))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 0)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            // 主点击不是外链而是问鲸：给一个小提示，避免误以为打不开
            Image(systemName: "sparkles")
                .font(.gmIcon(9, weight: .bold))
                .foregroundStyle(Theme.accentText)
                .padding(.top, 3)
        }
        .contentShape(Rectangle())
    }

    /// 主点击：带完整仓库上下文唤起 Ask 层并自动发送分析请求
    private func analyze(_ row: GitHubCardRow) {
        CardQuickActions.ask(
            GitHubAskQuestion.question(
                fullName: row.fullName,
                language: row.language,
                stars: row.stars,
                todayStars: row.todayStars,
                summary: row.summary,
                link: row.link
            ),
            context: GitHubAskQuestion.context(
                fullName: row.fullName,
                language: row.language,
                stars: row.stars,
                link: row.link
            ),
            autoSend: true
        )
    }

    private func saveTodo(_ row: GitHubCardRow) {
        let notes = [row.summary, row.link?.absoluteString]
            .compactMap { $0 }
            .joined(separator: "\n")
        CardQuickActions.saveTodo(
            title: "看看 \(row.fullName)",
            notes: notes,
            todos: todos
        )
    }

    /// #01–#10 等宽排名徽章：#1 琥珀、#2–#3 蓝、其余灰
    private func rankBadge(_ rank: Int) -> some View {
        let tint: Color
        switch rank {
        case 1: tint = Theme.warm
        case 2, 3: tint = Theme.accent
        default: tint = Theme.secondaryText
        }
        return Text(String(format: "#%02d", rank))
            .font(.gmMicroBadge)
            .foregroundStyle(tint)
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(tint.opacity(rank <= 3 ? 0.16 : 0.08))
            }
            .fixedSize()
    }
}

// MARK: - 8 · 音乐卡

struct MusicCardChatView: View {
    let card: MusicCard

    @Environment(AudioPlayerService.self) private var player
    @State private var router = AppRouter.shared

    var body: some View {
        HStack(spacing: Space.m) {
            Image(systemName: "music.note")
                .font(.gmIcon(16, weight: .semibold))
                .foregroundStyle(Theme.accentText)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Theme.accentSoft))

            VStack(alignment: .leading, spacing: 2) {
                Text(card.title)
                    .font(.gmCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(card.subtitle)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            Button {
                player.togglePlayPause()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.gmIcon(14, weight: .bold))
                    .foregroundStyle(Theme.onAccent)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(GlassSoft.selectionGradient))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
        }
        .padding(Space.m)
        .opaqueCard(corner: 20, padding: 0)
        .onTapGesture {
            ConversationRouter.open(.pageEntry(prompt: nil, autoSend: false, context: AskContext(tab: "今天", musicTitle: card.title)))
        }
    }
}

// MARK: - 9 · 地点卡

struct PlaceSummaryCardView: View {
    let card: PlaceCard

    @State private var router = AppRouter.shared
    @Environment(TodoStore.self) private var todos
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(spacing: Space.m) {
            Image(systemName: "mappin.circle.fill")
                .font(.gmIcon(20, weight: .semibold))
                .foregroundStyle(Theme.accentText)
                .frame(width: 36, height: 36)
                .background(Circle().fill(Theme.accentSoft))

            VStack(alignment: .leading, spacing: 2) {
                Text(card.name)
                    .font(.gmCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                if let address = card.address, !address.isEmpty {
                    Text(address)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)

            CardActionButton(title: "导航", icon: "arrow.triangle.turn.up.right.diamond.fill") {
                if let url = card.mapsURL { openURL(url) }
            }
            CardActionButton(title: "存待办", icon: "plus") {
                CardQuickActions.saveTodo(
                    title: "去 \(card.name)",
                    notes: card.address,
                    todos: todos
                )
            }
        }
        .padding(Space.m)
        .opaqueCard(corner: 20, padding: 0)
    }
}

// MARK: - 10 · 日程提案卡（一键写入 + 4 秒撤销）

struct PlanCardView: View {
    let card: PlanCard

    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @State private var receipts = ActionReceiptStore.shared
    @State private var appliedIDs: [UUID] = []
    @State private var receiptID: UUID?

    private var isApplied: Bool { !appliedIDs.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            CardHeader(title: card.title, note: card.items.count > 0 ? "\(card.items.count) 个时间块" : nil, icon: "calendar.badge.clock")
                .padding(.horizontal, Space.m)
                .padding(.top, Space.m)

            if let intro = card.intro, !intro.isEmpty {
                Text(intro)
                    .font(.gmBody)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, Space.m)
            }

            VStack(spacing: 0) {
                ForEach(Array(card.items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .top, spacing: Space.m) {
                        Text(timeText(item.start))
                            .font(.gmNumeric(13, weight: .semibold))
                            .foregroundStyle(Theme.accentText)
                            .frame(width: 52, alignment: .leading)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.gmCardTitle)
                                .foregroundStyle(Theme.textPrimary)
                            if let note = item.note, !note.isEmpty {
                                Text(note)
                                    .font(.gmMeta)
                                    .foregroundStyle(Theme.tertiaryText)
                            }
                        }

                        Spacer(minLength: 0)

                        if item.priority >= 2 {
                            Text("紧急")
                                .font(.gmMicroBadge)
                                .foregroundStyle(Theme.destructiveText)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Theme.coral.opacity(0.12)))
                        }
                    }
                    .padding(.horizontal, Space.m)
                    .padding(.vertical, 6)

                    if index < card.items.count - 1 {
                        Rectangle()
                            .fill(Theme.line.opacity(0.6))
                            .frame(height: 0.5)
                            .padding(.leading, Space.m + 52)
                    }
                }
            }
            .padding(.top, 2)

            if isApplied {
                HStack(spacing: Space.s) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.gmIcon(13))
                        .foregroundStyle(Theme.success)
                    Text("已写入 \(appliedIDs.count) 项待办")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.secondaryText)
                    Spacer(minLength: 0)
                    if let receiptID {
                        CardActionButton(title: "撤销", icon: "arrow.uturn.backward", destructive: true) {
                            undo(receiptID)
                        }
                    }
                }
                .padding(.horizontal, Space.m)
                .padding(.top, Space.s)
            } else {
                CardActions {
                    CardActionButton(title: "全部写入", icon: "checkmark", filled: true) {
                        apply()
                    }
                    Text(card.footnote ?? "")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(2)
                }
                .padding(.horizontal, Space.m)
            }
        }
        .padding(.bottom, Space.m)
        .opaqueCard(corner: 20, padding: 0)
        .onAppear(perform: restoreAppliedState)
    }

    private func timeText(_ date: Date?) -> String {
        guard let date else { return "--:--" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    private func apply() {
        guard !isApplied else { return }
        var ids: [UUID] = []
        for item in card.items {
            var todo = TodoItem()
            todo.title = item.title
            todo.notes = item.note ?? ""
            todo.dueDate = item.start
            todo.priority = TodoItem.Priority(rawValue: item.priority) ?? .normal
            todos.add(todo)
            ids.append(todo.id)
        }
        guard !ids.isEmpty else { return }

        let receipt = ActionReceiptStore.shared.record(
            action: "plan.apply",
            target: card.title,
            summary: "写入 \(ids.count) 项日程",
            payload: .removeTodos(ids)
        )
        appliedIDs = ids
        receiptID = receipt.id
        Haptics.success()
    }

    private func undo(_ id: UUID) {
        Task { @MainActor in
            guard await ActionReceiptStore.shared.undo(id: id, todos: todos, diary: diary) != nil else {
                return
            }
            appliedIDs = []
            receiptID = nil
            Haptics.selection()
        }
    }

    /// 消息是从磁盘恢复的：如果这张计划已经被写入过，别再显示「全部写入」
    private func restoreAppliedState() {
        guard appliedIDs.isEmpty else { return }
        let fingerprint = card.title
        guard let receipt = receipts.receipts.first(where: { $0.action == "plan.apply" && $0.target == fingerprint && !$0.undone }),
              case .removeTodos(let ids)? = receipt.payload else { return }
        let alive = ids.filter { id in todos.items.contains { $0.id == id } }
        guard !alive.isEmpty else { return }
        appliedIDs = alive
        receiptID = receipt.undoable ? receipt.id : nil
    }
}
