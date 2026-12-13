import Foundation
import SwiftUI

/// 把本机数据打成一份 JSON，方便换机或留底；也负责从备份恢复。
///
/// v4 在 v3 的待办 / 日记 / 记忆 / 对话 / 日程之上，新增：
/// - `knowledge_base.sqlite`（先 checkpoint WAL 再复制快照）
/// - `briefing_inbox.json`、`memory_hub_v1.json`
/// - `chat_attachments/` 附件原件、`agent_tasks/` 深度任务断点
/// - `share_inbox/` 分享收件箱（有 App Group 落盘时）
///
/// 新资产一律「单个文件失败就跳过并记录」，不让一份坏附件拖垮整次恢复。
enum BackupBuilder {
    /// 当前备份格式版本
    static let formatVersion = 4

    struct ImportResult {
        let todos: Int
        let diaries: Int
        let images: Int
        let scheduledTasks: Int
        let memories: Int
        let conversations: Int
        /// 资料库是否恢复成功
        let knowledgeBase: Bool
        /// 简报收件箱是否恢复成功
        let briefingInbox: Bool
        /// 记忆门面状态是否恢复成功
        let memoryHub: Bool
        /// 恢复的附件文件数
        let attachments: Int
        /// 恢复的深度任务文件数（记录 / 报告）
        let deepTasks: Int
        /// 恢复的分享收件箱文件数
        let shareInbox: Int
        /// 备份 / 恢复时被跳过的文件及原因
        let skipped: [String]
    }

    /// 备份 / 恢复需要读写的位置。生产环境指向 Application Support；
    /// 单测注入临时目录，绝不碰真实用户数据。
    struct Environment {
        var applicationSupport: URL
        var attachmentRoot: URL
        var shareInboxContainer: URL?
        var knowledgeBase: KnowledgeBaseStore
        /// v3 对话写入目标；nil = 写进全局 ConversationStore
        var importConversations: (@MainActor ([ConversationMeta], [UUID: [ChatMessage]]) -> Int)?
        /// 恢复附件后清理无引用文件
        var pruneOrphans: (@MainActor (Set<String>) -> Void)
        var didRestoreBriefingInbox: (@MainActor () -> Void)?
        var didRestoreMemoryHub: (@MainActor () -> Void)?

        @MainActor
        static func production() -> Environment {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            return Environment(
                applicationSupport: base,
                attachmentRoot: ChatAttachmentStore.shared.root,
                shareInboxContainer: ShareInboxStore.appGroup().containerURL,
                knowledgeBase: .shared,
                importConversations: nil,
                pruneOrphans: { ChatAttachmentStore.shared.pruneOrphans(keeping: $0) },
                didRestoreBriefingInbox: { BriefingInboxStore.shared.reload() },
                didRestoreMemoryHub: { MemoryHub.shared.reloadFromDisk() }
            )
        }
    }

    /// 后台解析出的备份内容，回到主线程后再合并进各个 Store
    private struct RestorePayload {
        let version: Int
        let todos: [TodoItem]
        let diaries: [DiaryEntry]
        let scheduledTasks: [ScheduledTask]
        let memories: [AssistantMemoryFact]
        let conversationMetas: [ConversationMeta]
        let conversations: [UUID: [ChatMessage]]
        let images: Int
        /// 备份里的对话引用到的附件相对路径
        let referencedAttachmentPaths: Set<String>
        /// 本机已有对话引用到的附件相对路径
        let localAttachmentPaths: Set<String>
    }

    /// 恢复新资产（文件层面）的结果：每个文件单独成功 / 跳过。
    private struct RestoredAssets {
        var knowledgeBase = false
        var briefingInbox = false
        var memoryHub = false
        var attachments = 0
        var deepTasks = 0
        var shareInbox = 0
        var skipped: [String] = []
    }

    enum ImportError: LocalizedError {
        case unreadable
        case tooLarge
        case invalid(String)
        case unsupportedVersion(Int)

