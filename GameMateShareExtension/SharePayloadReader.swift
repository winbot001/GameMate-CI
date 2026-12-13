import Foundation
import UniformTypeIdentifiers
import UIKit

/// 把系统分享面板递进来的 `NSItemProvider` 读成一份可用的分享内容。
///
/// 这里只负责「读」：真正决定写共享目录还是走链接兜底的逻辑在
/// `SharePayloadWriter` + `ShareExtensionModel` 里。
struct SharePayloadReader {
    struct Draft {
        var kind: ShareKind = .text
        var url: String?
        var text: String?
        var imageData: Data?

        var isEmpty: Bool {
            url == nil && text == nil && imageData == nil
        }
    }

    /// 一次读完整组 item provider：URL / 文本 / 图片各取一份，别重复读
    static func read(from providers: [NSItemProvider]) async -> Draft {
        var draft = Draft()

        for provider in providers {
            if draft.url == nil, provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                if let raw = await load(provider, type: .url), let value = urlValue(from: raw) {
                    draft.url = value.absoluteString
                    draft.kind = .url
                }
            }

            if draft.url == nil, provider.hasItemConformingToTypeIdentifier(UTType.text.identifier) {
                if let raw = await load(provider, type: .text), let value = textValue(from: raw) {
                    // 一段被分享的纯文本里如果整段就是一个链接，按链接处理
                    if draft.url == nil, let only = soleURL(in: value) {
                        draft.url = only.absoluteString
                        draft.kind = .url
                    } else if draft.text == nil {
                        draft.text = value
                        if draft.kind != .url { draft.kind = .text }
                    }
                }
            }

            if draft.imageData == nil, provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                if let data = await loadImageData(provider), !data.isEmpty {
                    draft.imageData = data
                    draft.kind = .image
                }
            }
        }

        return draft
    }

    // MARK: - 读取器

    private static func load(_ provider: NSItemProvider, type: UTType) async -> NSSecureCoding? {
        await withCheckedContinuation { continuation in
            _ = provider.loadItem(forTypeIdentifier: type.identifier, options: nil) { item, _ in
                continuation.resume(returning: item)
            }
        }
    }

    private static func loadImageData(_ provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }

    // MARK: - 类型归一

    /// `loadItem` 可能给 URL / NSURL / NSData 里的字符串，统一成 URL
    static func urlValue(from raw: NSSecureCoding?) -> URL? {
        if let url = raw as? URL { return url }
        if let url = raw as? NSURL { return url as URL }
        if let data = raw as? Data {
            if let url = URL(dataRepresentation: data, relativeTo: nil) { return url }
            if let text = String(data: data, encoding: .utf8),
               let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
               url.scheme != nil {
                return url
            }
        }
        if let text = raw as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let url = URL(string: trimmed), url.scheme != nil { return url }
        }
        return nil
    }

    /// `loadItem` 可能给 NSString / String / Data
    static func textValue(from raw: NSSecureCoding?) -> String? {
        if let text = raw as? String { return normalized(text) }
        if let text = raw as? NSString { return normalized(text as String) }
        if let data = raw as? Data {
            return String(data: data, encoding: .utf8).flatMap(normalized)
        }
        if let url = raw as? URL, url.isFileURL {
            return (try? Data(contentsOf: url)).flatMap { String(data: $0, encoding: .utf8) }.flatMap(normalized)
        }
        return nil
    }

    private static func normalized(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 整段只有一个链接时按链接处理（Safari / 很多 App 分享网页就是这么给的）
    static func soleURL(in text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" "), !trimmed.contains("\n") else { return nil }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else {
            return nil
        }
        return url
    }

    /// 分享进来的链接是不是 GitHub 仓库：决定弹窗上「深读仓库」是否被强调
    static func isGitHubRepo(_ raw: String?) -> Bool {
        guard let raw else { return false }
        return ShareLinkHeuristics.isGitHubRepoLink(raw)
    }
}