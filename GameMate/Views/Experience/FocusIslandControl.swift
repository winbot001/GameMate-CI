import SwiftUI

/// 今天页「今天一件事」旁的轻控制：用户主动挂上 / 结束灵动岛。
/// 不申请常驻、不自动上岛；系统没开实时活动时只给一句克制提示。
struct FocusIslandControl: View {
    let title: String

    @State private var controller = FocusLiveActivityController.shared
    @State private var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Button {
                    toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: controller.isRunning ? "waveform.slash" : "waveform")
                            .font(.gmIcon(11, weight: .semibold))
                        Text(controller.isRunning ? "结束上岛" : "挂上灵动岛")
                            .font(.gmCompactControl.weight(.semibold))
                    }
                    .foregroundStyle(controller.isRunning ? Theme.secondaryText : Theme.accentText)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Theme.surface2))
                }
                .buttonStyle(.plain)
                .accessibilityHint("只在你主动点击时才开始，完成或收起后立刻结束")

                Text(controller.isRunning ? "计时中，完成或收起就下岛" : "只有你想专注一会儿时才出现")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)

                Spacer(minLength: 0)
            }

            if let note {
                Text(note)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.secondaryText)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: note)
        .onAppear { controller.syncWithSystem() }
    }

    private func toggle() {
        if controller.isRunning {
            note = "收起来了。"
            Task { await controller.end(completed: false) }
            return
        }

        let now = Date()
        let presence = WidgetPresenceCopy.presenceLine(
            period: WidgetTimePeriod.resolve(date: now),
            oneThing: title,
            openLoop: "",
            eveningClosed: false,
            seed: Int(now.timeIntervalSince1970 / 1_800)
        )
        switch controller.start(title: title, presence: presence, now: now) {
        case .allowed:
            note = "挂上了，做完或收起就结束。"
        case .alreadyRunning:
            note = "已经在上面了。"
        case .disabled:
            note = "这台手机暂时不能上灵动岛，我先在这儿陪你。"
        }
    }
}