import XCTest
@testable import GameMate

/// 备份 v4：资料库 / 简报收件箱 / MemoryHub / 附件 / 深度任务 / 分享收件箱
/// 的 round-trip、v3 兼容、坏文件跳过与密钥排除。
@MainActor
final class BackupBuilderTests: XCTestCase {

    private struct Harness {
        let root: URL
        let support: URL
        let container: URL
        let knowledgeBase: KnowledgeBaseStore
        let attachmentStore: ChatAttachmentStore
        let environment: BackupBuilder.Environment
    }

    private func makeHarness() throws -> Harness {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("backup-v4-\(UUID().uuidString)", isDirectory: true)
        let support = root.appendingPathComponent("support", isDirectory: true)
        let container = root.appendingPathComponent("container", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)

        let knowledgeBase = KnowledgeBaseStore(
            databaseURL: support.appendingPathComponent(KnowledgeBaseStore.fileName)
        )
        let attachments = ChatAttachmentStore(root: support)
        let environment = BackupBuilder.Environment(
            applicationSupport: support,
            attachmentRoot: attachments.root,
            shareInboxContainer: container,
            knowledgeBase: knowledgeBase,
            importConversations: { _, _ in 0 },
            pruneOrphans: { attachments.pruneOrphans(keeping: $0) },
            didRestoreBriefingInbox: nil,
            didRestoreMemoryHub: nil
        )
        return Harness(
            root: root,
            support: support,
            container: container,
            knowledgeBase: knowledgeBase,
            attachmentStore: attachments,
            environment: environment
        )
    }

    private func cleanup(_ harness: Harness) {
        harness.knowledgeBase.close()
        try? FileManager.default.removeItem(at: harness.root)
    }

