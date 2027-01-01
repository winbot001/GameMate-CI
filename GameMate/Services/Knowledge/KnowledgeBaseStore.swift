import Foundation
import SQLite3

/// SQLite 的「值随绑定语句一起拷贝」析构器。
///
/// C 里那个是宏 `SQLITE_TRANSIENT`，Swift 里**看不到**（宏不导出），
/// 只能把 `-1` 按位转成 `sqlite3_destructor_type`。写错的后果是
/// 语句执行完还指着已经释放的 Swift 字符串——随机乱码或崩溃。
private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// 纯本地个人资料库的存储引擎：系统自带 SQLite + FTS5，零第三方依赖。
///
/// 三条硬约定：
/// 1. **只用系统的 `import SQLite3`**，不引任何外部包；所有 C 调用都走本文件内部封装，
///    外部永远看不到 `OpaquePointer`。
/// 2. **每条预编译语句都 `defer { sqlite3_finalize(stmt) }`**，成功、抛错、提前返回都不会漏句柄。
/// 3. **FTS5 建表失败自动降级 `LIKE`**：老设备 / 极个别被裁掉 FTS5 的运行时里，
///    检索照样能用、只是排序弱一点，绝不让「收资料」整条链路崩掉。
///
/// 线程模型：一个实例一条连接，靠内部的串行 `DispatchQueue` 保证串行访问；
/// 写入用显式事务，读用单条语句，界面层不需要关心加锁。
final class KnowledgeBaseStore: @unchecked Sendable {
    /// App 里全局唯一的那一份（落盘 `Application Support/knowledge_base.sqlite`）
    static let shared = KnowledgeBaseStore()

    /// 落盘文件名（相对 `Application Support/`）
    static let fileName = "knowledge_base.sqlite"

    /// 当前 schema 版本。迁移只追加：以后加字段时把这里 +1，并在 `migrateLocked` 里补一段。
    static let schemaVersion = 1

    /// 资料库的可观察健康状态：坏库被备份重建后不再是「永远打不开」。
    enum RecoveryState: Equatable {
        case normal
        /// 检测到损坏：现场已改名备份，当前跑在一份全新的空库上。
        case recovered(backupURL: URL)
        /// 连重建都失败：界面应提示用户手动处理，并允许「重建资料库」再试。
        case failed(reason: String)
    }

    /// FTS5 是否可用；不可用时检索走 `LIKE` 降级
    private(set) var isFTSAvailable = false

    /// 最近一次 FTS 相关失败的原因，诊断用
    private(set) var ftsUnavailableReason: String?

    /// 当前已迁移到的 schema 版本（0 = 还没迁移过）
    private(set) var currentSchemaVersion = 0

    /// 最近一次打开 / 恢复的结果（初始化完成后读取即可，不需要再加锁）
    private(set) var recoveryState: RecoveryState = .normal

    private let queue = DispatchQueue(label: "com.example.gamemate.knowledge.sqlite")
    private var db: OpaquePointer?
    private let databasePath: String
    private let isMemory: Bool
    /// 连接打开失败时记下来：之后每次调用都返回同一个人话错误，不反复重试
    private var openFailure: String?

    // MARK: - 生命周期

