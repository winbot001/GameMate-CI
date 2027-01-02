import SwiftUI
import UIKit

struct TagPill: View {
    let text: String
    var color: Color = Theme.accentText

    var body: some View {
        Text(text)
            .font(.gmMicroBadge)
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.16)))
    }
}

struct RemoteImage: View {
    let url: URL?
    var size: CGFloat = 60
    var corner: CGFloat = 12

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .task(id: url) {
            guard let url else {
                image = nil
                return
            }
            image = await ImageLoading.thumbnail(
                url: url,
                maxPixel: Int(size * UIScreen.main.scale)
            )
        }
    }

    private var placeholder: some View {
        ZStack {
            Theme.cardHigh
            Image(systemName: "photo")
                .font(.gmIcon(size * 0.28))
                .foregroundStyle(Theme.tertiaryText)
        }
    }
}

struct RemoteWideImage: View {
    let url: URL?
    var height: CGFloat = 92

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .task(id: url) {
            guard let url else {
                image = nil
                return
            }
            image = await ImageLoading.thumbnail(
                url: url,
                maxPixel: 900
            )
        }
    }

    private var placeholder: some View {
        ZStack {
            Theme.cardHigh
            Image(systemName: "gamecontroller.fill")
                .font(.gmIcon(height * 0.3))
                .foregroundStyle(Theme.tertiaryText)
        }
    }
}

struct ErrorCard: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "wifi.exclamationmark")
                .font(.gmIcon(22))
                .foregroundStyle(Theme.warning)
            Text(message)
                .font(.gmBody)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
            Button("重试", action: retry)
                .font(.gmControl)
                .foregroundStyle(Theme.onAccent)
                .padding(.horizontal, Space.l)
                .padding(.vertical, Space.s)
                .background(Capsule().fill(GlassSoft.selectionGradient))
                .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.xl)
        .card()
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    var message: String? = nil

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.gmIcon(34))
                .foregroundStyle(Theme.tertiaryText)
            Text(title)
                .font(.gmCardTitle)
                .foregroundStyle(Theme.secondaryText)
            if let message {
                Text(message)
                    .font(.gmBody)
                    .foregroundStyle(Theme.tertiaryText)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
    }
}

struct RankBadge: View {
    let rank: Int

    /// 一屏只保留 #1 一个彩色点，其余用文字层级区分
    private var tint: Color {
        rank == 1 ? Theme.warm : Theme.secondaryText
    }

    var body: some View {
        Text("\(rank)")
            .font(.gmNumeric(15, weight: .bold))
            .foregroundStyle(tint)
            .frame(width: 26, alignment: .leading)
    }
}

struct LoadingView: View {
    var body: some View {
        HStack(spacing: Space.s) {
            ProgressView()
                .controlSize(.small)
                .tint(Theme.accentAlt)
            Text("加载中…")
                .font(.gmMeta)
                .foregroundStyle(Theme.tertiaryText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.xl)
    }
}

struct ChipBar<Item: Hashable>: View {
    let items: [Item]
    let title: (Item) -> String
    @Binding var selection: Item
    @Environment(\.colorScheme) private var scheme

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.s) {
                ForEach(items, id: \.self) { item in
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy) {
                            selection = item
                        }
                    } label: {
                        Text(title(item))
                            .font(.gmCompactControl.weight(selection == item ? .semibold : .medium))
                            .foregroundStyle(selection == item ? Theme.onAccent : GlassSoft.text2Color(scheme))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background {
                                if selection == item {
                                    Capsule().fill(Theme.accent)
                                } else {
                                    Capsule()
                                        .fill(GlassSoft.surface2Color(scheme))
                                        .overlay {
                                            Capsule().strokeBorder(GlassSoft.lineColor(scheme), lineWidth: GlassSoft.hairline)
                                        }
                                }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(selection == item ? .isSelected : [])
                    .buttonStyle(PressableCardStyle())
                }
            }
            .padding(.vertical, 2)
        }
    }
}

struct GroupCard<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .opaqueCard(corner: GlassSoft.rLarge, padding: 0)
    }
}

struct GroupRow<Content: View>: View {
    private let showDivider: Bool
    private let content: Content

    init(showDivider: Bool = true, @ViewBuilder content: () -> Content) {
        self.showDivider = showDivider
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            content
                .padding(.horizontal, Space.l)
                .padding(.vertical, Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
            if showDivider {
                Rectangle()
                    .fill(GlassSoft.hair)
                    .frame(height: 1)
                    .padding(.leading, Space.l)
            }
        }
    }
}

struct InlineMeta: View {
    let parts: [(String, Color)]

    var body: some View {
        HStack(spacing: Space.xs) {
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                if index > 0 {
                    Text("·")
                        .foregroundStyle(Theme.onColorCard.opacity(0.35))
                }
                Text(part.0)
                    .foregroundStyle(part.1)
            }
        }
        .font(.gmMeta)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }
}

/// 右上角的 More 收口：主动消息 / 设置，三个页面共用一个入口
/// 记忆不再走这里，统一收进今天页 / 足迹页的「鲸的记忆」。
struct MoreMenuButton: View {
    let onProactive: () -> Void
    let onSettings: () -> Void

    var body: some View {
        Menu {
            Button {
                onProactive()
            } label: {
                Label("主动消息", systemImage: "bell.badge")
            }
            Divider()
            Button {
                onSettings()
            } label: {
                Label("设置", systemImage: "gearshape")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.gmIcon(15, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 34, height: 34)
                .background {
                    Circle()
                        .fill(GlassSoft.surfaceColor(scheme))
                        .overlay {
                            Circle().strokeBorder(GlassSoft.lineColor(scheme), lineWidth: GlassSoft.hairline)
                        }
                }
                // 视觉还是 34pt 的小圆，但触控热区补到 Apple 的 44×44 底线。
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("更多")
    }

    @Environment(\.colorScheme) private var scheme
}

/// 一屏最多两个彩色状态点：优先级只在这里上色
extension TodoItem.Priority {
    var statusTint: Color {
        switch self {
        case .high: return Theme.coral
        case .normal: return Theme.accent
        case .low: return Theme.tertiaryText
        }
    }
}
