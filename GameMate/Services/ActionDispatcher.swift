import Foundation

/// 一次动作请求的可选参数。文本类动作走 `text`，Dock 建议把已渲染好的提示词走 `prompt`。
struct ActionParameters: Equatable {
    var values: [String: String]

    init(_ values: [String: String] = [:]) {
        self.values = values
    }

    subscript(key: String) -> String? {
        values[key]
    }

    /// 文本类动作的正文。
    var text: String? { values["text"] }

    /// Dock 建议已渲染好的提示词。
    var prompt: String? { values["prompt"] }

    static let empty = ActionParameters()
}

/// 执行动作时的上下文：当前页面、正在看的条目/待办。
struct ActionContext: Equatable {
    var tab: AppTab
    var todoTitle: String?
    var itemTitle: String?
    var pageDetail: String?
    var origin: ActionScope

    init(
        tab: AppTab = .home,
        todoTitle: String? = nil,
        itemTitle: String? = nil,
        pageDetail: String? = nil,
        origin: ActionScope = .chat
    ) {
        self.tab = tab
        self.todoTitle = todoTitle
        self.itemTitle = itemTitle
        self.pageDetail = pageDetail
        self.origin = origin
    }
}

/// 需要上层打开页面（分发器不直接碰 UI）。
enum ActionPage: Equatable {
    case tab(AppTab)
    case ask(prompt: String?, autoSend: Bool)
    case ritual
    case completeOneThing
    case endFocus
}

/// 需要用户先输入。
enum ActionInput: Equatable {
    case quickCapture(ActionCaptureKind)
    case seedPrompt(text: String)
}

/// 统一结果：成功 / 需要打开页面 / 需要用户输入 / 失败 / 未知 id 的明确 no-op。
enum ActionDispatchResult: Equatable {
    case completed(String?)
    case openPage(ActionPage)
    case needsInput(ActionInput)
    case failed(String)
    case noop

    var isNoop: Bool {
        if case .noop = self { return true }
        return false
    }
}

/// 纯逻辑计划：先把 id 解析成「要做什么」，再交给 perform 调现有 Service。
/// 单测只跑 plan，不碰任何 Store。
enum ActionPlan: Equatable {
    case quickCapture(ActionCaptureKind)
    case toggleFocus
    case dailyWin
    case captureEntry(text: String)
    case seed(text: String)
    case send(text: String)
    case ask(prompt: String?, autoSend: Bool)
    case openTab(AppTab)
    case ritual
    case completeOneThing
    case endFocus
}

/// 快捷动作的唯一分发器。业务仍落在现有 Service，这里只做路由与结果归一。
@MainActor
enum ActionDispatcher {
    /// 某个 id 是否已知（包括保留原实现与预留的分享位）。
    static func canRoute(id: String, skills: [QuickSkill]? = nil) -> Bool {
        plan(id: id, parameters: .empty, context: ActionContext(), skills: skills) != nil
    }

    /// 解析 id + 参数 + 上下文；未知 id 返回 nil。
    static func plan(
        id: String,
        parameters: ActionParameters = .empty,
        context: ActionContext = ActionContext(),
        skills: [QuickSkill]? = nil
    ) -> ActionPlan? {
        if let rawSkillID = ActionRegistry.rawSkillID(from: id) {
            return skillPlan(rawID: rawSkillID, skills: skills)
        }

        guard let definition = ActionRegistry.definition(id: id) else { return nil }

        switch definition.execution {
        case .quickCapture(let kind):
            return .quickCapture(kind)

        case .toggleFocus:
            return .toggleFocus

        case .dailyWin:
            return .dailyWin

        case .captureEntry:
            return .captureEntry(text: parameters.text ?? "")

        case .seedSkill, .sendSkill:
            guard let rawSkillID = ActionRegistry.rawSkillID(from: id) else { return nil }
            return skillPlan(rawID: rawSkillID, skills: skills)

        case .ask(let prompt, let autoSend):
            return .ask(
                prompt: resolvedPrompt(definition, parameters: parameters, context: context, fallback: prompt),
                autoSend: autoSend
            )

        case .openTab(let tab):
            return .openTab(tab)

        case .ritual:
            return .ritual

        case .completeOneThing:
            return .completeOneThing

        case .endFocus:
            return .endFocus
        }
    }

    /// 执行：只调用现有 Service，不重写业务逻辑。
    static func dispatch(
        id: String,
        parameters: ActionParameters = .empty,
        context: ActionContext = ActionContext(),
        skills: [QuickSkill]? = nil
    ) -> ActionDispatchResult {
        guard let plan = plan(id: id, parameters: parameters, context: context, skills: skills) else {
            return .noop
        }
        return perform(plan)
    }

    static func perform(_ plan: ActionPlan) -> ActionDispatchResult {
        switch plan {
        case .quickCapture(let kind):
            return .needsInput(.quickCapture(kind))

        case .toggleFocus:
            if FocusSessionStore.shared.isActive {
                FocusSessionStore.shared.cancel()
            } else {
                FocusSessionStore.shared.start()
            }
            return .completed(nil)

        case .dailyWin:
            return performDailyWin()

        case .captureEntry(let text):
            guard let content = QuickCaptureLogic.normalized(text) else {
                return .failed("这句是空的，我没记。")
            }
            var entry = DiaryEntry()
            entry.text = content
            DiaryStore.shared.add(entry)
            WidgetSnapshotService.refresh(
                todos: TodoStore.shared,
                diary: DiaryStore.shared,
                experience: ExperienceStore.shared
            )
            return .completed(QuickCaptureLogic.confirmation(for: content))

        case .seed(let text):
            return .needsInput(.seedPrompt(text: text))

        case .send(let text):
            return .openPage(.ask(prompt: text, autoSend: true))

        case .ask(let prompt, let autoSend):
            return .openPage(.ask(prompt: prompt, autoSend: autoSend))

        case .openTab(let tab):
            return .openPage(.tab(tab))

        case .ritual:
            return .openPage(.ritual)

        case .completeOneThing:
            return .openPage(.completeOneThing)

        case .endFocus:
            return .openPage(.endFocus)
        }
    }

    // MARK: - 私有

    private static func skillPlan(rawID: String, skills: [QuickSkill]?) -> ActionPlan? {
        let catalog = skills ?? QuickSkillStore.shared.all
        guard let skill = catalog.first(where: { $0.id == rawID }) else { return nil }
        let template = skill.template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !template.isEmpty else { return nil }
        return skill.needsSubject ? .seed(text: template) : .send(text: template)
    }

    private static func resolvedPrompt(
        _ definition: ActionDefinition,
        parameters: ActionParameters,
        context: ActionContext,
        fallback: String?
    ) -> String? {
        if let explicit = parameters["prompt"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !explicit.isEmpty {
            return explicit
        }
        guard let template = definition.dock?.promptTemplate else { return fallback }
        let rendered = ActionTemplate.render(
            template,
            todo: context.todoTitle,
            item: context.itemTitle,
            detail: context.pageDetail
        )
        return ActionTemplate.isResolved(rendered) ? rendered : definition.title
    }

    private static func performDailyWin() -> ActionDispatchResult {
        guard let item = TodoStore.shared.active.first else {
            return .needsInput(.quickCapture(.win))
        }
        let index = TodoStore.shared.items.firstIndex(where: { $0.id == item.id }) ?? 0
        TodoStore.shared.toggle(item)
        ActionReceiptStore.shared.record(
            action: "todo.complete",
            target: item.title,
            summary: "今日小胜 · \(item.title)",
            payload: .restoreTodo(item, index: index)
        )
        return .completed(nil)
    }
}