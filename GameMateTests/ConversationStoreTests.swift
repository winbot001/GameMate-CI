import XCTest
@testable import GameMate

@MainActor
final class ConversationStoreTests: XCTestCase {

    /// 每个用例一个临时目录，用完删掉
    private func makeStore() -> (store: ConversationStore, root: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("conversations-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: root)
        }
        return (ConversationStore(root: root), root)
    }

    func testNewConversationBecomesCurrent() {
        let store = makeStore().store
        let id = store.newConversation()

        XCTAssertEqual(store.currentID, id)
        XCTAssertEqual(store.metas.first?.id, id)
    }

    func testSavingMessagesFillsTitleAndPreview() throws {
        let store = makeStore().store
        let id = store.newConversation()

        store.save([
            ChatMessage(role: .user, text: "帮我找附近的咖啡"),
            ChatMessage(role: .assistant, text: "星巴克步行 6 分钟")
        ], into: id)

        let meta = try XCTUnwrap(store.metas.first { $0.id == id })
        XCTAssertEqual(meta.title, "帮我找附近的咖啡")
        XCTAssertEqual(meta.preview, "星巴克步行 6 分钟")
        XCTAssertEqual(store.messages(for: id).count, 2)
    }

    /// 刚用过的排到最前面，列表顺序跟着「最近」走
    func testSavingMovesConversationToTop() {
        let store = makeStore().store
        let first = store.newConversation()
        let second = store.newConversation()
        XCTAssertEqual(store.metas.first?.id, second)

        store.save([ChatMessage(role: .user, text: "旧的那条")], into: first)

        XCTAssertEqual(store.metas.first?.id, first)
    }

    func testDeleteRemovesMessagesAndFallsBack() {
        let store = makeStore().store
        let first = store.newConversation()
        let second = store.newConversation()

        store.delete(second)

        XCTAssertFalse(store.metas.contains { $0.id == second })
        XCTAssertEqual(store.currentID, first)
        XCTAssertTrue(store.messages(for: second).isEmpty)
    }

    /// 只有主动消息的会话也要有标题，不能一直叫「新对话」
    func testAssistantOnlyConversationGetsATitle() {
        let store = makeStore().store
        let id = store.newConversation()

        store.save([ChatMessage(role: .assistant, text: "早。今天有两件到期")], into: id)

        XCTAssertEqual(store.metas.first { $0.id == id }?.title, "早。今天有两件到期")
    }

    /// 用户一开口，标题换成用户那句
    func testUserMessageTakesOverTheTitle() {
        let store = makeStore().store
        let id = store.newConversation()

        store.save([ChatMessage(role: .assistant, text: "早。今天有两件到期")], into: id)
        store.save([
            ChatMessage(role: .assistant, text: "早。今天有两件到期"),
            ChatMessage(role: .user, text: "帮我找附近的咖啡")
        ], into: id)

        XCTAssertEqual(store.metas.first { $0.id == id }?.title, "帮我找附近的咖啡")
    }

    /// 备份恢复只追加本地没有的会话，且标题/正文能立即读到
    func testImportBackupAddsMissingConversationOnly() {
        let (store, _) = makeStore()
        let existing = store.newConversation()
        store.save([ChatMessage(role: .user, text: "本地对话")], into: existing)

        let importedID = UUID()
        let importedMeta = ConversationMeta(
            id: importedID,
            title: "备份标题",
            preview: "备份预览",
            createdAt: Date(),
            updatedAt: Date()
        )
        let importedMessages = [
            ChatMessage(role: .user, text: "来自备份的问题"),
            ChatMessage(role: .assistant, text: "来自备份的回答")
        ]

        let added = store.importBackup(
            metas: [importedMeta],
            messages: [importedID: importedMessages]
        )
        XCTAssertEqual(added, 1)
        XCTAssertEqual(store.metas.first { $0.id == importedID }?.title, "备份标题")
        XCTAssertEqual(store.messages(for: importedID).count, 2)

        let addedAgain = store.importBackup(
            metas: [importedMeta],
            messages: [importedID: importedMessages]
        )
        XCTAssertEqual(addedAgain, 0)
    }

    /// 老版本的单文件对话要搬成第一条，并且把旧文件删掉
    func testLegacyChatIsMigrated() throws {
        let (_, root) = makeStore()
        let legacy = root.appendingPathComponent("assistant_chat.json")
        try JSONEncoder()
            .encode([ChatMessage(role: .user, text: "老的对话")])
            .write(to: legacy)

        let store = ConversationStore(root: root)

        XCTAssertEqual(store.metas.count, 1)
        XCTAssertEqual(store.metas.first?.title, "老的对话")
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
    }
}
