import Foundation
import UIKit

/// 附件落盘：会话 JSON 只存元数据，原件 / 缩略图都放在
/// `Application Support/chat_attachments/` 下。
///
/// - `images/<uuid>.jpg`：压缩后的原图（长边 ≤ 1600）
/// - `images/<uuid>-thumb.jpg`：列表预览缩略图（长边 ≤ 320）
/// - `files/<uuid>-<安全文件名>`：文本 / PDF / 其它文件原件
///
/// 目录结构固定、缩略图路径可由原件路径推导，所以 `ChatAttachment` 只需要一个
/// `relativePath` 就能同时找回原名与缩略图。所有路径解析都做目录逃逸校验。
final class ChatAttachmentStore {
    static let shared = ChatAttachmentStore()

    static let directoryName = "chat_attachments"

    let root: URL
    private let imagesDirectory: URL
    private let filesDirectory: URL
    /// 缩略图内存缓存：列表滚动时别反复读盘解码
    private let cache = NSCache<NSString, UIImage>()

    init(root: URL? = nil) {
        let base = root
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.root = base.appendingPathComponent(Self.directoryName, isDirectory: true)
        self.imagesDirectory = self.root.appendingPathComponent("images", isDirectory: true)
        self.filesDirectory = self.root.appendingPathComponent("files", isDirectory: true)
        try? FileManager.default.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: filesDirectory, withIntermediateDirectories: true)
        cache.countLimit = 160
        cache.totalCostLimit = 48 * 1024 * 1024
    }

    // MARK: - 写入

    /// 保存压缩图与缩略图，返回落盘用的相对路径
    @discardableResult
    func saveImage(original: Data, thumbnail: Data?) throws -> String {
        let name = UUID().uuidString
        let relativePath = "images/\(name).jpg"
        try original.write(to: imagesDirectory.appendingPathComponent("\(name).jpg"), options: .atomic)
        if let thumbnail {
            try? thumbnail.write(to: imagesDirectory.appendingPathComponent("\(name)-thumb.jpg"), options: .atomic)
        }
        if let image = UIImage(data: thumbnail ?? original) {
            cache.setObject(image, forKey: relativePath as NSString, cost: Self.cost(of: image))
        }
        return relativePath
    }

    /// 保存原件，文件名保留可读部分（去掉路径分隔符与控制字符）
    func saveFile(data: Data, fileName: String) throws -> String {
        let safeName = Self.sanitizedFileName(fileName)
        let relativePath = "files/\(UUID().uuidString)-\(safeName)"
        let url = root.appendingPathComponent(relativePath)
        try data.write(to: url, options: .atomic)
        return relativePath
    }

    // MARK: - 路径

    /// 相对路径 → 绝对路径；绝对路径 / `../` 逃逸一律返回 nil
    func resolvedURL(for relativePath: String) -> URL? {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("/"), !trimmed.hasPrefix("~") else { return nil }
        let candidate = root.appendingPathComponent(trimmed).standardizedFileURL
        let base = root.standardizedFileURL
        guard candidate.path == base.path || candidate.path.hasPrefix(base.path + "/") else { return nil }
        return candidate
    }

    /// 缩略图路径由原图路径推导：`a.jpg` → `a-thumb.jpg`
    static func thumbnailRelativePath(for relativePath: String) -> String? {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix(".jpg") else { return nil }
        return String(trimmed.dropLast(4)) + "-thumb.jpg"
    }

    func fileExists(relativePath: String) -> Bool {
        guard let url = resolvedURL(for: relativePath) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    func data(for relativePath: String) -> Data? {
        guard let url = resolvedURL(for: relativePath) else { return nil }
        return try? Data(contentsOf: url)
    }

    // MARK: - 读取

    /// 同步取缩略图（带内存缓存）。列表里只用于小尺寸，图本身已经压过。
    func cachedImage(for relativePath: String, thumbnail: Bool = true) -> UIImage? {
        let path = thumbnail ? (Self.thumbnailRelativePath(for: relativePath) ?? relativePath) : relativePath
        if let hit = cache.object(forKey: path as NSString) { return hit }
        guard let url = resolvedURL(for: path), let data = try? Data(contentsOf: url) else {
            if thumbnail, let fallback = self.data(for: relativePath), let image = UIImage(data: fallback) {
                cache.setObject(image, forKey: path as NSString, cost: Self.cost(of: image))
                return image
            }
            return nil
        }
        guard let image = UIImage(data: data) else { return nil }
        cache.setObject(image, forKey: path as NSString, cost: Self.cost(of: image))
        return image
    }

    /// 异步缩略图：读盘 + 降采样都放到后台，`task(id:)` 里调用不卡列表。
    func thumbnailImage(for relativePath: String, maxPixel: Int) async -> UIImage? {
        let thumbPath = Self.thumbnailRelativePath(for: relativePath) ?? relativePath
        if let hit = cache.object(forKey: thumbPath as NSString) { return hit }
        guard let url = resolvedURL(for: thumbPath) ?? resolvedURL(for: relativePath) else { return nil }
        let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return ImageLoading.downsample(data, maxPixel: maxPixel)
        }.value
        if let image {
            cache.setObject(image, forKey: thumbPath as NSString, cost: Self.cost(of: image))
        }
        return image
    }

    /// 全屏预览：读原图（长边已压到 1600，点开够看）
    func fullImage(for relativePath: String) async -> UIImage? {
        guard let url = resolvedURL(for: relativePath) else { return nil }
        return await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return UIImage(data: data)
        }.value
    }

    // MARK: - 清理

    func delete(relativePath: String) {
        guard let url = resolvedURL(for: relativePath) else { return }
        try? FileManager.default.removeItem(at: url)
        if let thumb = Self.thumbnailRelativePath(for: relativePath),
           let thumbURL = resolvedURL(for: thumb) {
            try? FileManager.default.removeItem(at: thumbURL)
        }
        cache.removeObject(forKey: relativePath as NSString)
    }

    /// 只保留仍然被消息引用的文件（备份恢复 / 删除会话后的兜底清理）
    func pruneOrphans(keeping relativePaths: Set<String>) {
        let manager = FileManager.default
        for directory in [imagesDirectory, filesDirectory] {
            guard let names = try? manager.contentsOfDirectory(atPath: directory.path) else { continue }
            for name in names {
                let relative = directory.lastPathComponent + "/" + name
                guard !relativePaths.contains(relative) else { continue }
                // 缩略图跟着原图一起判断
                if relativePaths.contains(where: { Self.thumbnailRelativePath(for: $0) == relative }) { continue }
                try? manager.removeItem(at: directory.appendingPathComponent(name))
            }
        }
    }

    // MARK: - 内部

    /// 文件名只留可读字符：斜杠 / 冒号 / 控制字符全部换成 `-`
    static func sanitizedFileName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet.alphanumerics
            .union(CharacterSet(charactersIn: "._-（）()【】"))
        let cleaned = trimmed.unicodeScalars
            .map { allowed.contains($0) ? String($0) : "-" }
            .joined()
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let result = cleaned.isEmpty ? "attachment" : cleaned
        return result.count > 60 ? String(result.prefix(60)) : result
    }

    private static func cost(of image: UIImage) -> Int {
        Int(image.size.width * image.scale * image.size.height * image.scale * 4)
    }
}