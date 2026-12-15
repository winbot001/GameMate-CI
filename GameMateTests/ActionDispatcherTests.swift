import XCTest
@testable import GameMate

/// 分发器契约：每个注册 id 都能解析成计划，未知 id 明确 no-op；
/// 计划阶段只做纯逻辑，不写任何数据。
@MainActor
final class ActionDispatcherTests: XCTestCase {
    private let context = ActionContext(
        tab: .home,
        todoTitle: "收尾昨晚的 SwiftUI 笔记",
        itemTitle: "apple / swift-syntax",
        pageDetail: "资讯",
        origin: .chat
    )

    func testEveryRegisteredActionHasAPlan() {
        let skills = QuickSkillStore.builtins
        let parameters = ActionParameters(["text": "记一句", "prompt": "测试提示"])

        for action in ActionRegistry.all {
            XCTAssertNotNil(
                ActionDispatcher.plan(
                    id: action.id,
                    parameters: parameters,
                    context: context,
                    skills: skills
                ),
                "\(action.id) 没有可路由的计划"
            )
        }
    }

    func testEveryBuiltinSkillPlansItsTemplate() {
        for skill in QuickSkillStore.builtins {
            let id = ActionRegistry.skillID(for: skill)
            let plan = ActionDispatcher.plan(
                id: id,
                context: context,
                skills: QuickSkillStore.builtins
            )
            let trimmed = skill.template.trimmingCharacters(in: .whitespacesAndNewlines)

            if skill.needsSubject {
                XCTAssertEqual(plan, .some(.seed(text: trimmed)), skill.name)
            } else {
                XCTAssertEqual(plan, .some(.send(text: trimmed)), skill.name)
            }
        }
    }

    func testUnknownIDIsExplicitNoop() {
        XCTAssertNil(ActionDispatcher.plan(id: "action.unknown"))
        XCTAssertFalse(ActionDispatcher.canRoute(id: "action.unknown"))
        XCTAssertEqual(ActionDispatcher.dispatch(id: "action.unknown"), .noop)
    }

    func testDockPromptParameterWins() {
        let result = ActionDispatcher.dispatch(
            id: ActionRegistry.ID.dockPlanToday,
            parameters: ActionParameters(["prompt": "帮我安排今天，先给最重要的一两件事。"]),
            context: context
        )

        XCTAssertEqual(
            result,
            .openPage(.ask(prompt: "帮我安排今天，先给最重要的一两件事。", autoSend: true))
        )
    }

    func testQuickNoteNeedsInput() {
        XCTAssertEqual(
            ActionDispatcher.dispatch(id: ActionRegistry.ID.quickNote, context: context),
            .needsInput(.quickCapture(.note))
        )
    }

    func testOpenActionsMapToPages() {
        XCTAssertEqual(
            ActionDispatcher.dispatch(id: ActionRegistry.ID.openToday, context: context),
            .openPage(.tab(.home))
        )
        XCTAssertEqual(
            ActionDispatcher.dispatch(id: ActionRegistry.ID.openFootprint, context: context),
            .openPage(.tab(.notes))
        )
        XCTAssertEqual(
            ActionDispatcher.dispatch(id: ActionRegistry.ID.openRitual, context: context),
            .openPage(.ritual)
        )
        XCTAssertEqual(
            ActionDispatcher.dispatch(id: ActionRegistry.ID.completeOneThing, context: context),
            .openPage(.completeOneThing)
        )
        XCTAssertEqual(
            ActionDispatcher.dispatch(id: ActionRegistry.ID.endFocus, context: context),
            .openPage(.endFocus)
        )
        XCTAssertEqual(
            ActionDispatcher.dispatch(id: ActionRegistry.ID.openAsk, context: context),
            .openPage(.ask(prompt: nil, autoSend: false))
        )
    }

    func testEmptyCaptureFailsWithoutWriting() {
        let before = DiaryStore.shared.entries.count

        let result = ActionDispatcher.dispatch(
            id: ActionRegistry.ID.captureEntry,
            parameters: ActionParameters(["text": "   "]),
            context: context
        )

        XCTAssertEqual(result, .failed("这句是空的，我没记。"))
        XCTAssertEqual(DiaryStore.shared.entries.count, before)
    }

    func testCustomSkillPlanUsesUserID() {
        let skill = QuickSkill(
            id: "custom.ABC",
            name: "周报",
            summary: "",
            template: "整理周报。",
            needsSubject: false,
            placeholder: "",
            isBuiltin: false,
            symbol: "doc.text"
        )

        let plan = ActionDispatcher.plan(
            id: ActionRegistry.skillID(for: skill),
            context: context,
            skills: [skill]
        )

        XCTAssertEqual(plan, .some(.send(text: "整理周报。")))
    }
}