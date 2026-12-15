import SwiftUI
import Foundation

/// 今天页最顶部的答案卡：一句具体的事 + 一个理由 + 一个真实动作 +「换一件」。
struct AnswerCardSection: View {
    let candidates: [AnswerCandidate]
    let footprintTint: Color?
    let onAction: (AnswerCandidate) -> Void

    init(
        candidates: [AnswerCandidate],
        footprintTint: Color? = nil,
        onAction: @escaping (AnswerCandidate) -> Void
    ) {
        self.candidates = candidates
        self.footprintTint = footprintTint
        self.onAction = onAction
    }

    @State private var index = 0
    /// 主动作防连点：0.4 秒内重复点击直接吞掉，避免「双击完成两件待办只出一条收据」
    @State private var actionThrottle = TapThrottle()

    private var candidate: AnswerCandidate? {
        guard !candidates.isEmpty else { return nil }
        return candidates[min(max(index, 0), candidates.count - 1)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: 6) {
                Text("现在最值得做")
                    .font(.gmMicroBadge)
                    .foregroundStyle(Theme.secondaryText)

                Spacer(minLength: 0)

                if let candidate {
                    Image(systemName: candidate.icon)
                        .font(.gmIcon(12, weight: .semibold))
                        .foregroundStyle(Theme.accentText)
                }
            }

            if let candidate {
                Text(candidate.title)
                    .font(.gmSection)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(candidate.reason)
                    .font(.gmBody)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: Space.s) {
                    Button {
                        guard actionThrottle.accept() else { return }
                        Haptics.selection()
                        onAction(candidate)
                    } label: {
                        Text(candidate.actionTitle)
                            .font(.gmControl.weight(.semibold))
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(Capsule().fill(GlassSoft.selectionGradient))
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("执行答案卡上的建议动作")

                    if candidates.count > 1 {
                        Button {
                            Haptics.selection()
                            withAnimation(.easeOut(duration: 0.16)) {
                                index = AnswerCardEngine.nextIndex(current: index, count: candidates.count)
                            }
                        } label: {
                            Text("换一件")
                                .font(.gmControl.weight(.medium))
                                .foregroundStyle(Theme.accentText)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(Capsule().fill(Theme.accentSoft))
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer(minLength: 0)
                }
                .padding(.top, 2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opaqueCard(corner: 24, padding: 0, footprintTint: footprintTint)
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Theme.accent.opacity(0.6))
                .frame(width: 3)
                .padding(.vertical, 16)
                .padding(.leading, 1)
        }
        .onChange(of: candidates.map(\.id)) { _, _ in
            index = 0
        }
    }
}

/// 答案卡下方的一行快捷动作：记一笔 / 专注 25 分。
/// 两个动作都由注册表 id 驱动，执行统一走分发器，写入仍走 4 秒收据。
struct AnswerQuickActions: View {
    @State private var focus = FocusSessionStore.shared

    let onCapture: (QuickCaptureSheet.Kind) -> Void

    var body: some View {
        HStack(spacing: Space.s) {
            chip(actionID: ActionRegistry.ID.quickNote) {
                run(ActionRegistry.ID.quickNote)
            }

            // 只在专注真的进行中才挂 1 秒 TimelineView；空闲时是静态文案，
            // 不再每秒重绘整个今天页的快捷动作行。
            if focus.isActive {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    chip(
                        actionID: ActionRegistry.ID.focus25,
                        title: focusTitle(now: context.date),
                        active: true
                    ) {
                        run(ActionRegistry.ID.focus25)
                    }
                }
            } else {
                chip(actionID: ActionRegistry.ID.focus25) {
                    run(ActionRegistry.ID.focus25)
                }
            }

            Spacer(minLength: 0)
        }
    }

    private func chip(
        actionID: String,
        title: String? = nil,
        icon: String? = nil,
        active: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let definition = ActionRegistry.definition(id: actionID)

        return Button {
            Haptics.selection()
            action()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon ?? definition?.symbol ?? "bolt.fill")
                    .font(.gmIcon(11, weight: .semibold))
                Text(title ?? definition?.title ?? "")
                    .font(.gmCompactControl.weight(.medium))
                    .monospacedDigit()
            }
            .foregroundStyle(active ? Theme.onAccent : Theme.accentText)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background {
                if active {
                    Capsule().fill(GlassSoft.selectionGradient)
                } else {
                    Capsule().fill(Theme.accentSoft)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func focusTitle(now: Date) -> String {
        let remaining = Int(focus.remaining(now: now))
        return String(format: "专注 %02d:%02d", remaining / 60, remaining % 60)
    }

    /// 点击结果与原来逐项一致：轻记录要输入，专注开始/取消。
    private func run(_ actionID: String) {
        let result = ActionDispatcher.dispatch(
            id: actionID,
            context: ActionContext(tab: .home, origin: .today)
        )

        switch result {
        case .needsInput(.quickCapture(let kind)):
            onCapture(kind == .note ? QuickCaptureSheet.Kind.note : .win)
        default:
            break
        }
    }
}
