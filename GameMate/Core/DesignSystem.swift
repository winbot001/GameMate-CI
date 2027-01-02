import SwiftUI

/// 页面头：30pt 大标题 + 14pt 副标题，右侧留给每个页面自己的动作
struct PageHeader<Trailing: View>: View {
    let title: String
    var subtitle: String?
    /// 右侧图标前的一行小字，比如「3 待办 · 12 日记」
    var detail: String?
    /// 聊天页那种紧凑标题，其余页面用大标题
    var compact: Bool
    let trailing: Trailing

    init(
        title: String,
        subtitle: String? = nil,
        detail: String? = nil,
        compact: Bool = false,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.detail = detail
        self.compact = compact
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(compact ? Font.gmCompactPageTitle : Font.gmPageTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                if let subtitle {
                    Text(subtitle)
                        .font(.gmPageSubtitle)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: Space.s)

            if let detail {
                Text(detail)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            HStack(spacing: Space.s) {
                trailing
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Space.xs)
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, detail: String? = nil, compact: Bool = false) {
        self.init(title: title, subtitle: subtitle, detail: detail, compact: compact) { EmptyView() }
    }
}

/// 区块外壳：标题 + 右侧说明或动作 + 内容
struct SectionBox<Content: View>: View {
    private let title: String
    private let note: String?
    private let actionTitle: String?
    private let action: (() -> Void)?
    private let content: Content

    init(
        _ title: String,
        note: String? = nil,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.note = note
        self.actionTitle = actionTitle
        self.action = action
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(title)
                    .font(.gmSection)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                if let note {
                    Text(note)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                }
                if let actionTitle, let action {
                    Button(actionTitle, action: action)
                        .font(.gmControl)
                        .foregroundStyle(Theme.accentText)
                        .buttonStyle(.plain)
                }
            }
            content
        }
    }
}

/// macOS Segmented Control：胶囊轨道 + 白色滑块（选中）+ 细描边，不再用 Soft UI 内外凹凸。
struct SegmentedBar<Item: Hashable>: View {
    let items: [Item]
    let title: (Item) -> String
    @Binding var selection: Item
    @Environment(\.colorScheme) private var scheme

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    @ViewBuilder var body: some View {
        if typeSize.isAccessibilitySize {
            ChipBar(items: items, title: title, selection: $selection)
        } else {
            segments
        }
    }

    private var segments: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                let selected = selection == item
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { selection = item }
                } label: {
                    Text(title(item))
                        .font(.gmCompactControl.weight(selected ? .semibold : .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .foregroundStyle(selected ? Theme.accentText : Theme.textPrimary)
                        .background {
                            if selected {
                                Capsule(style: .continuous)
                                    .fill(GlassSoft.surfaceColor(scheme))
                                    .overlay {
                                        Capsule(style: .continuous)
                                            .strokeBorder(GlassSoft.lineColor(scheme), lineWidth: GlassSoft.hairline)
                                    }
                                    .shadow(color: GlassSoft.softShadow, radius: 2, x: 0, y: 1)
                                            .shadow(color: GlassSoft.outerShadow, radius: 1, x: 0, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(3)
        .background {
            Capsule(style: .continuous)
                .fill(GlassSoft.surface2Color(scheme))
        }
    }
}

/// 中国市场习惯：红涨绿跌
enum GainColor {
    static let up = GlassSoft.dataUp
    static let down = GlassSoft.dataDown

    static func of(_ value: Double) -> Color {
        if value > 0 { return up }
        if value < 0 { return down }
        return Theme.secondaryText
    }
}
