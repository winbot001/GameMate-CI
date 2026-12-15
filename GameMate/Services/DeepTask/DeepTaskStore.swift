import Foundation

/// 深度任务的本地仓库。
///
/// 落盘布局（全部在 Application Support 下，纯本地、不联网）：
/// ```
/// agent_tasks/
///   index.json                 # 历史列表（轻量索引，不读大 JSON）
///   <taskId>.json              # 完整 DeepTaskRecord（断点续跑靠它）
///   <taskId>.html              # 离线单文件报告
/// ```
/// 最多保留最近 30 条任务；超出时按 `updatedAt` 从旧到新删，磁盘不会无限增长。
final class DeepTaskStore {
    /// 最近 30 条
    static let maxRecords = 30
    static let folderName = "agent_tasks"
    static let indexFileName = "index.json"

    static let shared = DeepTaskStore()

    /// 任务目录的父目录（单测注入临时目录，绝不碰真实 Application Support）
    let baseDirectory: URL

    private let fileManager: FileManager
    private let lock = NSLock()

    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    init(baseDirectory: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        if let baseDirectory {
            self.baseDirectory = baseDirectory
        } else {
            let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            self.baseDirectory = base
        }
        try? fileManager.createDirectory(at: tasksDirectoryURL, withIntermediateDirectories: true)
    }

    // MARK: - 路径

    var tasksDirectoryURL: URL {
        baseDirectory.appendingPathComponent(Self.folderName, isDirectory: true)
    }

    var indexURL: URL {
        tasksDirectoryURL.appendingPathComponent(Self.indexFileName)
    }

    func recordURL(taskID: String) -> URL {
        tasksDirectoryURL.appendingPathComponent(safeName(taskID) + ".json")
    }

    func htmlURL(taskID: String) -> URL {
        tasksDirectoryURL.appendingPathComponent(safeName(taskID) + ".html")
    }

    /// `htmlRelativePath` 里存的相对路径口径：`agent_tasks/<taskId>.html`
    static func relativeHTMLPath(taskID: String) -> String {
        "\(folderName)/\(taskID).html"
    }

