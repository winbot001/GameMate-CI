import SwiftUI

// MARK: - 今日一刻

/// 今天页唯一的一张「今日一刻」卡：外壳与标题固定，内容按 kind 切换。
/// 猜谜保留原来的先猜后揭晓；摘抄 / 名句只读，动作落到现有文库页。
struct DailyMomentCard: View {
    let moment: DailyMoment
    let quizState: DailyQuizState?
    let onRevealQuiz: () -> Void
    let onDismissQuiz: () -> Void
    let onOpenLibrary: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            header

            switch moment.kind {
            case .quiz:
                quizContent
            case .excerpt, .quote:
                readingContent
                libraryAction
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opaqueCard(corner: 20, padding: 0)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("今日一刻")
                .font(.gmMicroBadge)
                .foregroundStyle(Theme.tertiaryText)

            Text(moment.kind.title)
                .font(.gmMeta.weight(.medium))
                .foregroundStyle(Theme.accentText)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(Theme.accentSoft))

            Spacer(minLength: 0)

            if moment.kind == .quiz {
                // 整卡不挂滑动手势：纵向滚动全部交还给外层 ScrollView。
                Button {
                    onDismissQuiz()
                } label: {
                    Text("划掉")
                        .font(.gmMeta.weight(.medium))
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Theme.secondaryText.opacity(0.10)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("划掉今天的猜谜")
            }
        }
    }

    @ViewBuilder
    private var quizContent: some View {
        if let quizState {
            if quizState.revealed, let line = quizState.revealLine {
                Text(line)
                    .font(.gmCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(2)

                Text("明天再猜。")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
            } else {
                Text(quizState.guessLine)
                    .font(.gmCardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(2)

                Button {
                    onRevealQuiz()
                } label: {
                    Text("揭晓真实步数")
                        .font(.gmControl.weight(.semibold))
                        .foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Theme.selectionGradient))
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var readingContent: some View {
        if let passage = moment.passage {
            Text(passage.text)
                .font(.gmSerif(17))
                .lineSpacing(7)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            Text(passage.source)
                .font(.gmBody)
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private var libraryAction: some View {
        Button {
            onOpenLibrary()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "books.vertical")
                    .font(.gmIcon(11, weight: .semibold))
                Text("去文库")
                    .font(.gmCompactControl.weight(.semibold))
            }
            .foregroundStyle(Theme.accentText)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(Theme.accentSoft))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("打开文库")
    }
}

// 每日一问已按真机反馈移除：输入弹窗会和键盘重叠。
// 数据层（DailyQuestionState / ExperienceData.question）保留 decodeIfPresent，
// 老用户升级后仍能无损读取旧 JSON；这里不再提供任何入口或卡片。

/// 猜谜被划掉后的替代卡：不留空白，也不硬塞另一道题。
/// 给文库一段摘抄和记忆中心的入口，整块区域仍然是「今天可以看一眼的东西」。
struct DailyMomentFallbackCard: View {
    let onOpenLibrary: () -> Void
    let onOpenMemoryCenter: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: 6) {
                Text("今日一刻")
                    .font(.gmMicroBadge)
                    .foregroundStyle(Theme.tertiaryText)

                Text("文库 / 摘抄")
                    .font(.gmMeta.weight(.medium))
                    .foregroundStyle(Theme.accentText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Theme.accentSoft))

                Spacer(minLength: 0)
            }

            Text("今天的猜谜划掉了。去文库翻一段摘抄，或者看看鲸记住了什么。")
                .font(.gmCardTitle)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)

            HStack(spacing: Space.s) {
                actionButton(title: "去文库", symbol: "books.vertical", action: onOpenLibrary)
                actionButton(title: "记忆中心", symbol: "brain", action: onOpenMemoryCenter)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opaqueCard(corner: 20, padding: 0)
    }

    private func actionButton(
        title: String,
        symbol: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.gmIcon(11, weight: .semibold))
                Text(title)
                    .font(.gmCompactControl.weight(.semibold))
            }
            .foregroundStyle(Theme.accentText)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(Theme.accentSoft))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("打开\(title)")
    }
}