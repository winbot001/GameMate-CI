import Foundation

/// Dock 展开后固定给 3 条建议：由注册表按当前页面选出，点一下就能直接问 / 直接做。
struct DockSuggestion: Identifiable, Equatable {
    /// 现有的稳定 id（如 `home-next`），保持不变。
    let id: String
    /// 注册表里的动作 id，点击时交给分发器。
    let actionID: String
    let title: String
    let prompt: String
    let icon: String
    /// true = 直接发送；false = 先填进 Ask 输入框，让用户补一句再发。
    var autoSend: Bool = true
}

enum DockSuggestions {
    static func items(
        tab: AppTab,
        context: AskContext,
        todos: [TodoItem]
    ) -> [DockSuggestion] {
        var todoTitle: String?
        var itemTitle: String?
        var detail: String?
        let page: ActionDockPage

        switch tab {
        case .home:
            let next = todos.first(where: { !$0.isDone })
            todoTitle = next?.title
            page = .home(hasTodo: next != nil)

        case .discover:
            let item = context.itemTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
            itemTitle = (item?.isEmpty == false) ? item : nil
            detail = context.pageDetail ?? "资讯"
            page = .discover(hasItem: itemTitle != nil)

        case .notes:
            detail = context.pageDetail ?? "足迹"
            page = .notes

        case .whale:
            let next = todos.first(where: { !$0.isDone })
            todoTitle = next?.title
            page = .home(hasTodo: next != nil)
        }

        let suggestions = ActionRegistry.dockActions(for: page).compactMap { definition -> DockSuggestion? in
            guard let dock = definition.dock else { return nil }
            let title = ActionTemplate.render(
                dock.titleTemplate,
                todo: todoTitle,
                item: itemTitle,
                detail: detail
            )
            let prompt = ActionTemplate.render(
                dock.promptTemplate,
                todo: todoTitle,
                item: itemTitle,
                detail: detail
            )
            guard ActionTemplate.isResolved(title), ActionTemplate.isResolved(prompt) else { return nil }
            return DockSuggestion(
                id: dock.legacyID,
                actionID: definition.id,
                title: title,
                prompt: prompt,
                icon: definition.symbol,
                autoSend: dock.autoSend
            )
        }

        return Array(suggestions.prefix(3))
    }
}