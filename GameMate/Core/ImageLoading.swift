import SwiftUI
import UIKit
import ImageIO

/// 远程图片的缩略图加载：先查内存缓存，再下载并按目标像素降采样，
/// 避免列表里用 AsyncImage 把原图整张解码进内存。
@MainActor
final class RemoteImageCache {
    static let shared = RemoteImageCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 200
        cache.totalCostLimit = 80 * 1024 * 1024
    }

    func image(for url: URL, maxPixel: Int) -> UIImage? {
        cache.object(forKey: key(url.absoluteString, maxPixel))
    }

    func insert(_ image: UIImage, for url: URL, maxPixel: Int) {
        cache.setObject(image, forKey: key(url.absoluteString, maxPixel), cost: cost(of: image))
    }

    private func key(_ value: String, _ maxPixel: Int) -> NSString {
        "\(value)#\(maxPixel)" as NSString
    }
}

/// 日记本地图片的缩略图缓存，按「路径 + 目标像素」分键
@MainActor
final class LocalImageCache {
    static let shared = LocalImageCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 200
        cache.totalCostLimit = 80 * 1024 * 1024
    }

    func image(for path: String, maxPixel: Int) -> UIImage? {
        cache.object(forKey: "\(path)#\(maxPixel)" as NSString)
    }

    func insert(_ image: UIImage, for path: String, maxPixel: Int) {
        cache.setObject(image, forKey: "\(path)#\(maxPixel)" as NSString, cost: cost(of: image))
    }
}

private func cost(of image: UIImage) -> Int {
    Int(image.size.width * image.scale * image.size.height * image.scale * 4)
}

enum ImageLoading {
    @MainActor
    static func thumbnail(url: URL, maxPixel: Int) async -> UIImage? {
        if let hit = RemoteImageCache.shared.image(for: url, maxPixel: maxPixel) {
            return hit
        }

        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 200
            guard status < 400 else { return nil }
            guard !Task.isCancelled else { return nil }

            let image = await Task.detached(priority: .userInitiated) {
                downsample(data, maxPixel: maxPixel)
            }.value

            guard let image, !Task.isCancelled else { return nil }
            RemoteImageCache.shared.insert(image, for: url, maxPixel: maxPixel)
            return image
        } catch {
            return nil
        }
    }

    nonisolated static func downsample(_ data: Data, maxPixel: Int) -> UIImage? {
        guard maxPixel > 0,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}

enum LocalImageLoading {
    @MainActor
    static func thumbnail(path: String, maxPixel: Int) async -> UIImage? {
        if let hit = LocalImageCache.shared.image(for: path, maxPixel: maxPixel) {
            return hit
        }

        let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
                return nil
            }
            return ImageLoading.downsample(data, maxPixel: maxPixel)
        }.value

        guard let image, !Task.isCancelled else { return nil }
        LocalImageCache.shared.insert(image, for: path, maxPixel: maxPixel)
        return image
    }
}

/// 本地图片（日记照片）的异步缩略图。宽高都按点给，内部按屏幕倍率降采样。
struct LocalThumbnailImage: View {
    let path: String
    var width: CGFloat? = nil
    var height: CGFloat
    var corner: CGFloat = 12

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    Theme.cardHigh
                    Image(systemName: "photo")
                        .font(.gmIcon(min(height, 104) * 0.24))
                        .foregroundStyle(Theme.tertiaryText)
                }
            }
        }
        .frame(maxWidth: width ?? .infinity)
        .frame(height: height)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .task(id: path) {
            let points = width ?? max(UIScreen.main.bounds.width * 0.5, height)
            image = await LocalImageLoading.thumbnail(
                path: path,
                maxPixel: Int(points * UIScreen.main.scale)
            )
        }
    }
}