import Foundation
import Observation

@MainActor
@Observable
final class DiaryStore {
    /// App 与通知动作共用同一个实例：从通知里归档/记状态时，
    /// 写入和界面看到的是同一份数据，撤销收据也能直接回滚。
    static let shared = DiaryStore()

    private(set) var entries: [DiaryEntry] = []
    /// 本地文件解析失败时给界面看
    private(set) var loadError: String?

    private let fileURL: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        fileURL = base.appendingPathComponent("diary.json")
        load()
    }

    /// 按时间倒序，最近的日记在最上面
    var sorted: [DiaryEntry] {
        entries.sorted { $0.date > $1.date }
    }

    func add(_ entry: DiaryEntry) {
        var newEntry = entry
        let trimmed = newEntry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        newEntry.text = trimmed
        entries.append(newEntry)
        save()
    }

    func update(_ entry: DiaryEntry) {
        let trimmed = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            remove(id: entry.id)
            return
        }
        var updated = entry
        updated.text = trimmed
        if let index = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[index] = updated
            entries[index].workLink?.batchID = nil
            save()
        }
    }

    func remove(id: UUID) {
        entries.removeAll { $0.id == id }
        save()
    }

    /// 撤销删除：放回原来的位置
    func insert(_ entry: DiaryEntry, at index: Int) {
        let clamped = min(max(index, 0), entries.count)
        entries.insert(entry, at: clamped)
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        do {
            entries = try JSONDecoder().decode([DiaryEntry].self, from: data)
        } catch {
            AppLog.error("日记读取失败：\(error.localizedDescription)")
            loadError = "日记数据读取失败，原文件已另存备份；继续写会写入新文件。"
            preserveCorruptFile()
        }
    }

    private func preserveCorruptFile() {
        let stamp = Int(Date().timeIntervalSince1970)
        let copy = fileURL
            .deletingLastPathComponent()
            .appendingPathComponent("diary.corrupt-\(stamp).json")
        try? FileManager.default.copyItem(at: fileURL, to: copy)
    }

    func dismissLoadError() {
        loadError = nil
    }

    /// 从备份恢复；按 id 去重，返回新增条数
    @discardableResult
    func restore(_ incoming: [DiaryEntry]) -> Int {
        let existing = Set(entries.map(\.id))
        let newEntries = incoming.filter { !existing.contains($0.id) }
        guard !newEntries.isEmpty else { return 0 }
        entries.append(contentsOf: newEntries)
        save()
        return newEntries.count
    }

    func replaceForWork(_ next: [DiaryEntry]) throws {
        try write(next)
        entries = next
    }

    private func write(_ next: [DiaryEntry]) throws {
        try JSONEncoder().encode(next).write(to: fileURL, options: .atomic)
    }

    private func save() {
        do {
            try write(entries)
        } catch {
            AppLog.error("日记保存失败：\(error.localizedDescription)")
        }
    }
}