        var errorDescription: String? {
            switch self {
            case .unreadable: return "备份文件打不开"
            case .tooLarge: return "备份文件太大，超过 300 MB"
            case .invalid(let detail): return "备份内容不完整：\(detail)"
            case .unsupportedVersion(let version): return "备份版本 \(version) 太新，当前 App 读不了"
            }
        }
    }

    @MainActor
    static func makeFile(todos: [TodoItem], diary: [DiaryEntry]) async -> URL? {
        // 主线程只取快照；图片读取、base64 和 JSON 编码放到后台，
        // 避免备份大量照片时整页卡住。
        await makeFile(
            todos: todos,
            diary: diary,
            memoryFacts: AssistantMemory.load(),
            scheduledTasks: ScheduledTaskStore.shared.tasks,
            environment: .production()
        )
    }

    /// 可注入环境的重载：单测用临时目录，生产走上面的 `makeFile(todos:diary:)`。
    @MainActor
    static func makeFile(
        todos: [TodoItem],
        diary: [DiaryEntry],
        memoryFacts: [AssistantMemoryFact],
        scheduledTasks: [ScheduledTask],
        environment: Environment
    ) async -> URL? {
        let todosObject = jsonObject(todos)
        let diaryObject = jsonObject(diary)
        let memoryObject = jsonObject(memoryFacts)
        let tasksObject = jsonObject(scheduledTasks)
        let imageNames = Set(diary.flatMap(\.images))

        let support = environment.applicationSupport
        let attachmentRoot = environment.attachmentRoot
        let shareInboxContainer = environment.shareInboxContainer
        let knowledgeBase = environment.knowledgeBase
        // @MainActor store 上的文件名常量先在主线程取出，后台闭包只捕获 String
        let briefingFileName = BriefingInboxStore.fileName
        let memoryHubFileName = MemoryHub.fileName

        return await Task.detached(priority: .userInitiated) { () -> URL? in
            var skipped: [String] = []
            var root: [String: Any] = [:]
            root["version"] = formatVersion
            root["exportedAt"] = ISO8601DateFormatter().string(from: Date())
            root["todos"] = todosObject
            root["diary"] = diaryObject
            root["memory"] = memoryObject
            let conversationObjects = conversationFiles(in: support)
            root["conversations"] = conversationObjects
            root["images"] = diaryImages(imageNames)
            root["scheduledTasks"] = tasksObject

            // 资料库：先 checkpoint 把 -wal 落回主库，再读完整文件快照。
            do {
                let database = try await knowledgeBase.checkpointedDatabaseData()
                if database.isEmpty {
                    skipped.append("knowledge_base.sqlite：快照为空")
                } else {
                    root["knowledgeBase"] = [
                        "fileName": KnowledgeBaseStore.fileName,
                        "byteSize": database.count,
                        "base64": database.base64EncodedString()
                    ]
                }
            } catch {
                skipped.append("knowledge_base.sqlite：\(error.localizedDescription)")
            }

            if let briefing = jsonFileObject(
                support.appendingPathComponent(briefingFileName),
                label: briefingFileName,
                skipped: &skipped
            ) {
                root["briefingInbox"] = briefing
            }
            if let hub = jsonFileObject(
                support.appendingPathComponent(memoryHubFileName),
                label: memoryHubFileName,
                skipped: &skipped
            ) {
                root["memoryHub"] = hub
            }

            let attachmentFiles = directoryFiles(
                attachmentRoot,
                relativeTo: attachmentRoot,
                label: "chat_attachments",
                skipped: &skipped
            )
            root["chatAttachments"] = attachmentFiles

            // 对话里引用了、但磁盘上已经找不到的附件：备份时如实记录
            var referencedAttachments: Set<String> = []
            for object in conversationObjects.values {
                collectAttachmentPaths(in: object, into: &referencedAttachments)
            }
            for path in referencedAttachments.sorted() where attachmentFiles[path] == nil {
                skipped.append("chat_attachments/\(path)：备份时文件不存在")
            }

            let tasksDirectory = support.appendingPathComponent(DeepTaskStore.folderName, isDirectory: true)
            root["agentTasks"] = directoryFiles(
                tasksDirectory,
                relativeTo: tasksDirectory,
                label: "agent_tasks",
                skipped: &skipped
            )

            if let shareInboxContainer {
                let inbox = shareInboxContainer.appendingPathComponent(
                    ShareInboxStore.directoryName,
                    isDirectory: true
                )
                root["shareInbox"] = directoryFiles(
                    inbox,
                    relativeTo: shareInboxContainer,
                    label: ShareInboxStore.directoryName,
                    skipped: &skipped
                )
            }

            if !skipped.isEmpty {
                root["skipped"] = skipped
            }

            guard let data = try? JSONSerialization.data(
                withJSONObject: root,
                options: [.prettyPrinted, .sortedKeys]
            ) else {
                return nil
            }

            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmm"
            let name = "GameMate-backup-\(formatter.string(from: Date())).json"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)

            do {
                try data.write(to: url, options: .atomic)
                return url
            } catch {
                return nil
            }
        }.value
    }

    /// 合并恢复：v3 字段只追加本地没有的 id，不覆盖现有数据；
    /// v4 新资产（资料库 / 收件箱 / 记忆 / 附件 / 任务）按备份文件替换。
    @MainActor
    static func restore(from url: URL, todos store: TodoStore, diary diaryStore: DiaryStore) async throws -> ImportResult {
        try await restore(from: url, todos: store, diary: diaryStore, environment: .production())
    }

    /// 可注入环境的重载：单测用临时目录，生产走上面的 `restore(from:todos:diary:)`。
    @MainActor
    static func restore(
        from url: URL,
        todos store: TodoStore,
        diary diaryStore: DiaryStore,
        environment: Environment
    ) async throws -> ImportResult {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let support = environment.applicationSupport
        let attachmentRoot = environment.attachmentRoot
        let shareInboxContainer = environment.shareInboxContainer
        let knowledgeBase = environment.knowledgeBase
        let briefingFileName = BriefingInboxStore.fileName
        let memoryHubFileName = MemoryHub.fileName

        // 读文件、解析 JSON、解码消息、写回新资产都放后台，避免大备份卡住设置页
        let outcome = try await Task.detached(priority: .userInitiated) { () throws -> (RestorePayload, RestoredAssets) in
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
               size > 300 * 1024 * 1024 {
                throw ImportError.tooLarge
            }

            guard let data = try? Data(contentsOf: url) else {
                throw ImportError.unreadable
            }
            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw ImportError.invalid("不是 GameMate 备份文件")
            }

            let version = root["version"] as? Int ?? 1
            guard version <= formatVersion else {
                throw ImportError.unsupportedVersion(version)
            }

            let todoItems: [TodoItem]
            do {
                todoItems = try decode([TodoItem].self, from: root["todos"]) ?? []
            } catch {
                throw ImportError.invalid("待办数据格式不对")
            }

            let diaryEntries: [DiaryEntry]
            do {
                diaryEntries = try decode([DiaryEntry].self, from: root["diary"]) ?? []
            } catch {
                throw ImportError.invalid("日记数据格式不对")
            }

            let scheduledTasks: [ScheduledTask]
            do {
                scheduledTasks = try decode([ScheduledTask].self, from: root["scheduledTasks"]) ?? []
            } catch {
                throw ImportError.invalid("定时任务数据格式不对")
            }

            let memories = (try? decode([AssistantMemoryFact].self, from: root["memory"])) ?? []

            let conversationData = root["conversations"] as? [String: Any] ?? [:]
            var conversationMetas: [ConversationMeta] = []
            if let indexObject = conversationData["index.json"],
               let list = try? decode([ConversationMeta].self, from: indexObject) {
                conversationMetas = list
            }

            var conversations: [UUID: [ChatMessage]] = [:]
            for (name, object) in conversationData where name != "index.json" {
                guard name.hasSuffix(".json"),
                      let id = UUID(uuidString: String(name.dropLast(5))),
                      let list = try? decode([ChatMessage].self, from: object) else {
                    continue
                }
                conversations[id] = list
            }

            // 从原始 JSON 里宽松地收集附件路径：即使某条消息解码失败，
            // 也不该把它的附件当成孤儿删掉。
            var referencedAttachmentPaths: Set<String> = []
            for object in conversationData.values {
                collectAttachmentPaths(in: object, into: &referencedAttachmentPaths)
            }

            let images = restoreImages(root["images"] as? [String: String] ?? [:])

            var skipped = (root["skipped"] as? [String]) ?? []
            var assets = RestoredAssets()

            // 简报收件箱
            if let object = root["briefingInbox"] {
                let fileURL = support.appendingPathComponent(briefingFileName)
                if writeJSONObject(object, to: fileURL) {
                    assets.briefingInbox = true
                } else {
                    skipped.append("\(briefingFileName)：写入失败")
                }
            }

            // 记忆门面状态
            if let object = root["memoryHub"] {
                let fileURL = support.appendingPathComponent(memoryHubFileName)
                if writeJSONObject(object, to: fileURL) {
                    assets.memoryHub = true
                } else {
                    skipped.append("\(memoryHubFileName)：写入失败")
                }
            }

            // 资料库：替换文件并重开连接；坏文件回滚，保留本地原库
            if let dictionary = root["knowledgeBase"] as? [String: Any] {
                if let encoded = dictionary["base64"] as? String,
                   let database = Data(base64Encoded: encoded) {
                    let expectedSize = dictionary["byteSize"] as? Int
                    if let expectedSize, expectedSize > 0, expectedSize != database.count {
                        skipped.append("knowledge_base.sqlite：大小不一致，备份已损坏")
                    } else {
                        do {
                            try await knowledgeBase.replaceDatabase(with: database)
                            assets.knowledgeBase = true
                        } catch {
                            skipped.append("knowledge_base.sqlite：\(error.localizedDescription)")
                        }
                    }
                } else {
                    skipped.append("knowledge_base.sqlite：数据损坏")
                }
            }

            // 附件原件：逐个写入，单个坏文件只跳过自己
            let attachmentFiles = root["chatAttachments"] as? [String: String] ?? [:]
            for (relativePath, encoded) in attachmentFiles.sorted(by: { $0.key < $1.key }) {
                guard let fileData = Data(base64Encoded: encoded) else {
                    skipped.append("chat_attachments/\(relativePath)：数据损坏")
                    continue
                }
                guard let destination = resolvedURL(for: relativePath, under: attachmentRoot) else {
                    skipped.append("chat_attachments/\(relativePath)：路径非法")
                    continue
                }
                do {
                    try FileManager.default.createDirectory(
                        at: destination.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )
                    try fileData.write(to: destination, options: .atomic)
                    assets.attachments += 1
                } catch {
                    skipped.append("chat_attachments/\(relativePath)：写入失败")
                }
            }

            // 深度任务断点：复制记录 / 报告，删掉旧索引让 `loadIndex()` 扫目录重建
            let tasksDirectory = support.appendingPathComponent(DeepTaskStore.folderName, isDirectory: true)
            let taskFiles = root["agentTasks"] as? [String: String] ?? [:]
            for (name, encoded) in taskFiles.sorted(by: { $0.key < $1.key }) where name != DeepTaskStore.indexFileName {
                guard let fileData = Data(base64Encoded: encoded) else {
                    skipped.append("agent_tasks/\(name)：数据损坏")
                    continue
                }
                guard let destination = resolvedURL(for: name, under: tasksDirectory) else {
                    skipped.append("agent_tasks/\(name)：路径非法")
                    continue
                }
                do {
                    try FileManager.default.createDirectory(
                        at: destination.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )
                    try fileData.write(to: destination, options: .atomic)
                    assets.deepTasks += 1
                } catch {
                    skipped.append("agent_tasks/\(name)：写入失败")
                }
            }
            if assets.deepTasks > 0 {
                try? FileManager.default.removeItem(
                    at: tasksDirectory.appendingPathComponent(DeepTaskStore.indexFileName)
                )
            }

            // 分享收件箱：仅在当前设备拿得到 App Group 容器时恢复
            if let shareInboxContainer {
                let inboxFiles = root["shareInbox"] as? [String: String] ?? [:]
                let prefix = ShareInboxStore.directoryName + "/"
                for (relativePath, encoded) in inboxFiles.sorted(by: { $0.key < $1.key }) {
                    guard relativePath.hasPrefix(prefix) else {
                        skipped.append("\(relativePath)：路径非法")
                        continue
                    }
                    guard let fileData = Data(base64Encoded: encoded) else {
                        skipped.append("\(relativePath)：数据损坏")
                        continue
                    }
                    guard let destination = resolvedURL(for: relativePath, under: shareInboxContainer) else {
                        skipped.append("\(relativePath)：路径非法")
                        continue
                    }
                    do {
                        try FileManager.default.createDirectory(
                            at: destination.deletingLastPathComponent(),
                            withIntermediateDirectories: true
                        )
                        try fileData.write(to: destination, options: .atomic)
                        assets.shareInbox += 1
                    } catch {
                        skipped.append("\(relativePath)：写入失败")
                    }
                }
            }

            assets.skipped = skipped

            let payload = RestorePayload(
                version: version,
                todos: todoItems,
                diaries: diaryEntries,
                scheduledTasks: scheduledTasks,
                memories: memories,
                conversationMetas: conversationMetas,
                conversations: conversations,
                images: images,
                referencedAttachmentPaths: referencedAttachmentPaths,
                localAttachmentPaths: attachmentPathsOnDisk(in: support)
            )
            return (payload, assets)
        }.value

        let payload = outcome.0
        let assets = outcome.1

        // 回到主线程再合并进各个 Store
        let addedTodos = store.restore(payload.todos)
        let addedDiaries = diaryStore.restore(payload.diaries)
        let addedTasks = ScheduledTaskStore.shared.restore(payload.scheduledTasks)
        let addedMemories = AssistantMemory.merge(payload.memories)
        let addedConversations: Int
        if let importConversations = environment.importConversations {
            addedConversations = importConversations(payload.conversationMetas, payload.conversations)
        } else {
            addedConversations = ConversationStore.shared.importBackup(
                metas: payload.conversationMetas,
                messages: payload.conversations
            )
        }

        if assets.briefingInbox {
            environment.didRestoreBriefingInbox?()
        }
        if assets.memoryHub {
            environment.didRestoreMemoryHub?()
        }

        // v4 起附件清单是完整快照：恢复后只保留仍被对话引用的附件。
        // v3 没有附件清单，跳过清理，避免误删本地文件。
        if payload.version >= 4 {
            var keeping = payload.referencedAttachmentPaths
            keeping.formUnion(payload.localAttachmentPaths)
            // 生产环境再并上 ConversationStore 内存里的引用：刚保存、还没落盘的会话
            // 也会让它的附件保留下来。
            if environment.importConversations == nil {
                keeping.formUnion(ConversationStore.shared.referencedAttachmentPaths())
            }
            environment.pruneOrphans(keeping)
        }

        return ImportResult(
            todos: addedTodos,
            diaries: addedDiaries,
            images: payload.images,
            scheduledTasks: addedTasks,
            memories: addedMemories,
            conversations: addedConversations,
            knowledgeBase: assets.knowledgeBase,
            briefingInbox: assets.briefingInbox,
            memoryHub: assets.memoryHub,
            attachments: assets.attachments,
            deepTasks: assets.deepTasks,
            shareInbox: assets.shareInbox,
            skipped: assets.skipped
        )
    }

    // MARK: - 编解码

    private static func decode<T: Decodable>(_ type: T.Type, from object: Any?) throws -> T? {
        guard let object else { return nil }
        let data = try JSONSerialization.data(withJSONObject: object)
        return try JSONDecoder().decode(type, from: data)
    }

    nonisolated private static func diaryImages(_ names: Set<String>) -> [String: String] {
        var output: [String: String] = [:]
        for name in names {
            autoreleasepool {
                guard let data = try? Data(contentsOf: DiaryImageStore.url(for: name)) else { return }
                output[name] = data.base64EncodedString()
            }
        }
        return output
    }

    private static func restoreImages(_ images: [String: String]) -> Int {
        var count = 0
        for (name, base64) in images {
            guard let data = Data(base64Encoded: base64),
                  DiaryImageStore.restore(data, name: name) else { continue }
            count += 1
        }
        return count
    }

    private static func jsonObject<T: Encodable>(_ value: T) -> Any {
        guard let data = try? JSONEncoder().encode(value),
              let object = try? JSONSerialization.jsonObject(with: data) else {
            return []
        }
        return object
    }

    private static func conversationFiles(in support: URL) -> [String: Any] {
        let manager = FileManager.default
        let directory = support.appendingPathComponent("conversations", isDirectory: true)
        guard let files = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return [:]
        }

        var output: [String: Any] = [:]
        for file in files where file.pathExtension == "json" {
            if let data = try? Data(contentsOf: file),
               let object = try? JSONSerialization.jsonObject(with: data) {
                output[file.lastPathComponent] = object
            }
        }
        return output
    }

    /// 本机对话文件里引用到的附件相对路径（恢复后清理孤儿附件时用）
    nonisolated private static func attachmentPathsOnDisk(in support: URL) -> Set<String> {
        let directory = support.appendingPathComponent("conversations", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ) else {
            return []
        }

        var paths: Set<String> = []
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let object = try? JSONSerialization.jsonObject(with: data) else {
                continue
            }
            collectAttachmentPaths(in: object, into: &paths)
        }
        return paths
    }

    /// 递归收集任意 JSON 结构里 `relativePath` 字段的值。
    nonisolated private static func collectAttachmentPaths(in object: Any, into paths: inout Set<String>) {
        if let dictionary = object as? [String: Any] {
            if let relativePath = dictionary["relativePath"] as? String,
               !relativePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                paths.insert(relativePath)
            }
            for value in dictionary.values {
                collectAttachmentPaths(in: value, into: &paths)
            }
        } else if let array = object as? [Any] {
            for value in array {
                collectAttachmentPaths(in: value, into: &paths)
            }
        }
    }

    // MARK: - 文件读写

    /// 读取一个 JSON 文件作为备份里的对象；文件不存在返回 nil，存在但坏了记录跳过。
    nonisolated private static func jsonFileObject(_ url: URL, label: String, skipped: inout [String]) -> Any? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) else {
            skipped.append("\(label)：读取失败")
            return nil
        }
        return object
    }

    /// 目录下所有普通文件 → 相对路径 + base64。单个文件读失败只记录，不中断。
    nonisolated private static func directoryFiles(
        _ directory: URL,
        relativeTo base: URL,
        label: String,
        skipped: inout [String]
    ) -> [String: String] {
        let manager = FileManager.default
        guard manager.fileExists(atPath: directory.path),
              let enumerator = manager.enumerator(
                  at: directory,
                  includingPropertiesForKeys: [.isRegularFileKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return [:]
        }

        var output: [String: String] = [:]
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey]),
                  values.isRegularFile == true else {
                continue
            }
            let relative = relativePath(of: url, under: base)
            autoreleasepool {
                guard let data = try? Data(contentsOf: url) else {
                    skipped.append("\(label)/\(relative)：读取失败")
                    return
                }
                output[relative] = data.base64EncodedString()
            }
        }
        return output
    }

    nonisolated private static func relativePath(of url: URL, under base: URL) -> String {
        let basePath = base.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(basePath + "/") else { return url.lastPathComponent }
        return String(path.dropFirst(basePath.count + 1))
    }

    /// 相对路 → 绝对路径；绝对路径 / `../` 逃逸一律返回 nil
    nonisolated private static func resolvedURL(for relativePath: String, under root: URL) -> URL? {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("/"), !trimmed.hasPrefix("~") else { return nil }
        let candidate = root.appendingPathComponent(trimmed).standardizedFileURL
        let base = root.standardizedFileURL
        guard candidate.path == base.path || candidate.path.hasPrefix(base.path + "/") else { return nil }
        return candidate
    }

    nonisolated private static func writeJSONObject(_ object: Any, to url: URL) -> Bool {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(
                  withJSONObject: object,
                  options: [.prettyPrinted, .sortedKeys]
              ) else {
            return false
        }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}