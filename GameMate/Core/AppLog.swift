import Foundation

/// 极简本地日志：排障时至少能拿到「什么时候、哪个地址、什么错」。
/// 写在自己的 Library/Logs 下，超过 200KB 自动清空，不会无限增长。
enum AppLog {
    private static let maxBytes = 200_000
    private static let queue = DispatchQueue(label: "com.gamemate.log")

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM-dd HH:mm:ss"
        return formatter
    }()

    static var fileURL: URL {
        let base = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let folder = base.appendingPathComponent("Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("gamemate.log")
    }

    static func error(_ message: String) {
        append("E", message)
    }

    static func info(_ message: String) {
        append("I", message)
    }

    static func clear() {
        queue.async {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    private static func append(_ level: String, _ message: String) {
        queue.async {
            let line = "\(formatter.string(from: Date())) [\(level)] \(message)\n"
            let url = fileURL

            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            if let size = (attributes?[.size] as? NSNumber)?.intValue, size > maxBytes {
                try? FileManager.default.removeItem(at: url)
            }

            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(Data(line.utf8))
                try? handle.close()
            } else {
                try? Data(line.utf8).write(to: url, options: .atomic)
            }
        }
    }
}