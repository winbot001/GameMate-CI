import SwiftUI

/// 截图演示：三时段通知长什么样。
/// 只在本机用 SwiftUI 画通知样式，不请求权限、不排真实通知；
/// 真正的排程/内联动作逻辑由 HabitReminders 负责，单测覆盖。
struct HabitNotificationPreviewStack: View {
    private let snapshot = HabitReminderSnapshot(
        dueTodayCount: 2,
        activeTodoCount: 3,
        firstTodayTodoTitle: "收尾昨晚的 SwiftUI 笔记",
        steps: 4210,
        completedToday: 2,
        musicTitle: "Night Drive",
        topModuleName: "探索",
        topModuleMinutes: 26,
        conversationLine: "想把今天的节奏放慢一点"
    )

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("通知预览（演示）")
                .font(.gmMeta)
                .foregroundStyle(Theme.secondaryText)

            if let morning = HabitReminderContentBuilder.content(for: .morning, snapshot: snapshot) {
                card(morning, time: HabitReminderSlot.morning.fixedTimeText, actions: [])
            }
            if let midday = HabitReminderContentBuilder.content(for: .midday, snapshot: snapshot) {
                card(midday, time: HabitReminderSlot.midday.fixedTimeText, actions: ["累", "还行", "有精神"])
            }
            if let night = HabitReminderContentBuilder.content(for: .night, snapshot: snapshot) {
                card(night, time: HabitReminderSlot.night.fixedTimeText, actions: ["归档", "改一句"])
            }
        }
        .padding(Space.l)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Theme.bg.opacity(0.97))
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Theme.stroke, lineWidth: GlassSoft.hairline)
                }
        }
    }

    private func card(_ content: HabitReminderContent, time: String, actions: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "bell.badge")
                    .font(.gmIcon(12, weight: .semibold))
                Text("鲸")
                Spacer(minLength: 0)
                Text(time)
            }
            .font(.gmMeta)
            .foregroundStyle(Theme.secondaryText)

            Text(content.title)
                .font(.gmCardTitle)
                .foregroundStyle(Theme.textPrimary)

            Text(content.body)
                .font(.gmBody)
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            if !actions.isEmpty {
                HStack(spacing: Space.s) {
                    ForEach(actions, id: \.self) { action in
                        Text(action)
                            .font(.gmCompactControl.weight(.medium))
                            .foregroundStyle(Theme.accentText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Theme.accentSoft))
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 2)
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.surface)
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Theme.stroke, lineWidth: GlassSoft.hairline)
                }
        }
    }
}