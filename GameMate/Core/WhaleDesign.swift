import SwiftUI
import UIKit

extension View {
    /// 内容采用不透明分组卡片，玻璃材质仅用于悬浮控件。
    func whaleCard() -> some View {
        background(Color(uiColor: .secondarySystemGroupedBackground),
                   in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: .black.opacity(0.055), radius: 9, x: 0, y: 4)
    }
}

struct WhaleHeader<Actions: View>: View {
    let title: String
    let subtitle: String?
    let actions: Actions

    init(title: String, subtitle: String? = nil, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.subtitle = subtitle
        self.actions = actions()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            HStack(spacing: 0) { actions }
                .buttonStyle(.plain).font(.system(size: 19, weight: .medium))
                .padding(.horizontal, 4).frame(minHeight: 44)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                .shadow(color: .black.opacity(0.06), radius: 9, y: 3)
        }
        .foregroundStyle(.primary)
    }
}

struct WhaleCover: View {
    let index: Int

    static let scenes: [UIImage] = {
        guard let file = Bundle.main.url(forResource: "WhaleScenes", withExtension: "webp"),
              let image = UIImage(contentsOfFile: file.path)?.cgImage else { return [] }
        let w = CGFloat(image.width / 2), h = CGFloat(image.height / 2)
        return (0..<4).compactMap { index -> UIImage? in
            let x = CGFloat(index % 2) * w, y = CGFloat(index / 2) * h
            let rect = CGRect(x: x + 2, y: y + 2, width: w - 4, height: h - 4)
            guard let tile = image.cropping(to: rect) else { return nil }
            return UIImage(cgImage: tile)
        }
    }()

    var body: some View {
        GeometryReader { geo in
            if Self.scenes.indices.contains(index) {
                Image(uiImage: Self.scenes[index])
                    .resizable().scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
            }
        }
        .accessibilityHidden(true)
    }
}

/// 只有离线原文使用插画。远端照片加载失败时释放空间，避免把其他文章的图留在当前行。
struct ArticlePhoto: View {
    let url: URL?
    let storyID: Int?
    let width: CGFloat?
    let height: CGFloat

    @ViewBuilder var body: some View {
        if let url, url.scheme?.lowercased() == "https", url.host != nil {
            AsyncImage(url: url) { phase in
                if case .success(let image) = phase {
                    GeometryReader { geo in
                        image.resizable().scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height).clipped()
                    }
                    .frame(width: width, height: height)
                } else if case .empty = phase {
                    Color(uiColor: .tertiarySystemFill).frame(width: width, height: height)
                }
            }
            .id(url)
            .accessibilityHidden(true)
        } else if url == nil, let storyID, WhaleCover.scenes.indices.contains(storyID) {
            WhaleCover(index: storyID).frame(width: width, height: height)
        }
    }
}
