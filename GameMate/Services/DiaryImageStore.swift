import Foundation
import UIKit

/// 日记里的图片存在 Application Support/DiaryImages 下，条目里只存文件名
enum DiaryImageStore {
    private static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let folder = base.appendingPathComponent("DiaryImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func url(for name: String) -> URL {
        directory.appendingPathComponent(name)
    }

    static func save(_ image: UIImage) -> String? {
        // 日记用，压到长边 1600 就够，别把空间吃光
        let scaled = downscale(image, maxSide: 1600)
        guard let data = scaled.jpegData(compressionQuality: 0.82) else { return nil }
        let name = UUID().uuidString + ".jpg"
        do {
            try data.write(to: url(for: name), options: .atomic)
            return name
        } catch {
            return nil
        }
    }

    /// 从备份恢复；只接受纯文件名，挡住路径穿越
    static func restore(_ data: Data, name: String) -> Bool {
        let safe = (name as NSString).lastPathComponent
        guard !safe.isEmpty, safe == name, !safe.hasPrefix(".") else { return false }
        do {
            try data.write(to: url(for: safe), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    static func delete(_ name: String) {
        try? FileManager.default.removeItem(at: url(for: name))
    }

    static func delete(names: [String]) {
        names.forEach(delete)
    }

    private static func downscale(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        guard longest > maxSide, longest > 0 else { return image }

        let ratio = maxSide / longest
        let target = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        let renderer = UIGraphicsImageRenderer(size: target)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}