    private func writeConversations(in support: URL, id: UUID, messages: [ChatMessage]) throws {
        let directory = support.appendingPathComponent("conversations", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(messages)
            .write(to: directory.appendingPathComponent("\(id.uuidString).json"))
        let meta = ConversationMeta(
            id: id,
            title: "附件对话",
            preview: "带附件",
            createdAt: Date(),
            updatedAt: Date()
        )
        try JSONEncoder().encode([meta])
            .write(to: directory.appendingPathComponent("index.json"))
    }

    private func makeBackup(_ harness: Harness) async throws -> (URL, [String: Any]) {
        let url = await BackupBuilder.makeFile(
            todos: [],
            diary: [],
            memoryFacts: [],
            scheduledTasks: [],
            environment: harness.environment
        )
        let backupURL = try XCTUnwrap(url)
        let data = try Data(contentsOf: backupURL)
        let object = try JSONSerialization.jsonObject(with: data)
        let root = try XCTUnwrap(object as? [String: Any])
        return (backupURL, root)
    }

    // MARK: - v4 round trip

    func testV4RoundTripRestoresEveryNewAsset() async throws {
        let harness = try makeHarness()
        defer { cleanup(harness) }

        // 资料库
        _ = try await harness.knowledgeBase.insertText(
            String(repeating: "资料库正文用于备份恢复。", count: 20),
            title: "备份资料",
            kind: .note
        )

        // 简报收件箱
        let briefingURL = harness.support.appendingPathComponent(BriefingInboxStore.fileName)
        let briefing = BriefingInboxStore(fileURL: briefingURL)
        let topic = try XCTUnwrap(briefing.topics.first)
        XCTAssertNotNil(briefing.add(BriefingItem(
            topicId: topic.id,
            topicTitle: topic.title,
            summaryLine: "简报摘要",
            markdownBody: "简报正文"
        )))

        // MemoryHub：迁移标记落在 hub 自己的状态文件里，随备份一起走
        let hubURL = harness.support.appendingPathComponent(MemoryHub.fileName)
        let hub = MemoryHub(
            fileURL: hubURL,
            rules: UserRuleStore(fileURL: harness.support.appendingPathComponent("backup_rules.json")),
            openLoops: OpenLoopStore(fileURL: harness.support.appendingPathComponent("backup_loops.json"))
        )
        _ = hub.migrateIfNeeded()

        // 附件 + 引用它的对话
        let attachmentRelative = try harness.attachmentStore.saveFile(
            data: Data("附件内容".utf8),
            fileName: "笔记.txt"
        )
        let attachment = ChatAttachment(
            kind: .text,
            fileName: "笔记.txt",
            byteSize: 12,
            relativePath: attachmentRelative
        )
        try writeConversations(
            in: harness.support,
            id: UUID(),
            messages: [ChatMessage(role: .user, text: "看看附件", attachments: [attachment])]
        )

        // 深度任务断点
        let taskStore = DeepTaskStore(baseDirectory: harness.support)
        XCTAssertTrue(taskStore.save(deepTaskRecord(steps: [deepTaskStep("s1")])))

        // 分享收件箱
        let shareStore = ShareInboxStore(containerURL: harness.container)
        XCTAssertTrue(shareStore.save(SharePayload(kind: .text, text: "分享内容")))
        XCTAssertNotNil(shareStore.saveImage(Data("图片".utf8)))

        let (backupURL, root) = try await makeBackup(harness)
        XCTAssertEqual(root["version"] as? Int, 4)
        XCTAssertNotNil(root["knowledgeBase"])
        XCTAssertNotNil(root["briefingInbox"])
        XCTAssertNotNil(root["memoryHub"])
        let attachments = try XCTUnwrap(root["chatAttachments"] as? [String: Any])
        XCTAssertNotNil(attachments[attachmentRelative])
        XCTAssertNotNil(root["agentTasks"])
        XCTAssertNotNil(root["shareInbox"])

        // 清空本地：模拟换到一台干净设备
        harness.knowledgeBase.close()
        let manager = FileManager.default
        let support = harness.support
        for name in [KnowledgeBaseStore.fileName, KnowledgeBaseStore.fileName + "-wal", KnowledgeBaseStore.fileName + "-shm"] {
            try? manager.removeItem(at: support.appendingPathComponent(name))
        }
        try? manager.removeItem(at: briefingURL)
        try? manager.removeItem(at: hubURL)
        for name in ["chat_attachments", "agent_tasks", "conversations"] {
            try? manager.removeItem(at: support.appendingPathComponent(name))
        }
        try? manager.removeItem(at: harness.container.appendingPathComponent(ShareInboxStore.directoryName))

        // 恢复
        let restoredKB = KnowledgeBaseStore(
            databaseURL: support.appendingPathComponent(KnowledgeBaseStore.fileName)
        )
        defer { restoredKB.close() }
        let restoredAttachments = ChatAttachmentStore(root: support)
        // 恢复前先放一个没人引用的附件：恢复后应被 pruneOrphans 清掉
        let orphanRelative = try restoredAttachments.saveFile(
            data: Data("孤儿附件".utf8),
            fileName: "orphan.txt"
        )
        let restoredEnvironment = BackupBuilder.Environment(
            applicationSupport: support,
            attachmentRoot: restoredAttachments.root,
            shareInboxContainer: harness.container,
            knowledgeBase: restoredKB,
            importConversations: { _, _ in 0 },
            pruneOrphans: { restoredAttachments.pruneOrphans(keeping: $0) },
            didRestoreBriefingInbox: nil,
            didRestoreMemoryHub: nil
        )

        let result = try await BackupBuilder.restore(
            from: backupURL,
            todos: TodoStore(),
            diary: DiaryStore(),
            environment: restoredEnvironment
        )

        XCTAssertTrue(result.knowledgeBase)
        XCTAssertTrue(result.briefingInbox)
        XCTAssertTrue(result.memoryHub)
        XCTAssertEqual(result.attachments, 1)
        XCTAssertEqual(result.deepTasks, 1)
        XCTAssertEqual(result.shareInbox, 2)
        XCTAssertTrue(result.skipped.isEmpty, "意外跳过：\(result.skipped)")

        // 资料库可打开、内容还在
        let documents = try await restoredKB.documents()
        XCTAssertEqual(documents.count, 1)
        XCTAssertEqual(documents.first?.title, "备份资料")

        // 简报
        let restoredBriefing = BriefingInboxStore(fileURL: briefingURL)
        XCTAssertEqual(restoredBriefing.items.first?.markdownBody, "简报正文")

        // MemoryHub
        let restoredHub = MemoryHub(
            fileURL: hubURL,
            rules: UserRuleStore(fileURL: support.appendingPathComponent("backup_rules.json")),
            openLoops: OpenLoopStore(fileURL: support.appendingPathComponent("backup_loops.json"))
        )
        XCTAssertFalse(restoredHub.migrateIfNeeded(), "备份恢复后迁移标记应保留")

        // 附件文件存在且内容一致
        let attachmentURL = try XCTUnwrap(restoredAttachments.resolvedURL(for: attachmentRelative))
        XCTAssertTrue(manager.fileExists(atPath: attachmentURL.path))
        XCTAssertEqual(try Data(contentsOf: attachmentURL), Data("附件内容".utf8))
        XCTAssertFalse(restoredAttachments.fileExists(relativePath: orphanRelative), "无引用附件应被清理")

        // 任务可枚举
        let restoredTasks = DeepTaskStore(baseDirectory: support)
        XCTAssertEqual(restoredTasks.loadIndex().count, 1)

        // 分享收件箱可读
        let restoredShare = ShareInboxStore(containerURL: harness.container)
        XCTAssertEqual(restoredShare.latest()?.text, "分享内容")
    }

    // MARK: - v3 兼容

    func testV3BackupRestoresOldFieldsWithEmptyNewAssets() async throws {
        let harness = try makeHarness()
        defer { cleanup(harness) }

        let todo = TodoItem(id: UUID(), title: "v3 待办")
        let todoObject = try JSONSerialization.jsonObject(with: JSONEncoder().encode([todo]))
        let root: [String: Any] = [
            "version": 3,
            "exportedAt": "2026-01-01T00:00:00Z",
            "todos": todoObject,
            "diary": [],
            "memory": [],
            "conversations": [:],
            "images": [:],
            "scheduledTasks": []
        ]
        let backupURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("backup-v3-\(UUID().uuidString).json")
        try JSONSerialization.data(withJSONObject: root).write(to: backupURL)
        defer { try? FileManager.default.removeItem(at: backupURL) }

        let result = try await BackupBuilder.restore(
            from: backupURL,
            todos: TodoStore(),
            diary: DiaryStore(),
            environment: harness.environment
        )

        XCTAssertEqual(result.todos, 1, "v3 的旧字段必须照常恢复")
        XCTAssertFalse(result.knowledgeBase)
        XCTAssertFalse(result.briefingInbox)
        XCTAssertFalse(result.memoryHub)
        XCTAssertEqual(result.attachments, 0)
        XCTAssertEqual(result.deepTasks, 0)
        XCTAssertEqual(result.shareInbox, 0)
        XCTAssertTrue(result.skipped.isEmpty, "v3 备份不该把缺失的新字段当成错误：\(result.skipped)")
    }

    // MARK: - 单个文件损坏 / 缺失

    func testBrokenFileIsSkippedAndReportedWhileTheRestRestores() async throws {
        let harness = try makeHarness()
        defer { cleanup(harness) }

        // 本地先放一份资料库内容：坏备份不能把它冲掉
        _ = try await harness.knowledgeBase.insertText(
            String(repeating: "本地保留内容。", count: 20),
            title: "本地资料",
            kind: .note
        )

        // 一份有效附件 + 引用它的对话
        let attachmentRelative = try harness.attachmentStore.saveFile(
            data: Data("有效附件".utf8),
            fileName: "有效.txt"
        )
        let attachment = ChatAttachment(
            kind: .text,
            fileName: "有效.txt",
            byteSize: 12,
            relativePath: attachmentRelative
        )
        try writeConversations(
            in: harness.support,
            id: UUID(),
            messages: [ChatMessage(role: .user, text: "附件", attachments: [attachment])]
        )

        let (backupURL, backupRoot) = try await makeBackup(harness)

        // 篡改备份：资料库换成一段能解码但不是 SQLite 的内容、多一个坏附件、深度任务整段缺失
        var tampered = backupRoot
        tampered["knowledgeBase"] = [
            "fileName": KnowledgeBaseStore.fileName,
            "base64": Data("不是 SQLite 文件".utf8).base64EncodedString()
        ]
        var attachments = try XCTUnwrap(tampered["chatAttachments"] as? [String: Any])
        attachments["files/broken.txt"] = "%%%not-base64%%%"
        tampered["chatAttachments"] = attachments
        tampered.removeValue(forKey: "agentTasks")
        try JSONSerialization.data(withJSONObject: tampered).write(to: backupURL)

        // 清掉附件目录，确保恢复确实重新写入
        let restoredAttachments = ChatAttachmentStore(root: harness.support)
        try? FileManager.default.removeItem(at: restoredAttachments.root)
        let cleanAttachments = ChatAttachmentStore(root: harness.support)

        let environment = BackupBuilder.Environment(
            applicationSupport: harness.support,
            attachmentRoot: cleanAttachments.root,
            shareInboxContainer: harness.container,
            knowledgeBase: harness.knowledgeBase,
            importConversations: { _, _ in 0 },
            pruneOrphans: { cleanAttachments.pruneOrphans(keeping: $0) },
            didRestoreBriefingInbox: nil,
            didRestoreMemoryHub: nil
        )

        let result = try await BackupBuilder.restore(
            from: backupURL,
            todos: TodoStore(),
            diary: DiaryStore(),
            environment: environment
        )

        XCTAssertFalse(result.knowledgeBase)
        XCTAssertEqual(result.attachments, 1, "有效附件仍应恢复")
        XCTAssertEqual(result.deepTasks, 0, "缺失的 agentTasks 按 0 处理")
        XCTAssertTrue(result.skipped.contains { $0.contains("knowledge_base.sqlite") })
        XCTAssertTrue(result.skipped.contains { $0.contains("broken.txt") })

        // 本地资料库还在
        let documents = try await harness.knowledgeBase.documents()
        XCTAssertEqual(documents.first?.title, "本地资料")
        let attachmentURL = try XCTUnwrap(cleanAttachments.resolvedURL(for: attachmentRelative))
        XCTAssertTrue(FileManager.default.fileExists(atPath: attachmentURL.path))
    }

    // MARK: - 不备份密钥

    func testBackupDoesNotContainKeychainOrUserDefaultsSecrets() async throws {
        let harness = try makeHarness()
        defer { cleanup(harness) }

        let keychainKey = "gm.test.backup-api-key"
        let defaultsKey = "gm.test.backup-token"

        // CI 用 `CODE_SIGNING_ALLOWED=NO` 跑模拟器，host app 没有 application-identifier
        // entitlement，Keychain 写入会失败（errSecMissingEntitlement）。这是测试环境限制，
        // 不是备份泄漏；这里不把「Keychain 可写」当作产品断言，但仍保留哨兵值排除检查。
        let keychainSaved = KeychainStore.save("sk-keychain-secret", for: keychainKey)
        UserDefaults.standard.set("ud-defaults-secret", forKey: defaultsKey)
        defer {
            KeychainStore.delete(keychainKey)
            UserDefaults.standard.removeObject(forKey: defaultsKey)
        }

        let (backupURL, root) = try await makeBackup(harness)
        let text = try String(contentsOf: backupURL, encoding: .utf8)

        // 结构白名单：备份只能来自明确列出的来源；UserDefaults / Keychain / 凭据字段
        // 都不在白名单里，这条断言不依赖 Keychain 在当前环境是否可写。
        let allowedKeys: Set<String> = [
            "version", "exportedAt", "todos", "diary", "memory", "conversations",
            "images", "scheduledTasks", "knowledgeBase", "briefingInbox",
            "memoryHub", "chatAttachments", "agentTasks", "shareInbox", "skipped"
        ]
        let unexpectedKeys = Set(root.keys).subtracting(allowedKeys)
        XCTAssertTrue(unexpectedKeys.isEmpty, "备份出现白名单外字段：\(unexpectedKeys)")

        // 只检查 JSON 键名，不扫用户正文：把「真正的密钥键」和普通文本里的词区分开。
        let credentialKeys = Self.credentialKeys(in: root)
        XCTAssertTrue(credentialKeys.isEmpty, "备份出现凭据字段：\(credentialKeys)")

        // UserDefaults 在任何环境都可写，哨兵值必须被排除。
        XCTAssertFalse(text.contains("ud-defaults-secret"))
        XCTAssertFalse(text.contains("sk-keychain-secret"))
        if !keychainSaved {
            print("Keychain 在当前模拟器不可写（CI 无签名），Keychain 来源由白名单结构断言覆盖")
        }
    }

    /// 递归收集 JSON 对象里像凭据的键名（只看键，不看用户正文）。
    private static func credentialKeys(in object: Any) -> [String] {
        let suspects = ["keychain", "apikey", "api_key", "token", "secret", "password", "credential"]
        var hits: [String] = []
        if let dictionary = object as? [String: Any] {
            for (key, value) in dictionary {
                let lower = key.lowercased()
                if suspects.contains(where: { lower.contains($0) }) {
                    hits.append(key)
                }
                hits.append(contentsOf: credentialKeys(in: value))
            }
        } else if let array = object as? [Any] {
            for value in array {
                hits.append(contentsOf: credentialKeys(in: value))
            }
        }
        return hits
    }
}