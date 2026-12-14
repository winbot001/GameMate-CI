import XCTest
@testable import GameMate

/// 「用户一句话立规矩」的存储契约：增删改查、启用过滤、极简 systemPrompt 注入、旧文件兼容。
@MainActor
final class UserRuleStoreTests: XCTestCase {

    private var urls: [URL] = []

    override func tearDown() {
        for url in urls {
            try? FileManager.default.removeItem(at: url)
        }
        urls.removeAll()
        super.tearDown()
    }

    private func makeStore() -> (UserRuleStore, URL) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("user_rules_\(UUID().uuidString).json")
        urls.append(url)
        return (UserRuleStore(fileURL: url), url)
    }

    func testAddTrimAndRead() {
        let (store, _) = makeStore()

        let rule = store.add("  介绍开源项目时先写能不能在 Windows 运行和安装命令  ")

        XCTAssertNotNil(rule)
        XCTAssertEqual(rule?.displayText, "介绍开源项目时先写能不能在 Windows 运行和安装命令")
        XCTAssertTrue(rule?.enabled == true)
        XCTAssertEqual(store.rules.count, 1)
    }

    func testBlankAndDuplicateAreRejected() {
        let (store, _) = makeStore()

        XCTAssertNil(store.add("   "))
        XCTAssertNil(store.add(""))

        XCTAssertNotNil(store.add("回答技术问题时给可复制的命令"))
        XCTAssertNil(store.add("回答技术问题时给可复制的命令"))
        XCTAssertEqual(store.rules.count, 1)
    }

    /// 没有启用规则时 promptFragment 必须是空串：提示词里一点都不许多
    func testPromptFragmentIsEmptyWithoutEnabledRules() {
        let (store, _) = makeStore()
        XCTAssertEqual(store.promptFragment, "")

        guard let rule = store.add("先给结论") else {
            return XCTFail("规则没存进去")
        }
        store.setEnabled(false, id: rule.id)
        XCTAssertEqual(store.promptFragment, "")

        store.setEnabled(true, id: rule.id)
        XCTAssertTrue(store.promptFragment.contains(UserRuleStore.promptHeader))
        XCTAssertTrue(store.promptFragment.contains("先给结论"))
    }

    func testOnlyEnabledRulesAreInjected() {
        let (store, _) = makeStore()
        guard let first = store.add("规则甲"),
              let second = store.add("规则乙") else {
            return XCTFail("规则没存进去")
        }
        store.setEnabled(false, id: first.id)

        XCTAssertEqual(store.enabledRules.count, 1)
        XCTAssertEqual(store.enabledCount, 1)
        XCTAssertFalse(store.promptFragment.contains("规则甲"))
        XCTAssertTrue(store.promptFragment.contains(second.displayText))
    }

    func testUpdateAndRemove() {
        let (store, _) = makeStore()
        guard let rule = store.add("旧内容") else {
            return XCTFail("规则没存进去")
        }

        store.update(id: rule.id, content: "  新内容  ")
        XCTAssertEqual(store.rules.first?.displayText, "新内容")

        store.update(id: rule.id, content: "   ")
        XCTAssertEqual(store.rules.first?.displayText, "新内容", "空内容不该覆盖原文")

        store.remove(id: rule.id)
        XCTAssertTrue(store.rules.isEmpty)
        XCTAssertEqual(store.promptFragment, "")
    }

    func testRulesSurviveReload() {
        let (store, url) = makeStore()
        store.add("先写安装命令")
        store.add("不要罗列免责声明")

        let reloaded = UserRuleStore(fileURL: url)

        XCTAssertEqual(reloaded.rules.count, 2)
        XCTAssertTrue(reloaded.promptFragment.contains("先写安装命令"))
        XCTAssertTrue(reloaded.promptFragment.contains("不要罗列免责声明"))
    }

    /// 旧文件缺字段：逐字段 decodeIfPresent 兜住，不能整份丢掉
    func testDecodesLegacyFileWithoutNewFields() throws {
        let (store, url) = makeStore()
        XCTAssertTrue(store.rules.isEmpty)

        let json = #"[{"content":"只看真实数据"}]"#
        try Data(json.utf8).write(to: url, options: .atomic)

        let reloaded = UserRuleStore(fileURL: url)

        XCTAssertEqual(reloaded.rules.count, 1)
        XCTAssertEqual(reloaded.rules.first?.displayText, "只看真实数据")
        XCTAssertTrue(reloaded.rules.first?.enabled == true, "缺 enabled 时默认启用")
        XCTAssertEqual(reloaded.enabledCount, 1)
    }

    func testPromptFragmentListsEveryEnabledRuleInOrder() {
        let (store, _) = makeStore()
        let now = Date()
        store.add("第一条", now: now)
        store.add("第二条", now: now.addingTimeInterval(60))

        let lines = store.promptFragment.components(separatedBy: "\n")
        XCTAssertEqual(lines.first, UserRuleStore.promptHeader)
        XCTAssertEqual(Array(lines.dropFirst()), ["- 第一条", "- 第二条"])
    }
}