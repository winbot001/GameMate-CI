import SwiftUI
import UIKit

/// macOS 悬浮 Dock：3 个一级目的地，胶囊毛玻璃底 + 细描边。
/// AI 入口不在这里——常驻在它正上方的 Spotlight AI Dock 输入条。
struct CapsuleTabBar: View {
    @State private var router = AppRouter.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppTab.allCases) { tab in
                segment(tab)
            }
        }
        .padding(5)
        .background {
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay {
                    Capsule(style: .continuous)
                        .fill(GlassSoft.glassFillColor(scheme))
                }
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(GlassSoft.glassBorderColor(scheme), lineWidth: GlassSoft.hairline)
                }
                .shadow(color: GlassSoft.softShadow, radius: 4, x: 0, y: 1)
                .shadow(color: GlassSoft.outerShadow, radius: 10, x: 0, y: 4)
        }
        .padding(.horizontal, Space.l)
        .accessibilityElement(children: .contain)
    }

    private func segment(_ tab: AppTab) -> some View {
        let selected = router.tab == tab && !router.askPresented

        return Button {
            if router.askPresented {
                router.closeAsk()
            }
            withAnimation(.easeOut(duration: 0.16)) {
                router.select(tab)
            }
            Haptics.selection()
        } label: {
            VStack(spacing: 3) {
                // 选中态用填充图标，其余保持线性
                Image(systemName: selected ? tab.selectedIcon : tab.icon)
                    .font(.gmIcon(16, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                Text(tab.title)
                    .font(.gmCompactControl.weight(selected ? .semibold : .medium))
            }
            .foregroundStyle(selected ? Theme.accentText : Theme.secondaryText)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background {
                if selected {
                    Capsule(style: .continuous)
                        .fill(Theme.accentSoft)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

/// 跨页常驻迷你音乐条：正在播放时今天 / 探索 / 足迹都能看到并控制（macOS 细条，不是玻璃大卡）
struct PersistentMusicBar: View {
    @Environment(AudioPlayerService.self) private var player
    @Environment(\.colorScheme) private var scheme
    let openPlayer: () -> Void

    var body: some View {
        if player.source != .none {
            HStack(spacing: Space.s) {
                Button(action: openPlayer) {
                    HStack(spacing: Space.s) {
                        artwork
                        VStack(alignment: .leading, spacing: 1) {
                            Text(player.title.isEmpty ? "正在播放" : player.title)
                                .font(.gmCompactControl.weight(.semibold))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            Text("\(player.isPlaying ? "正在播放" : "已暂停") · \(player.subtitle)")
                                .font(.gmMeta)
                                .foregroundStyle(Theme.tertiaryText)
                                .lineLimit(1)
                        }
                    }
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)

                Button {
                    player.togglePlayPause()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.gmIcon(11, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                        // 44×44 触控热区：音乐主控不该是全站最小的按钮
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.isPlaying ? "暂停" : "播放")

                Button {
                    player.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.gmIcon(10, weight: .semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("下一首")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(GlassSoft.surfaceColor(scheme))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(GlassSoft.lineColor(scheme), lineWidth: GlassSoft.hairline)
                    }
            }
            .padding(.horizontal, Space.l)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    @ViewBuilder
    private var artwork: some View {
        if let image = player.artwork {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 26, height: 26)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Theme.accentSoft)
                Image(systemName: "music.note")
                    .font(.gmIcon(11, weight: .semibold))
                    .foregroundStyle(Theme.accentText)
            }
            .frame(width: 26, height: 26)
        }
    }
}
