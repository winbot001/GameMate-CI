import XCTest
@testable import GameMate

/// 快捷技能的契约：6 个内置技能完整、自定义增删改、隐藏/恢复内置、持久化与旧文件兼容。
@MainActor
final class QuickSkillStoreTests: XCTestCase {

    private var urls: [URL] = []

    override func tearDown() {
        for url in urls {
            try? FileManager.default.removeItem(at: url)
        }
        urls.removeAll()
        super.tearDown()
    }

    private func makeStore() -> (QuickSkillStore, URL) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("quick_skills_\(UUID().uuidString).json")
        urls.append(url)
        return (QuickSkillStore(fileURL: url), url)
    }

    func testSixBuiltinsAreComplete() {
        let builtins = QuickSkillStore.builtins

        XCTAssertEqual(builtins.count, 6)
        XCTAssertEqual(Set(builtins.map(\.id)).count, 6)
        XCTAssertEqual(
            Set(builtins.map(\.name)),
            Set([
                "深读 GitHub 仓库", "今日足迹复盘", "查行情与相关资讯",
                "文字拆成待办", "游戏评测与史低", "技术方案对比"
            ])
        )

        for skill in builtins {
            XCTAssertTrue(skill.isBuiltin)
            XCTAssertFalse(skill.name.isEmpty)
            XCTAssertFalse(skill.summary.isEmpty, "\(skill.name) 缺少说明")
            XCTAssertFalse(skill.template.isEmpty, "\(skill.name) 缺少任务模板")
            XCTAssertFalse(skill.symbol.isEmpty, "\(skill.name) 缺少图标")
            // 纯任务指令：不允许出现人设 / 语气要求
            for banned in ["你是", "人设", "语气", "可爱", "撒娇"] {
                XCTAssertFalse(skill.template.contains(banned), "\(skill.name) 模板里出现了「\(banned)」")
            }
        }

        // 只有「今日足迹复盘」不需要补对象，点一下直接发
        XCTAssertEqual(builtins.filter { !$0.needsSubject }.map(\.name), ["今日足迹复盘"])
        // 需要补对象的都要给占位提示
        for skill in builtins where skill.needsSubject {
            XCTAssertFalse(skill.placeholder.isEmpty, "\(skill.name) 缺少占位提示")
            XCTAssertTrue(skill.seedText.hasSuffix("\n"), "填进输入框的模板要留出补充位置")
        }
    }

    func testStoreShowsBuiltinsByDefault() {
        let (store, _) = makeStore()

        XCTAssertEqual(store.all.count, 6)
        XCTAssertEqual(store.all.filter(\.isBuiltin).count, 6)
        XCTAssertFalse(store.canRestoreBuiltins)
    }

    func testAddUpdateAndRemoveCustomSkill() {
        let (store, _) = makeStore()

        guard let custom = store.add(
            name: "周报整理",
            summary: "把一周待办整理成周报",
            template: "把这周完成的待办整理成周报。"
        ) else {
            return XCTFail("自定义技能没建起来")
        }
        XCTAssertEqual(store.all.count, 7)
        XCTAssertEqual(store.all.last?.id, custom.id)
        XCTAssertFalse(custom.isBuiltin)

        var edited = custom
        edited.name = "周报汇总"
        edited.template = "把这周的待办按项目分组，写成周报。"
        store.update(edited)

        XCTAssertEqual(store.skill(id: custom.id)?.name, "周报汇总")
        XCTAssertEqual(store.skill(id: custom.id)?.template, "把这周的待办按项目分组，写成周报。")

        store.remove(id: custom.id)
        XCTAssertEqual(store.all.count, 6)
        XCTAssertNil(store.skill(id: custom.id))
    }

    func testBlankCustomSkillIsRejected() {
        let (store, _) = makeStore()

        XCTAssertNil(store.add(name: "  ", summary: "x", template: "y"))
        XCTAssertNil(store.add(name: "名字", summary: "x", template: "  "))
        XCTAssertEqual(store.all.count, 6)
    }

    /// 内置技能可以隐藏、编辑，也可以恢复默认
    func testBuiltinCanBeHiddenEditedAndRestored() {
        let (store, _) = makeStore()
        let target = QuickSkillStore.BuiltinID.githubDeepRead

        store.remove(id: target)
        XCTAssertNil(store.skill(id: target))
        XCTAssertEqual(store.all.count, 5)
        XCTAssertTrue(store.canRestoreBuiltins)

        store.restoreBuiltin(id: target)
        XCTAssertNotNil(store.skill(id: target))
        XCTAssertEqual(store.all.count, 6)

        guard var skill = store.skill(id: target) else {
            return XCTFail("内置技能没恢复")
        }
        skill.template = "换一套任务模板。"
        store.update(skill)
        XCTAssertEqual(store.skill(id: target)?.template, "换一套任务模板。")

        store.restoreAllBuiltins()
        let original = QuickSkillStore.builtins.first { $0.id == target }
        XCTAssertEqual(store.skill(id: target)?.template, original?.template)
        XCTAssertFalse(store.canRestoreBuiltins)
    }

    func testSkillsSurviveReload() {
        let (store, url) = makeStore()
        guard let custom = store.add(
            name: "整理书单",
            summary: "把提到的书整理成清单",
            template: "把这段文字里提到的书整理成清单。",
            needsSubject: false
        ) else {
            return XCTFail("自定义技能没建起来")
        }
        store.remove(id: QuickSkillStore.BuiltinID.techCompare)

        let reloaded = QuickSkillStore(fileURL: url)

        XCTAssertEqual(reloaded.skill(id: custom.id)?.name, "整理书单")
        XCTAssertNil(reloaded.skill(id: QuickSkillStore.BuiltinID.techCompare))
        XCTAssertEqual(reloaded.all.count, 6)

        reloaded.restoreAllBuiltins()
        XCTAssertEqual(reloaded.all.count, 7, "恢复默认后是 6 个内置 + 1 个自定义")
        XCTAssertNotNil(reloaded.skill(id: custom.id))
        XCTAssertNotNil(reloaded.skill(id: QuickSkillStore.BuiltinID.techCompare))
    }

    /// 旧文件：只有 customs 一个字段，其它按默认补齐
    func testDecodesLegacySnapshot() throws {
        let (store, url) = makeStore()
        XCTAssertEqual(store.all.count, 6)

        let json = """
        {"customs":[{"id":"custom.old","name":"老技能","summary":"旧版本留下的","template":"做点什么","needsSubject":true,"placeholder":"对象"}]}
        """
        try Data(json.utf8).write(to: url, options: .atomic)

        let reloaded = QuickSkillStore(fileURL: url)

        XCTAssertEqual(reloaded.all.count, 7)
        XCTAssertEqual(reloaded.skill(id: "custom.old")?.name, "老技能")
        XCTAssertEqual(reloaded.skill(id: "custom.old")?.placeholder, "对象")
        XCTAssertFalse(reloaded.skill(id: "custom.old")?.isBuiltin ?? true)
        XCTAssertEqual(reloaded.deletedBuiltinIDsArrayForTest.count, 0)
    }
}

private extension QuickSkillStore {
    /// 只给单测用：确认旧文件里缺失的隐藏列表按空处理
    var deletedBuiltinIDsArrayForTest: [String] {
        canRestoreBuiltins ? ["non-empty"] : []
    }
}