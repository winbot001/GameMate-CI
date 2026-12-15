import SwiftUI

// MARK: - 早上：今天只有一件事

struct MorningRitualView: View {
    let card: RitualCard
    let onAction: () -> Void
    let onSkip: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        ZStack {
            AppBackground()

            VStack(alignment: .leading, spacing: Space.xl) {
                HStack {
                    Text("今天")
                        .font(.gmMicroBadge)
                        .foregroundStyle(Theme.tertiaryText)
                    Spacer(minLength: 0)
                    Button("直接看今天", action: onSkip)
                        .font(.gmCompactControl.weight(.semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Theme.surface2))
                        .buttonStyle(.plain)
                }

                Text("今天只有一件事")
                    .font(.gmPageTitle)
                    .foregroundStyle(Theme.textPrimary)

                VStack(alignment: .leading, spacing: Space.m) {
                    HStack(spacing: Space.s) {
                        Image(systemName: card.icon)
                            .font(.gmIcon(16, weight: .semibold))
                            .foregroundStyle(Theme.accentText)
                        Text(card.title)
                            .font(.gmSection)
                            .foregroundStyle(Theme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Text(card.reason)
                        .font(.gmBody)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)

                    Button(action: onAction) {
                        Text(card.actionTitle)
                            .font(.gmControl.weight(.semibold))
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(Capsule().fill(Theme.selectionGradient))
                    }
                    .buttonStyle(.plain)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(corner: 24, padding: 0, tint: Theme.accent)

                Text("其余的我都收着了。")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.xl)
            .padding(.top, 18)
            .padding(.bottom, Space.xl)
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared || reduceMotion ? 0 : 12)
        }
        .onAppear {
            withAnimation(GMotion.animation(GMotion.page, reduceMotion: reduceMotion)) {
                appeared = true
            }
        }
    }
}

// MARK: - Dock 小点
// 晚间仪式下线后 `isTodayClosed()` 恒为 false，这里不会再被显示；
// 保留类型供 SpotlightAIDock 现有引用继续编译。

struct QuietDockDot: View {
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            Circle()
                .fill(Theme.accent)
                .frame(width: 8, height: 8)
                .padding(9)
                .background {
                    Circle()
                        .fill(Theme.surface)
                        .overlay {
                            Circle().strokeBorder(Theme.line, lineWidth: GlassSoft.hairline)
                        }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("鲸")
        .accessibilityHint("今天已经收好了，轻点仍然可以问一句")
    }
}