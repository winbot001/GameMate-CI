import XCTest
@testable import GameMate

/// 注册表契约：id 全局唯一、内置技能都有定义、每个动作都有入口、Dock 建议完整。
@MainActor
final class ActionRegistryTests: XCTestCase {

    func testIDsAreGloballyUniqueAndNamespaced() {
        let ids = ActionRegistry.all.map(\.id)

        XCTAssertEqual(Set(ids).count, ids.count, "动作 id 必须全局唯一")
        for id in ids {
            XCTAssertTrue(id.hasPrefix("action.") || id.hasPrefix("skill."), "命名空间不对：\(id)")
        }
        for action in ActionRegistry.all {
            XCTAssertFalse(action.title.isEmpty, "\(action.id) 缺少标题")
            XCTAssertFalse(action.symbol.isEmpty, "\(action.id) 缺少图标")
            XCTAssertFalse(action.keywords.isEmpty, "\(action.id) 缺少关键词")
            XCTAssertFalse(action.scopes.isEmpty, "\(action.id) 缺少入口")
        }
    }

    func testEveryBuiltinSkillHasADefinition() {
        for skill in QuickSkillStore.builtins {
            let id = ActionRegistry.skillID(for: skill)
            guard let definition = ActionRegistry.definition(id: id) else {
                XCTFail("\(skill.name) 没有对应定义")
                continue
            }
            XCTAssertEqual(definition.title, skill.name)
            XCTAssertEqual(definition.symbol, skill.symbol)
            let expectedHint: String? = skill.needsSubject ? skill.placeholder : nil
            XCTAssertEqual(definition.parameterHint, expectedHint)
            XCTAssertTrue(definition.scopes.contains(.chat))
            XCTAssertTrue(definition.id.hasPrefix("skill."))
        }
    }

    func testCustomSkillKeepsUserIDWithPrefix() {
        let skill = QuickSkill(
            id: "custom.ABC-123",
            name: "周报整理",
            summary: "把一周待办整理成周报",
            template: "把这周完成的待办整理成周报。",
            needsSubject: true,
            placeholder: "项目名",
            isBuiltin: false,
            symbol: "doc.text"
        )

        let definition = ActionRegistry.skillDefinition(for: skill)

        XCTAssertEqual(definition.id, "skill.custom.ABC-123")
        XCTAssertEqual(ActionRegistry.rawSkillID(from: definition.id), "custom.ABC-123")
        XCTAssertEqual(definition.execution, .seedSkill)
        XCTAssertEqual(definition.parameterHint, "项目名")
    }

    func testDockSelectionReturnsThreeResolvedSuggestionsPerPage() {
        let pages: [ActionDockPage] = [
            .home(hasTodo: true),
            .home(hasTodo: false),
            .discover(hasItem: true),
            .discover(hasItem: false),
            .notes
        ]

        for page in pages {
            let actions = ActionRegistry.dockActions(for: page)

            XCTAssertEqual(actions.count, 3, "\(page) 应该正好 3 条")
            XCTAssertEqual(Set(actions.map(\.id)).count, 3)
            XCTAssertEqual(Set(actions.map { $0.dock?.legacyID ?? "" }).count, 3)

            for action in actions {
                guard let dock = action.dock else {
                    XCTFail("\(action.id) 不是 Dock 动作")
                    continue
                }
                let title = ActionTemplate.render(
                    dock.titleTemplate,
                    todo: "收尾昨晚的 SwiftUI 笔记",
                    item: "apple / swift-syntax",
                    detail: "资讯"
                )
                let prompt = ActionTemplate.render(
                    dock.promptTemplate,
                    todo: "收尾昨晚的 SwiftUI 笔记",
                    item: "apple / swift-syntax",
                    detail: "资讯"
                )
                XCTAssertTrue(ActionTemplate.isResolved(title), title)
                XCTAssertTrue(ActionTemplate.isResolved(prompt), prompt)
            }
        }
    }

    func testTodayChipsKeepVisibleCopy() {
        XCTAssertEqual(ActionRegistry.definition(id: ActionRegistry.ID.quickNote)?.title, "记一笔")
        XCTAssertEqual(ActionRegistry.definition(id: ActionRegistry.ID.focus25)?.title, "专注 25 分")
        XCTAssertEqual(ActionRegistry.definition(id: ActionRegistry.ID.dailyWin)?.title, "今日小胜")
        XCTAssertEqual(ActionRegistry.definition(id: ActionRegistry.ID.quickNote)?.symbol, "square.and.pencil")
        XCTAssertEqual(ActionRegistry.definition(id: ActionRegistry.ID.focus25)?.symbol, "timer")
        XCTAssertEqual(ActionRegistry.definition(id: ActionRegistry.ID.dailyWin)?.symbol, "flag.fill")
    }
}