    /// 落盘库。目录不存在会自动建。
    convenience init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.init(databaseURL: base.appendingPathComponent(Self.fileName))
    }

    /// 单元测试专用：`:memory:` 内存库，进程退出即销毁，绝不碰到真实资料库
    static func inMemory() -> KnowledgeBaseStore {
        KnowledgeBaseStore(memory: ())
    }

    init(databaseURL: URL) {
        databasePath = databaseURL.path
        isMemory = false
        open()
    }

    private init(memory: ()) {
        databasePath = ":memory:"
        isMemory = true
        open()
    }

    deinit {
        if let db {
            sqlite3_close_v2(db)
        }
        db = nil
    }

    /// 显式关闭（单测里让临时库尽快释放文件锁）
    func close() {
        queue.sync {
            guard let db else { return }
            sqlite3_close_v2(db)
            self.db = nil
        }
    }

    private func open() {
        queue.sync { openLocked() }
    }

    /// 真正离开调用线程：`queue.sync` 会把调用方（过去是主线程）一起卡住，
    /// 换成 `queue.async` + continuation，让界面只 await、不阻塞。
    private func onQueue<T>(_ body: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                do {
                    continuation.resume(returning: try body())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func openLocked(allowRecovery: Bool = true) {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let code = sqlite3_open_v2(databasePath, &handle, flags, nil)
        guard code == SQLITE_OK, let handle else {
            if let handle { sqlite3_close_v2(handle) }
            db = nil
            // 少数系统会在 open 阶段就报 SQLITE_NOTADB（不是普通文件锁问题）。
            // 这也属于「坏库」，应该走备份重建，而不是永久 failed。
            if code == SQLITE_NOTADB, !isMemory, allowRecovery {
                recoverFromCorruptionLocked(reason: "file is not a database")
            } else {
                failOpen("打不开数据库文件（\(code)）")
            }
            return
        }
        db = handle
        openFailure = nil
        sqlite3_busy_timeout(handle, 3_000)
        // WAL 只在落盘库上有意义；内存库设了也只会回落到 memory 模式
        if !isMemory {
            _ = try? execute("PRAGMA journal_mode=WAL;")
        }
        _ = try? execute("PRAGMA foreign_keys=ON;")
        _ = try? execute("PRAGMA synchronous=NORMAL;")

        // 打开后先做一次完整度检查：文件头对但页损坏的库，只有 quick_check 能发现。
        if let corruption = quickCheckFailure() {
            if isMemory {
                failOpen("资料库损坏：\(corruption)")
            } else if allowRecovery {
                recoverFromCorruptionLocked(reason: corruption)
            } else {
                failOpen("资料库文件损坏：\(corruption)")
            }
            return
        }

        do {
            try migrateLocked()
            recoveryState = .normal
        } catch {
            failOpen((error as? LocalizedError)?.errorDescription ?? "建表 / 迁移失败")
        }
    }

    private func failOpen(_ reason: String) {
        if let db {
            sqlite3_close_v2(db)
            self.db = nil
        }
        openFailure = reason
        recoveryState = .failed(reason: reason)
    }

    /// `PRAGMA quick_check` 返回 nil 表示通过；否则返回一段可供展示的损坏原因。
    private func quickCheckFailure() -> String? {
        do {
            return try withStatement("PRAGMA quick_check;") { stmt in
                guard sqlite3_step(stmt) == SQLITE_ROW else {
                    return "quick_check 没有返回结果"
                }
                let result = text(stmt, 0)
                return result.lowercased() == "ok" ? nil : result
            }
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? "quick_check 失败"
        }
    }

    /// 损坏处置：把现场文件改名留档，再开一份全新的空库。
    /// `allowRecovery: false` 防止新库也异常时无限递归。
    private func recoverFromCorruptionLocked(reason: String) {
        AppLog.error("资料库损坏，准备备份重建：\(reason)")
        if let db {
            sqlite3_close_v2(db)
            self.db = nil
        }

        guard !isMemory else {
            failOpen("资料库损坏：\(reason)")
            return
        }

        let backupURL = Self.corruptBackupURL(for: databasePath)
        let manager = FileManager.default
        var moved = false
        for (source, suffix) in [
            (databasePath, ""),
            (databasePath + "-wal", "-wal"),
            (databasePath + "-shm", "-shm")
        ] {
            guard manager.fileExists(atPath: source) else { continue }
            let destination = suffix.isEmpty
                ? backupURL
                : URL(fileURLWithPath: backupURL.path + suffix)
            do {
                try? manager.removeItem(at: destination)
                try manager.moveItem(atPath: source, toPath: destination.path)
                if suffix.isEmpty { moved = true }
            } catch {
                AppLog.error("资料库损坏现场备份失败：\(error.localizedDescription)")
            }
        }

        openFailure = nil
        openLocked(allowRecovery: false)
        guard openFailure == nil, db != nil else { return }
        recoveryState = .recovered(backupURL: moved ? backupURL : URL(fileURLWithPath: databasePath))
    }

    private static func corruptBackupURL(for databasePath: String) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        let base = (databasePath as NSString).deletingPathExtension
        let ext = (databasePath as NSString).pathExtension
        return URL(fileURLWithPath: "\(base).corrupt-\(stamp).\(ext.isEmpty ? "sqlite" : ext)")
    }

    /// 只追加的 schema 迁移：0 → 1 建表；以后每加一版补一段，绝不回删旧数据。
    private func migrateLocked() throws {
        let version = try userVersionLocked()
        if version < 1 {
            try createSchemaLocked()
            try execute("PRAGMA user_version = 1;")
            currentSchemaVersion = 1
        } else {
            currentSchemaVersion = version
        }
        // 未来：if version < 2 { ...; try execute("PRAGMA user_version = 2;") }
    }

    private func userVersionLocked() throws -> Int {
        try withStatement("PRAGMA user_version;") { stmt in
            guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
            return Int(sqlite3_column_int64(stmt, 0))
        }
    }

    // MARK: - 备份 / 恢复

    /// SQLite 文件头；恢复前先校验，防止把半截 / 坏文件换进主库。
    private static let sqliteHeader = Data("SQLite format 3\u{0}".utf8)

    /// 备份前调用：把 WAL 内容落回主库并截断，再读出主库文件快照。
    /// 整个读取在串行队列内完成，快照期间不会插入新的写入。
    func checkpointedDatabaseData() async throws -> Data {
        try await onQueue { [self] in
            guard !isMemory else {
                throw KnowledgeBaseError.databaseUnavailable("内存数据库无法备份")
            }
            try ensureOpen()
            try execute("PRAGMA wal_checkpoint(TRUNCATE);")
            return try Data(contentsOf: URL(fileURLWithPath: databasePath))
        }
    }

    /// 用备份里的库文件替换当前库：关连接 → 换文件 → 重开。
    /// 新文件打不开时回滚到旧库，绝不让一次坏备份毁掉本地资料库。
    func replaceDatabase(with data: Data) async throws {
        try await onQueue { [self] in
            guard !isMemory else {
                throw KnowledgeBaseError.databaseUnavailable("内存数据库无法恢复")
            }
            guard data.starts(with: Self.sqliteHeader) else {
                throw KnowledgeBaseError.databaseUnavailable("备份里的资料库文件损坏")
            }

            let manager = FileManager.default
            let url = URL(fileURLWithPath: databasePath)
            let walURL = URL(fileURLWithPath: databasePath + "-wal")
            let shmURL = URL(fileURLWithPath: databasePath + "-shm")
            let fallbackURL = URL(fileURLWithPath: databasePath + ".restore-old")

            if let db {
                sqlite3_close_v2(db)
                self.db = nil
            }
            try? manager.removeItem(at: fallbackURL)
            let hadExisting = manager.fileExists(atPath: url.path)
            if hadExisting {
                try? manager.moveItem(at: url, to: fallbackURL)
            }
            try? manager.removeItem(at: walURL)
            try? manager.removeItem(at: shmURL)

            do {
                try data.write(to: url, options: .atomic)
            } catch {
                if hadExisting {
                    try? manager.moveItem(at: fallbackURL, to: url)
                }
                openFailure = nil
                openLocked()
                throw error
            }

            openFailure = nil
            openLocked()

            // 新库能开：FTS 索引就在文件里，连接重开后直接可用。
            // 注意：quick_check 不过时 openLocked 会自动「备份重建」，这里不能把
            // 一份刚被判定损坏的备份当成恢复成功——必须要求状态是 normal。
            guard openFailure == nil, db != nil, recoveryState == .normal else {
                if let db {
                    sqlite3_close_v2(db)
                    self.db = nil
                }
                try? manager.removeItem(at: url)
                if hadExisting {
                    try? manager.moveItem(at: fallbackURL, to: url)
                }
                try? manager.removeItem(at: walURL)
                try? manager.removeItem(at: shmURL)
                openFailure = nil
                openLocked()
                throw KnowledgeBaseError.databaseUnavailable("备份里的资料库打不开，已保留本地原库")
            }

            try? manager.removeItem(at: fallbackURL)
        }
    }

    private func createSchemaLocked() throws {
        let documentSQL = """
        CREATE TABLE IF NOT EXISTS documents (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            source_kind TEXT NOT NULL,
            source_url TEXT,
            created_at REAL NOT NULL,
            char_count INTEGER NOT NULL DEFAULT 0,
            chunk_count INTEGER NOT NULL DEFAULT 0,
            summary TEXT NOT NULL DEFAULT '',
            tags_json TEXT NOT NULL DEFAULT '[]',
            content_hash TEXT NOT NULL DEFAULT ''
        );
        """
        let chunkSQL = """
        CREATE TABLE IF NOT EXISTS chunks (
            chunk_id TEXT PRIMARY KEY,
            doc_id TEXT NOT NULL,
            chunk_index INTEGER NOT NULL,
            page_number INTEGER,
            content TEXT NOT NULL,
            tokens TEXT NOT NULL DEFAULT '',
            FOREIGN KEY(doc_id) REFERENCES documents(id) ON DELETE CASCADE
        );
        """
        // 题目要求的口径：标题 token 与正文 token 各占一列，chunk_id / doc_id 只做标注不参与分词
        let ftsSQL = """
        CREATE VIRTUAL TABLE IF NOT EXISTS chunks_fts USING fts5(
            chunk_id UNINDEXED,
            doc_id UNINDEXED,
            title_tokens,
            content_tokens
        );
        """
        let indices = """
        CREATE INDEX IF NOT EXISTS idx_chunks_doc ON chunks(doc_id);
        CREATE INDEX IF NOT EXISTS idx_documents_created ON documents(created_at);
        CREATE INDEX IF NOT EXISTS idx_documents_hash ON documents(content_hash);
        CREATE INDEX IF NOT EXISTS idx_documents_url ON documents(source_url);
        """

        do {
            try execute(documentSQL)
            try execute(chunkSQL)
            try execute(indices)
        } catch {
            throw KnowledgeBaseError.sqlite(
                (error as? LocalizedError)?.errorDescription ?? "建表失败",
                code: -1
            )
        }

        do {
            try execute(ftsSQL)
            isFTSAvailable = true
            ftsUnavailableReason = nil
        } catch {
            // 极个别运行时没编 FTS5：降级 LIKE 检索，绝不崩
            isFTSAvailable = false
            ftsUnavailableReason = (error as? LocalizedError)?.errorDescription ?? "FTS5 不可用"
            AppLog.error("资料库 FTS5 建表失败，已降级为 LIKE 检索：\(ftsUnavailableReason ?? "")")
        }
    }

    // MARK: - 入库

    /// 入库一份文档及其切片。按 `sourceURL` 或内容指纹去重：
    /// 已经收过的同一份资料返回 `.duplicate`，不会多出一份副本。
    @discardableResult
    func insert(
        document: KnowledgeDocument,
        chunks: [KnowledgeChunk]
    ) async throws -> KnowledgeInsertOutcome {
        try await onQueue { [self] in
            try insertLocked(document: document, chunks: chunks)
        }
    }

    /// 只入库一段纯文本（内部会自己切片），返回入库结果
    @discardableResult
    func insertText(
        _ text: String,
        title: String,
        kind: KnowledgeSourceKind,
        sourceURL: String? = nil,
        tags: [String] = [],
        createdAt: Date = Date(),
        options: KnowledgeChunkingOptions = .standard
    ) async throws -> KnowledgeInsertOutcome {
        // 切片与分词也放进串行队列：大文档（PDF / 长回答）整条链路都不占主线程。
        try await onQueue { [self] in
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw KnowledgeBaseError.emptyContent }

            let pages = KnowledgeChunker.pages(fromTranscript: trimmed)
            let chunks = KnowledgeChunker.chunk(pages: pages, sectionTitle: nil, options: options)
            guard !chunks.isEmpty else { throw KnowledgeBaseError.emptyContent }

            let document = KnowledgeDocument(
                title: title.isEmpty ? "未命名资料" : title,
                sourceKind: kind,
                sourceURL: sourceURL,
                createdAt: createdAt,
                tags: tags
            )
            return try self.insertLocked(document: document, chunks: chunks)
        }
    }

    /// 队列内版本的 `insert`（`insertText` 复用，避免在队列里再套一层 async）。
    private func insertLocked(
        document: KnowledgeDocument,
        chunks: [KnowledgeChunk]
    ) throws -> KnowledgeInsertOutcome {
        try ensureOpen()

        let cleaned = chunks.filter { !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !cleaned.isEmpty else { throw KnowledgeBaseError.emptyContent }

        let fullText = cleaned.map(\.content).joined(separator: "\n")
        let hash = document.contentHash.isEmpty
            ? KnowledgeTokenizer.fingerprint(fullText)
            : document.contentHash

        // 回答引用的链接是证据，不是回答的身份。同一个网址可以有多条不同回答和一篇原文。
        let lookupURL = document.sourceKind == .chatAnswer ? nil : document.sourceURL
        if let existing = try existingDocument(sourceURL: lookupURL, contentHash: hash) {
            return .duplicate(existing)
        }

        var record = document
        record.contentHash = hash
        if record.charCount == 0 { record.charCount = fullText.count }
        if record.chunkCount == 0 { record.chunkCount = cleaned.count }
        if record.summary.isEmpty { record.summary = KnowledgeTokenizer.summary(from: fullText) }

        try execute("BEGIN IMMEDIATE TRANSACTION;")
        do {
            try insertDocumentRow(record, hash: hash)
            for chunk in cleaned {
                let chunkID = UUID().uuidString
                let tokens = KnowledgeTokenizer.tokenString(from: chunk.content)
                try insertChunkRow(
                    chunkID: chunkID,
                    docID: record.id,
                    chunk: chunk,
                    tokens: tokens
                )
                if isFTSAvailable {
                    try insertFTSRow(
                        chunkID: chunkID,
                        docID: record.id,
                        title: record.title,
                        tokens: tokens
                    )
                }
            }
            try execute("COMMIT TRANSACTION;")
        } catch {
            _ = try? execute("ROLLBACK TRANSACTION;")
            throw error
        }

        return .inserted(record)
    }

    // MARK: - 检索

    /// 关键词检索，返回 Top K 命中。中文短词、英文仓库名都能召回。
    /// `kinds` 非空时只在指定来源里找（资料库管理页的来源筛选）。
    func search(
        _ query: String,
        limit: Int = 5,
        kinds: Set<KnowledgeSourceKind> = []
    ) async throws -> [KnowledgeHit] {
        let safeLimit = min(max(limit, 1), 50)
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        return try await onQueue { [self] in
            try ensureOpen()
            let byFTS = isFTSAvailable ? searchViaFTS(trimmed, limit: safeLimit, kinds: kinds) : []
            if !byFTS.isEmpty { return byFTS }
            // FTS 没结果或不可用：用 LIKE 再兜一次，宁可能召回也不空手而归
            return searchViaLike(trimmed, limit: safeLimit, kinds: kinds)
        }
    }

    private func searchViaFTS(
        _ query: String,
        limit: Int,
        kinds: Set<KnowledgeSourceKind>
    ) -> [KnowledgeHit] {
        guard let match = KnowledgeTokenizer.ftsQuery(from: query) else { return [] }

        var sql = """
        SELECT c.chunk_id, c.doc_id, c.page_number, c.content,
               d.title, d.source_url, d.created_at, d.source_kind,
               bm25(chunks_fts) AS rank
        FROM chunks_fts
        JOIN chunks c ON c.chunk_id = chunks_fts.chunk_id
        JOIN documents d ON d.id = c.doc_id
        WHERE chunks_fts MATCH ?
        """
        if !kinds.isEmpty {
            let placeholders = Array(repeating: "?", count: kinds.count).joined(separator: ", ")
            sql += " AND d.source_kind IN (\(placeholders))"
        }
        sql += " ORDER BY rank ASC, c.chunk_index ASC LIMIT ?;"

        do {
            return try withStatement(sql) { stmt in
                try bindText(stmt, 1, match)
                var index: Int32 = 2
                for kind in kinds.sorted(by: { $0.rawValue < $1.rawValue }) {
                    try bindText(stmt, index, kind.rawValue)
                    index += 1
                }
                try bindInt(stmt, index, Int64(limit))

                var hits: [KnowledgeHit] = []
                while sqlite3_step(stmt) == SQLITE_ROW {
                    let base = makeHit(stmt, query: query, scoreColumn: 8, rawScoreIsRank: true)
                    hits.append(base)
                }
                return hits
            }
        } catch {
            AppLog.error("资料库 FTS 检索失败，改用 LIKE：\((error as? LocalizedError)?.errorDescription ?? "")")
            return []
        }
    }

    private func searchViaLike(
        _ query: String,
        limit: Int,
        kinds: Set<KnowledgeSourceKind>
    ) -> [KnowledgeHit] {
        let keywords = KnowledgeTokenizer.likeKeywords(from: query)
        guard !keywords.isEmpty else { return [] }

        var sql = """
        SELECT c.chunk_id, c.doc_id, c.page_number, c.content,
               d.title, d.source_url, d.created_at, d.source_kind
        FROM chunks c
        JOIN documents d ON d.id = c.doc_id
        WHERE (
        """
        var clauses: [String] = []
        for _ in keywords {
            clauses.append("(c.content LIKE ? ESCAPE '\\' OR d.title LIKE ? ESCAPE '\\')")
        }
        sql += clauses.joined(separator: " OR ")
        sql += ")"
        if !kinds.isEmpty {
            let placeholders = Array(repeating: "?", count: kinds.count).joined(separator: ", ")
            sql += " AND d.source_kind IN (\(placeholders))"
        }
        sql += " ORDER BY d.created_at DESC, c.chunk_index ASC LIMIT ?;"

        do {
            return try withStatement(sql) { stmt in
                var index: Int32 = 1
                for keyword in keywords {
                    let pattern = "%" + escapeLike(keyword) + "%"
                    try bindText(stmt, index, pattern)
                    try bindText(stmt, index + 1, pattern)
                    index += 2
                }
                for kind in kinds.sorted(by: { $0.rawValue < $1.rawValue }) {
                    try bindText(stmt, index, kind.rawValue)
                    index += 1
                }
                try bindInt(stmt, index, Int64(limit))

                var hits: [KnowledgeHit] = []
                while sqlite3_step(stmt) == SQLITE_ROW {
                    let base = makeHit(stmt, query: query, scoreColumn: nil, rawScoreIsRank: false)
                    hits.append(KnowledgeHit(
                        chunkID: base.chunkID,
                        docID: base.docID,
                        docTitle: base.docTitle,
                        pageNumber: base.pageNumber,
                        snippet: base.snippet,
                        score: overlapScore(content: base.snippet, keywords: keywords),
                        sourceURL: base.sourceURL,
                        createdAt: base.createdAt,
                        sourceKind: base.sourceKind
                    ))
                }
                return hits.sorted { $0.score > $1.score }
            }
        } catch {
            AppLog.error("资料库 LIKE 检索失败：\((error as? LocalizedError)?.errorDescription ?? "")")
            return []
        }
    }

    /// LIKE 降级时的相关性打分：命中关键词越多分越高，纯本地可复现
    private func overlapScore(content: String, keywords: [String]) -> Double {
        let lowered = content.lowercased()
        var score = 0.0
        for keyword in keywords where !keyword.isEmpty {
            let needle = keyword.lowercased()
            var searchStart = lowered.startIndex
            while let range = lowered.range(of: needle, range: searchStart..<lowered.endIndex) {
                score += 1
                searchStart = range.upperBound
                if score > 500 { return score }
            }
        }
        return score
    }

    private func makeHit(
        _ stmt: OpaquePointer,
        query: String,
        scoreColumn: Int32?,
        rawScoreIsRank: Bool
    ) -> KnowledgeHit {
        let chunkID = text(stmt, 0)
        let docID = text(stmt, 1)
        let pageNumber: Int? = sqlite3_column_type(stmt, 2) == SQLITE_NULL
            ? nil
            : Int(sqlite3_column_int64(stmt, 2))
        let content = text(stmt, 3)
        let title = text(stmt, 4)
        let sourceURL = sqlite3_column_type(stmt, 5) == SQLITE_NULL ? nil : text(stmt, 5)
        let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 6))
        let kind = KnowledgeSourceKind(rawValue: text(stmt, 7)) ?? .note

        var score = 0.0
        if let scoreColumn {
            let raw = sqlite3_column_double(stmt, scoreColumn)
            // bm25 越负越相关；翻成正数，越大越相关
            score = rawScoreIsRank ? -raw : raw
        }

        return KnowledgeHit(
            chunkID: chunkID,
            docID: docID,
            docTitle: title,
            pageNumber: pageNumber,
            snippet: KnowledgeTokenizer.snippet(from: content, query: query),
            score: score,
            sourceURL: sourceURL,
            createdAt: createdAt,
            sourceKind: kind
        )
    }

    // MARK: - 查询

    /// 全部文档，新的在前
    func documents(kinds: Set<KnowledgeSourceKind> = []) async throws -> [KnowledgeDocument] {
        try await onQueue { [self] in
            try ensureOpen()
            var sql = """
            SELECT id, title, source_kind, source_url, created_at,
                   char_count, chunk_count, summary, tags_json, content_hash
            FROM documents
            """
            if !kinds.isEmpty {
                let placeholders = Array(repeating: "?", count: kinds.count).joined(separator: ", ")
                sql += " WHERE source_kind IN (\(placeholders))"
            }
            sql += " ORDER BY created_at DESC, title ASC;"

            return try withStatement(sql) { stmt in
                var index: Int32 = 1
                for kind in kinds.sorted(by: { $0.rawValue < $1.rawValue }) {
                    try bindText(stmt, index, kind.rawValue)
                    index += 1
                }
                var result: [KnowledgeDocument] = []
                while sqlite3_step(stmt) == SQLITE_ROW {
                    result.append(try makeDocument(stmt))
                }
                return result
            }
        }
    }

    /// 单份文档；不存在返回 nil
    func document(id: String) async throws -> KnowledgeDocument? {
        try await onQueue { [self] in
            try ensureOpen()
            return try withStatement("""
            SELECT id, title, source_kind, source_url, created_at,
                   char_count, chunk_count, summary, tags_json, content_hash
            FROM documents WHERE id = ? LIMIT 1;
            """) { stmt in
                try bindText(stmt, 1, id)
                guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
                return try makeDocument(stmt)
            }
        }
    }

    /// 一份文档的全部切片，按顺序返回（详情页预览用）
    func chunks(documentID: String) async throws -> [KnowledgeChunkRecord] {
        try await onQueue { [self] in
            try ensureOpen()
            return try withStatement("""
            SELECT chunk_id, doc_id, chunk_index, page_number, content, tokens
            FROM chunks WHERE doc_id = ? ORDER BY chunk_index ASC;
            """) { stmt in
                try bindText(stmt, 1, documentID)
                var result: [KnowledgeChunkRecord] = []
                while sqlite3_step(stmt) == SQLITE_ROW {
                    result.append(KnowledgeChunkRecord(
                        chunkID: text(stmt, 0),
                        docID: text(stmt, 1),
                        chunkIndex: Int(sqlite3_column_int64(stmt, 2)),
                        pageNumber: sqlite3_column_type(stmt, 3) == SQLITE_NULL
                            ? nil
                            : Int(sqlite3_column_int64(stmt, 3)),
                        content: text(stmt, 4),
                        tokens: text(stmt, 5)
                    ))
                }
                return result
            }
        }
    }

    /// 总量统计（资料库页顶部那行字）
    func statistics() async throws -> KnowledgeStatistics {
        try await onQueue { [self] in
            try ensureOpen()
            var stats = KnowledgeStatistics()

            stats.documentCount = try scalarInt("SELECT COUNT(*) FROM documents;")
            stats.chunkCount = try scalarInt("SELECT COUNT(*) FROM chunks;")
            stats.charCount = try scalarInt("SELECT COALESCE(SUM(char_count), 0) FROM documents;")

            var byKind: [KnowledgeSourceKind: Int] = [:]
            try withStatement("SELECT source_kind, COUNT(*) FROM documents GROUP BY source_kind;") { stmt in
                while sqlite3_step(stmt) == SQLITE_ROW {
                    let kind = KnowledgeSourceKind(rawValue: text(stmt, 0)) ?? .note
                    byKind[kind] = Int(sqlite3_column_int64(stmt, 1))
                }
            }
            stats.countsByKind = byKind
            return stats
        }
    }

    /// 有没有这份资料（`sourceURL` 或内容指纹命中都算有）
    func contains(sourceURL: String?, contentHash: String) async throws -> Bool {
        try await onQueue { [self] in
            try ensureOpen()
            return try existingDocument(sourceURL: sourceURL, contentHash: contentHash) != nil
        }
    }

    // MARK: - 删除

    /// 删一份资料：切片与 FTS 索引一起清掉，不留孤儿
    @discardableResult
    func delete(documentID: String) async throws -> Bool {
        try await onQueue { [self] in
            try ensureOpen()
            guard try documentExists(documentID) else { throw KnowledgeBaseError.documentNotFound(documentID) }

            try execute("BEGIN IMMEDIATE TRANSACTION;")
            do {
                if isFTSAvailable {
                    try withStatement("DELETE FROM chunks_fts WHERE doc_id = ?;") { stmt in
                        try bindText(stmt, 1, documentID)
                        guard sqlite3_step(stmt) == SQLITE_DONE else {
                            throw lastError("删除 FTS 索引失败")
                        }
                    }
                }
                try withStatement("DELETE FROM chunks WHERE doc_id = ?;") { stmt in
                    try bindText(stmt, 1, documentID)
                    guard sqlite3_step(stmt) == SQLITE_DONE else {
                        throw lastError("删除切片失败")
                    }
                }
                try withStatement("DELETE FROM documents WHERE id = ?;") { stmt in
                    try bindText(stmt, 1, documentID)
                    guard sqlite3_step(stmt) == SQLITE_DONE else {
                        throw lastError("删除文档失败")
                    }
                }
                try execute("COMMIT TRANSACTION;")
            } catch {
                _ = try? execute("ROLLBACK TRANSACTION;")
                throw error
            }
            return true
        }
    }

    /// 清空整个资料库（设置页「清空资料库」用；单测也拿它重置状态）
    func deleteAll() async throws {
        try await onQueue { [self] in
            try ensureOpen()
            try execute("BEGIN IMMEDIATE TRANSACTION;")
            do {
                if isFTSAvailable {
                    try? execute("DELETE FROM chunks_fts;")
                }
                try execute("DELETE FROM chunks;")
                try execute("DELETE FROM documents;")
                try execute("COMMIT TRANSACTION;")
            } catch {
                _ = try? execute("ROLLBACK TRANSACTION;")
                throw error
            }
        }
    }

    // MARK: - 行级写入

    private func insertDocumentRow(_ document: KnowledgeDocument, hash: String) throws {
        try withStatement("""
        INSERT INTO documents
            (id, title, source_kind, source_url, created_at,
             char_count, chunk_count, summary, tags_json, content_hash)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """) { stmt in
            try bindText(stmt, 1, document.id)
            try bindText(stmt, 2, document.title)
            try bindText(stmt, 3, document.sourceKind.rawValue)
            try bindOptionalText(stmt, 4, document.sourceURL)
            try bindDouble(stmt, 5, document.createdAt.timeIntervalSince1970)
            try bindInt(stmt, 6, Int64(document.charCount))
            try bindInt(stmt, 7, Int64(document.chunkCount))
            try bindText(stmt, 8, document.summary)
            try bindText(stmt, 9, Self.encodeTags(document.tags))
            try bindText(stmt, 10, hash)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw lastError("写入文档失败")
            }
        }
    }

    private func insertChunkRow(
        chunkID: String,
        docID: String,
        chunk: KnowledgeChunk,
        tokens: String
    ) throws {
        try withStatement("""
        INSERT INTO chunks (chunk_id, doc_id, chunk_index, page_number, content, tokens)
        VALUES (?, ?, ?, ?, ?, ?);
        """) { stmt in
            try bindText(stmt, 1, chunkID)
            try bindText(stmt, 2, docID)
            try bindInt(stmt, 3, Int64(chunk.index))
            if let page = chunk.pageNumber {
                try bindInt(stmt, 4, Int64(page))
            } else {
                sqlite3_bind_null(stmt, 4)
            }
            try bindText(stmt, 5, chunk.content)
            try bindText(stmt, 6, tokens)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw lastError("写入切片失败")
            }
        }
    }

    private func insertFTSRow(
        chunkID: String,
        docID: String,
        title: String,
        tokens: String
    ) throws {
        try withStatement("""
        INSERT INTO chunks_fts (chunk_id, doc_id, title_tokens, content_tokens)
        VALUES (?, ?, ?, ?);
        """) { stmt in
            try bindText(stmt, 1, chunkID)
            try bindText(stmt, 2, docID)
            try bindText(stmt, 3, KnowledgeTokenizer.tokenString(from: title))
            try bindText(stmt, 4, tokens)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw lastError("写入 FTS 索引失败")
            }
        }
    }

    // MARK: - 行级读取

    private func makeDocument(_ stmt: OpaquePointer) throws -> KnowledgeDocument {
        KnowledgeDocument(
            id: text(stmt, 0),
            title: text(stmt, 1),
            sourceKind: KnowledgeSourceKind(rawValue: text(stmt, 2)) ?? .note,
            sourceURL: sqlite3_column_type(stmt, 3) == SQLITE_NULL ? nil : text(stmt, 3),
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4)),
            charCount: Int(sqlite3_column_int64(stmt, 5)),
            chunkCount: Int(sqlite3_column_int64(stmt, 6)),
            summary: text(stmt, 7),
            tags: Self.decodeTags(text(stmt, 8)),
            contentHash: text(stmt, 9)
        )
    }

    private func existingDocument(sourceURL: String?, contentHash: String) throws -> KnowledgeDocument? {
        if let sourceURL, !sourceURL.isEmpty {
            let hit = try withStatement("""
            SELECT id, title, source_kind, source_url, created_at,
                   char_count, chunk_count, summary, tags_json, content_hash
            FROM documents WHERE source_url = ? AND source_kind != 'chatAnswer' LIMIT 1;
            """) { stmt in
                try bindText(stmt, 1, sourceURL)
                guard sqlite3_step(stmt) == SQLITE_ROW else { return nil as KnowledgeDocument? }
                return try makeDocument(stmt)
            }
            if let hit { return hit }
        }
        guard !contentHash.isEmpty else { return nil }
        return try withStatement("""
        SELECT id, title, source_kind, source_url, created_at,
               char_count, chunk_count, summary, tags_json, content_hash
        FROM documents WHERE content_hash = ? LIMIT 1;
        """) { stmt in
            try bindText(stmt, 1, contentHash)
            guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
            return try makeDocument(stmt)
        }
    }

    private func documentExists(_ id: String) throws -> Bool {
        try withStatement("SELECT 1 FROM documents WHERE id = ? LIMIT 1;") { stmt in
            try bindText(stmt, 1, id)
            return sqlite3_step(stmt) == SQLITE_ROW
        }
    }

    private func scalarInt(_ sql: String) throws -> Int {
        try withStatement(sql) { stmt in
            guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
            return Int(sqlite3_column_int64(stmt, 0))
        }
    }

    // MARK: - 重建

    /// 坏库兜底：丢掉当前文件（含 -wal / -shm），重新开一份空库并建表。
    /// 即使初始化时 `openFailure` 了也能调用，让「重建资料库」不会被永久锁死。
    /// 注意：这会删除全部资料，界面侧必须先向用户确认。
    func rebuild() async throws {
        try await onQueue { [self] in
            if let db {
                sqlite3_close_v2(db)
                self.db = nil
            }
            openFailure = nil
            currentSchemaVersion = 0
            isFTSAvailable = false
            ftsUnavailableReason = nil
            recoveryState = .normal

            if !isMemory {
                let manager = FileManager.default
                for path in [databasePath, databasePath + "-wal", databasePath + "-shm"] {
                    try? manager.removeItem(atPath: path)
                }
            }

            openLocked(allowRecovery: false)
            if let openFailure {
                throw KnowledgeBaseError.databaseUnavailable(openFailure)
            }
            guard db != nil else {
                throw KnowledgeBaseError.databaseUnavailable("重建后仍打不开数据库")
            }
        }
    }

    // MARK: - SQLite 基础封装

    private func ensureOpen() throws {
        // 初始化时失败不要永久锁死：每次调用给一次重开机会（磁盘临时满 / 文件锁释放后能自愈）。
        if openFailure != nil {
            openLocked()
        }
        if let openFailure {
            throw KnowledgeBaseError.databaseUnavailable(openFailure)
        }
        guard db != nil else {
            throw KnowledgeBaseError.databaseUnavailable("数据库连接已关闭")
        }
    }

    private func execute(_ sql: String) throws {
        guard let db else {
            throw KnowledgeBaseError.databaseUnavailable("数据库连接已关闭")
        }
        var message: UnsafeMutablePointer<CChar>?
        let code = sqlite3_exec(db, sql, nil, nil, &message)
        if code != SQLITE_OK {
            let detail = message.map { String(cString: $0) } ?? lastErrorMessage()
            if let message { sqlite3_free(message) }
            throw KnowledgeBaseError.sqlite(detail, code: code)
        }
        if let message { sqlite3_free(message) }
    }

    /// 预编译 + **必定 finalize**：成功、抛错、提前 return 三条路径都释放语句句柄
    private func withStatement<T>(_ sql: String, _ body: (OpaquePointer) throws -> T) throws -> T {
        guard let db else {
            throw KnowledgeBaseError.databaseUnavailable("数据库连接已关闭")
        }
        var stmt: OpaquePointer?
        let code = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard code == SQLITE_OK, let stmt else {
            if let stmt { sqlite3_finalize(stmt) }
            throw KnowledgeBaseError.sqlite(lastErrorMessage(), code: code)
        }
        defer { sqlite3_finalize(stmt) }
        return try body(stmt)
    }

    private func lastErrorMessage() -> String {
        guard let db, let message = sqlite3_errmsg(db) else { return "未知错误" }
        return String(cString: message)
    }

    private func lastError(_ prefix: String) -> KnowledgeBaseError {
        KnowledgeBaseError.sqlite(
            prefix + "：" + lastErrorMessage(),
            code: db.map { sqlite3_errcode($0) } ?? -1
        )
    }

    private func bindText(_ stmt: OpaquePointer, _ index: Int32, _ value: String) throws {
        // 关键：最后一个参数必须是 SQLITE_TRANSIENT 的等价物，
        // 让 SQLite 立刻拷贝一份，语句执行完不再指向已释放的 Swift 字符串。
        let code = sqlite3_bind_text(stmt, index, value, -1, sqliteTransient)
        guard code == SQLITE_OK else {
            throw KnowledgeBaseError.sqlite(lastErrorMessage(), code: code)
        }
    }

    private func bindOptionalText(_ stmt: OpaquePointer, _ index: Int32, _ value: String?) throws {
        guard let value, !value.isEmpty else {
            sqlite3_bind_null(stmt, index)
            return
        }
        try bindText(stmt, index, value)
    }

    private func bindInt(_ stmt: OpaquePointer, _ index: Int32, _ value: Int64) throws {
        let code = sqlite3_bind_int64(stmt, index, value)
        guard code == SQLITE_OK else {
            throw KnowledgeBaseError.sqlite(lastErrorMessage(), code: code)
        }
    }

    private func bindDouble(_ stmt: OpaquePointer, _ index: Int32, _ value: Double) throws {
        let code = sqlite3_bind_double(stmt, index, value)
        guard code == SQLITE_OK else {
            throw KnowledgeBaseError.sqlite(lastErrorMessage(), code: code)
        }
    }

    private func text(_ stmt: OpaquePointer, _ index: Int32) -> String {
        guard let pointer = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: pointer)
    }

    /// LIKE 里的通配符必须转义，否则用户搜 `100%` 会把整库都匹配出来
    private func escapeLike(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    // MARK: - tags 编解码

    static func encodeTags(_ tags: [String]) -> String {
        let cleaned = tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !cleaned.isEmpty,
              let data = try? JSONEncoder().encode(cleaned),
              let text = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return text
    }

    static func decodeTags(_ raw: String) -> [String] {
        guard let data = raw.data(using: .utf8),
              let list = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return list
    }
}
