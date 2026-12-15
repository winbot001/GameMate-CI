import SwiftUI

struct TodayShortcuts: View {
    @Environment(TodoStore.self) private var todos
    @Environment(AssistantViewModel.self) private var assistant
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: Space.s))
            : AnyLayout(HStackLayout(spacing: Space.s))
        layout {
            Button {
                AppRouter.shared.pendingTodoList = true
                AppRouter.shared.select(.notes)
            } label: {
                shortcut("checklist", title: "待办 · \(todos.active.count)",
                         detail: todos.todayItems.first?.title ?? todos.active.first?.title ?? "记一件事")
            }

            Button {
                AppRouter.shared.openAsk(context: AskContext(tab: AppTab.home.title))
            } label: {
                shortcut("bubble.left.and.bubble.right", title: assistant.isThinking ? "鲸正在回复" : "继续对话",
                         detail: assistant.draft.preview ?? assistant.conversations.current?.title ?? "随手问鲸")
            }
        }
        .buttonStyle(.plain)
    }

    private func shortcut(_ icon: String, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.accentText)
            Text(detail.isEmpty ? "随手问鲸" : detail)
                .font(.body)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
        }
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .padding(Space.m)
        .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
