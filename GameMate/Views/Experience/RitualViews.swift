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

// MARK: - 晚上：今天结束了

struct EveningRitualView: View {
    let lines: [String]
    let onKeep: (String) -> Void
    let onSkip: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var note = ""
    @State private var appeared = false
    @FocusState private var noteFocused: Bool

    var body: some View {
        ZStack {
            AppBackground()

            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    HStack {
                        Text("晚上")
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

                    Text("今天结束了")
                        .font(.gmPageTitle)
                        .foregroundStyle(Theme.textPrimary)

                    VStack(alignment: .leading, spacing: Space.s) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.gmBody)
                                .foregroundStyle(Theme.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                                .lineSpacing(3)
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(corner: 22, padding: 0, tint: Theme.journal)

                    VStack(alignment: .leading, spacing: Space.s) {
                        TextField("今天最想留下的是……", text: $note)
                            .font(.gmBody)
                            .foregroundStyle(Theme.textPrimary)
                            .textFieldStyle(.plain)
                            .focused($noteFocused)
                            .submitLabel(.done)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Theme.surface2)
                            }
                    }

                    Button {
                        GMHaptic.soft()
                        onKeep(note)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark")
                                .font(.gmIcon(12, weight: .bold))
                            Text("收好")
                                .font(.gmControl.weight(.semibold))
                        }
                        .foregroundStyle(Theme.onAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Capsule().fill(Theme.selectionGradient))
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("今天页进入静态态，Dock 收缩成一个小点")

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Space.xl)
                .padding(.top, 18)
                .padding(.bottom, Space.xl)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared || reduceMotion ? 0 : 12)
            }
            .scrollIndicators(.hidden)
        }
        .onAppear {
            withAnimation(GMotion.animation(GMotion.page, reduceMotion: reduceMotion)) {
                appeared = true
            }
        }
    }
}

// MARK: - 收好之后的 Dock 小点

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