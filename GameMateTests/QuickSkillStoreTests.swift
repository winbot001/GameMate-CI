import XCTest
@testable import GameMate

/// 快捷技能旧数据兼容：六个内置技能已下线，自定义技能与旧文件仍可读。
@MainActor
final class QuickSkillStoreTests: XCTestCase {
    private var urls: [URL] = []

    override func tearDown() {
        for url in urls { try? FileManager.default.removeItem(at: url) }
        urls.removeAll()
        super.tearDown()
    }

    private func makeStore() -> (QuickSkillStore, URL) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("quick_skills_\(UUID().uuidString).json")
        urls.append(url)
        return (QuickSkillStore(fileURL: url), url)
    }

    func testBuiltinsAreRetired() {
        XCTAssertTrue(QuickSkillStore.builtins.isEmpty)
        let (store, _) = makeStore()
        XCTAssertTrue(store.all.isEmpty)
    }

    func testAddUpdateAndRemoveCustomSkill() {
        let (store, _) = makeStore()
        guard let custom = store.add(
            name: "周报整理",
            summary: "把一周待办整理成周报",
            template: "把这周完成的待办整理成周报。"
        ) else { return XCTFail("自定义技能没建起来") }
        XCTAssertEqual(store.all.count, 1)
        var edited = custom
        edited.name = "周报汇总"
        store.update(edited)
        XCTAssertEqual(store.skill(id: custom.id)?.name, "周报汇总")
        store.remove(id: custom.id)
        XCTAssertTrue(store.all.isEmpty)
    }

    func testBlankCustomSkillIsRejected() {
        let (store, _) = makeStore()
        XCTAssertNil(store.add(name: "  ", summary: "x", template: "y"))
        XCTAssertNil(store.add(name: "名字", summary: "x", template: "  "))
    }

    func testDecodesLegacySnapshotWithBuiltinOverrides() throws {
        let (_, url) = makeStore()
        let json = """
        {"version":1,"customs":[{"id":"custom.old","name":"老技能","summary":"旧版本留下的","template":"做点什么","needsSubject":true,"placeholder":"对象"}],"overrides":[{"id":"builtin.github-deep-read","name":"旧内置","summary":"旧","template":"旧模板","isBuiltin":true}],"deletedBuiltinIDs":["builtin.tech-compare"]}
        """
        try Data(json.utf8).write(to: url, options: .atomic)
        let reloaded = QuickSkillStore(fileURL: url)
        XCTAssertEqual(reloaded.all.count, 1)
        XCTAssertEqual(reloaded.skill(id: "custom.old")?.name, "老技能")
        XCTAssertFalse(reloaded.skill(id: "custom.old")?.isBuiltin ?? true)
    }
}
