import SwiftUI

// MARK: - 状态条 / 回来感知

struct AliveStatusLine: View {
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(Theme.accent.opacity(0.55))
                .frame(width: 4, height: 4)
            Text(text)
                .font(.gmMeta)
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

struct AliveReturnLine: View {
    let text: String
    let onDismiss: () -> Void

    var body: some View {
        Button(action: onDismiss) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.gmIcon(10, weight: .semibold))
                    .foregroundStyle(Theme.accentText)
                Text(text)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Capsule().fill(Theme.accentSoft))
        }
        .buttonStyle(.plain)
        .accessibilityHint("轻点收起")
    }
}

// MARK: - 重排理由 + 4 秒复原

struct MovedReasonRow: View {
    let text: String
    let expiresAt: Date
    let onRestore: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            if context.date < expiresAt {
                HStack(spacing: Space.s) {
                    Text(text)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    Button {
                        onRestore()
                    } label: {
                        Text("复原")
                            .font(.gmCompactControl.weight(.semibold))
                            .foregroundStyle(Theme.accentText)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Theme.accentSoft))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - 撤回

struct RetractedAnswerNote: View {
    let title: String
    /// 撤回是当天的破坏性操作：这里必须给一条回去的路，别一撤就等到明天。
    let onRestore: () -> Void

    var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "arrow.uturn.backward.circle")
                .font(.gmIcon(14, weight: .semibold))
                .foregroundStyle(Theme.tertiaryText)

            VStack(alignment: .leading, spacing: 2) {
                Text("刚才那条我搞错了，已撤下")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.secondaryText)
                Text(title)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
                    .strikethrough(true, color: Theme.tertiaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            Button(action: onRestore) {
                Text("恢复")
                    .font(.gmCompactControl.weight(.semibold))
                    .foregroundStyle(Theme.accentText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("恢复刚才撤下的答案卡")
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.surface2)
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Theme.line, lineWidth: GlassSoft.hairline)
                }
        }
        .scaleEffect(0.94, anchor: .topLeading)
        .opacity(0.72)
    }
}

// MARK: - 答不上来

struct LookupMissCard: View {
    let detail: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Space.s) {
            Image(systemName: "questionmark.circle")
                .font(.gmIcon(15, weight: .semibold))
                .foregroundStyle(Theme.tertiaryText)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                Text("这个我没查到好的，先记着")
                    .font(.gmCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                Text(detail)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            Button("知道了", action: onDismiss)
                .font(.gmCompactControl)
                .foregroundStyle(Theme.secondaryText)
                .buttonStyle(.plain)
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opaqueCard(corner: 18, padding: 0)
    }
}

// MARK: - 今天收好后的静态态

struct StaticTodayCard: View {
    let steps: Int
    let completedTodos: Int
    let focusSeconds: TimeInterval
    let note: String?

    private var focusMinutes: Int {
        Int((focusSeconds / 60).rounded())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.gmIcon(14, weight: .semibold))
                    .foregroundStyle(Theme.accentText)
                Text("今天收好了")
                    .font(.gmSection)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 0)
                Text("明天 7:00 再算")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
            }

            Text("走了 \(ExperienceCalendar.number(steps)) 步，做掉 \(completedTodos) 件事，最长专注 \(focusMinutes) 分钟。")
                .font(.gmBody)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            if let note, !note.isEmpty {
                Text("最想留下的：\(note)")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(corner: 22, padding: 0, tint: Theme.accent)
    }
}