    func url(forRelativeHTMLPath path: String) -> URL {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return tasksDirectoryURL }
        if trimmed.hasPrefix(Self.folderName + "/") {
            let name = String(trimmed.dropFirst(Self.folderName.count + 1))
            return tasksDirectoryURL.appendingPathComponent(name)
        }
        return baseDirectory.appendingPathComponent(trimmed)
    }

    /// 任务 id 直接当文件名：剔掉路径分隔符，防目录穿越
    private func safeName(_ taskID: String) -> String {
        let cleaned = taskID
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: "..", with: "-")
        return cleaned.isEmpty ? UUID().uuidString : cleaned
    }

    // MARK: - 读

    func loadRecord(taskID: String) -> DeepTaskRecord? {
        lock.lock()
        defer { lock.unlock() }
        return loadRecordLocked(taskID: taskID)
    }

    private func loadRecordLocked(taskID: String) -> DeepTaskRecord? {
        let url = recordURL(taskID: taskID)
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try JSONDecoder().decode(DeepTaskRecord.self, from: data)
        } catch {
            AppLog.error("深度任务读取失败 \(taskID)：\(error.localizedDescription)")
            return nil
        }
    }

    /// 历史列表：优先读索引；索引坏了就扫目录重建，不让历史整块消失
    func loadIndex() -> [DeepTaskIndexEntry] {
        lock.lock()
        defer { lock.unlock() }
        return loadIndexLocked()
    }

    private func loadIndexLocked() -> [DeepTaskIndexEntry] {
        let all = readIndexEntriesLocked()
        let trimmed = Self.trimmed(all, limit: Self.maxRecords)
        // 索引里超过上限的旧任务，连记录和报告一起清掉，磁盘不会无限增长
        if all.count > trimmed.count {
            let keep = Set(trimmed.map(\.id))
            for entry in all where !keep.contains(entry.id) {
                removeFilesLocked(taskID: entry.id)
            }
        }
        return trimmed
    }

    private func readIndexEntriesLocked() -> [DeepTaskIndexEntry] {
        if let data = try? Data(contentsOf: indexURL) {
            if let file = try? JSONDecoder().decode(DeepTaskIndexFile.self, from: data) {
                return file.entries
            }
            if let entries = try? JSONDecoder().decode([DeepTaskIndexEntry].self, from: data) {
                return entries
            }
        }
        return rebuildIndexLocked()
    }

    /// 目录里的任务 JSON 比索引更可信：索引丢了就扫一遍重建
    private func rebuildIndexLocked() -> [DeepTaskIndexEntry] {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: tasksDirectoryURL,
            includingPropertiesForKeys: nil
        ) else {
            return []
        }
        var entries: [DeepTaskIndexEntry] = []
        for url in urls where url.pathExtension.lowercased() == "json" {
            if url.lastPathComponent == Self.indexFileName { continue }
            guard let data = try? Data(contentsOf: url),
                  let record = try? JSONDecoder().decode(DeepTaskRecord.self, from: data) else {
                continue
            }
            entries.append(DeepTaskIndexEntry(record: record))
        }
        let trimmed = Self.trimmed(entries, limit: Self.maxRecords)
        let keep = Set(trimmed.map(\.id))
        for entry in entries where !keep.contains(entry.id) {
            removeFilesLocked(taskID: entry.id)
        }
        writeIndexLocked(trimmed)
        return trimmed
    }

    /// 全部任务（新的在前）。历史页只读索引；真要续跑再单独读整份记录。
    func loadAllRecords() -> [DeepTaskRecord] {
        lock.lock()
        let entries = loadIndexLocked()
        lock.unlock()

        var records: [DeepTaskRecord] = []
        for entry in entries {
            if let record = loadRecord(taskID: entry.id) {
                records.append(record)
            }
        }
        return records.sorted { $0.updatedAt > $1.updatedAt }
    }

    func readHTML(taskID: String, relativePath: String? = nil) -> String? {
        let url: URL
        if let relativePath, !relativePath.isEmpty {
            url = self.url(forRelativeHTMLPath: relativePath)
        } else {
            url = htmlURL(taskID: taskID)
        }
        return (try? String(contentsOf: url, encoding: .utf8))
    }

    // MARK: - 写

    /// 保存整份任务并同步索引。返回 false 表示磁盘写失败（界面会提示，不假装成功）。
    @discardableResult
    func save(_ record: DeepTaskRecord) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        do {
            try fileManager.createDirectory(at: tasksDirectoryURL, withIntermediateDirectories: true)
            let data = try encoder.encode(record)
            try data.write(to: recordURL(taskID: record.id), options: .atomic)
        } catch {
            AppLog.error("深度任务保存失败 \(record.id)：\(error.localizedDescription)")
            return false
        }

        var entries = loadIndexLocked()
        entries.removeAll { $0.id == record.id }
        entries.append(DeepTaskIndexEntry(record: record))
        let trimmed = Self.trimmed(entries, limit: Self.maxRecords)
        // 超出上限的旧任务：连记录和报告一起删掉
        let removed = entries.filter { entry in !trimmed.contains(where: { $0.id == entry.id }) }
        writeIndexLocked(trimmed)
        for entry in removed {
            removeFilesLocked(taskID: entry.id)
        }
        return true
    }

    /// 报告 HTML 落盘，返回相对路径；失败返回 nil（界面上如实说「报告没写进本地」）
    @discardableResult
    func writeHTML(_ html: String, taskID: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        do {
            try fileManager.createDirectory(at: tasksDirectoryURL, withIntermediateDirectories: true)
            guard let data = html.data(using: .utf8) else { return nil }
            try data.write(to: htmlURL(taskID: taskID), options: .atomic)
            return Self.relativeHTMLPath(taskID: taskID)
        } catch {
            AppLog.error("深度任务报告写盘失败 \(taskID)：\(error.localizedDescription)")
            return nil
        }
    }

    @discardableResult
    func delete(taskID: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        var entries = loadIndexLocked()
        entries.removeAll { $0.id == taskID }
        writeIndexLocked(entries)
        removeFilesLocked(taskID: taskID)
        return true
    }

    /// 清空全部任务（设置页「清空本地深度任务」用）
    func deleteAll() {
        lock.lock()
        defer { lock.unlock() }
        let entries = loadIndexLocked()
        for entry in entries {
            removeFilesLocked(taskID: entry.id)
        }
        try? fileManager.removeItem(at: indexURL)
    }

    // MARK: - 内部

    private func removeFilesLocked(taskID: String) {
        try? fileManager.removeItem(at: recordURL(taskID: taskID))
        try? fileManager.removeItem(at: htmlURL(taskID: taskID))
    }

    private func writeIndexLocked(_ entries: [DeepTaskIndexEntry]) {
        do {
            try fileManager.createDirectory(at: tasksDirectoryURL, withIntermediateDirectories: true)
            let file = DeepTaskIndexFile(version: 1, entries: entries)
            let data = try encoder.encode(file)
            try data.write(to: indexURL, options: .atomic)
        } catch {
            AppLog.error("深度任务索引保存失败：\(error.localizedDescription)")
        }
    }

    /// 按更新时间从新到旧，最多 `limit` 条
    static func trimmed(_ entries: [DeepTaskIndexEntry], limit: Int = maxRecords) -> [DeepTaskIndexEntry] {
        let sorted = entries.sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.createdAt > rhs.createdAt
        }
        let safeLimit = max(1, limit)
        return sorted.count > safeLimit ? Array(sorted.prefix(safeLimit)) : sorted
    }
}

/// index.json 的包装：带版本号，以后要迁移字段时有地方落。
struct DeepTaskIndexFile: Codable, Hashable {
    var version: Int
    var entries: [DeepTaskIndexEntry]

    init(version: Int = 1, entries: [DeepTaskIndexEntry] = []) {
        self.version = version
        self.entries = entries
    }

    private enum CodingKeys: String, CodingKey {
        case version, entries
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? container.decodeIfPresent(Int.self, forKey: .version)) ?? 1
        entries = (try? container.decodeIfPresent([DeepTaskIndexEntry].self, forKey: .entries)) ?? []
    }
}