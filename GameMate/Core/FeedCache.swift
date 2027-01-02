import Foundation

/// 冷启动时的兜底：先把上一次的内容显示出来，再去刷新。
/// 存在 Caches 目录，系统空间紧张时可以被回收，不影响正确性。
enum FeedCache {
    private struct Box<T: Codable>: Codable {
        let savedAt: Date
        let payload: T
    }

    private static var folder: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent("FeedCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static func save<T: Codable>(_ value: T, key: String) {
        let box = Box(savedAt: Date(), payload: value)
        guard let data = try? JSONEncoder().encode(box) else { return }
        try? data.write(to: fileURL(for: key), options: .atomic)
    }

    static func load<T: Codable>(_ type: T.Type, key: String) -> (value: T, savedAt: Date)? {
        guard let data = try? Data(contentsOf: fileURL(for: key)),
              let box = try? JSONDecoder().decode(Box<T>.self, from: data) else {
            return nil
        }
        return (box.payload, box.savedAt)
    }

    static func clear() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// 只删一个 key（单测隔离用，不影响其它缓存）
    static func remove(key: String) {
        try? FileManager.default.removeItem(at: fileURL(for: key))
    }

    private static func fileURL(for key: String) -> URL {
        let safe = key
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: ",", with: "_")
        return folder.appendingPathComponent("\(safe).json")
    }
}