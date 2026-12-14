import Foundation
import UIKit
import Observation

/// 分享扩展的状态机。
///
/// 唯一职责：把「读到的内容」落成一条可被主 App 消费的分享。
/// 优先写 App Group 共享目录 + `gamemate://share?id=<uuid>`；
/// 拿不到共享容器（免费自签 / 无 App Group）时，**绝不失败退出**，
/// 改为把受控长度的短文本 / URL 编进 `gamemate://share?action=…&url=…&text=…`。
@MainActor
@Observable
final class ShareExtensionModel {
    enum Phase: Equatable {
        case reading
        case ready
        case empty
        /// 提交完成，扩展马上要关掉
        case submitted
    }

    private(set) var phase: Phase = .reading
    /// 弹窗上「分享过来的是什么」
    private(set) var headline = ""
    private(set) var detail = ""
    /// 分享内容是不是 GitHub 仓库（决定「深读仓库」是否被强调）
    private(set) var isGitHubRepo = false
    /// 图片分享的预览图（没有图片就是 nil）
    private(set) var previewImage: UIImage?

    /// 内容本体；`action` 在用户点按钮时才写入
    private var draft = SharePayloadReader.Draft()
    private var inbox = ShareInboxStore.appGroup()

    /// 写共享目录失败时给用户的一句实话，不假装成功
    private(set) var fallbackNote: String?

    /// 用户点了某个动作后要打开的链接（扩展据此 `open` 并关闭自己）
    private(set) var pendingLink: URL?

    var actions: [ShareAction] { ShareAction.allCases }

    /// 有没有可索引的文字（决定「存进资料库」这个入口出不出现）。
    /// 纯图片在扩展里拿不到 OCR 结果，收进去也只是一张图，所以不放这个按钮。
    var hasIndexableText: Bool {
        if let text = draft.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        if let url = draft.url, !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return false
    }

    // MARK: - 读取

    func load(providers: [NSItemProvider]) async {
        guard phase == .reading else { return }
        let read = await SharePayloadReader.read(from: providers)
        draft = read

        guard !read.isEmpty else {
            phase = .empty
            headline = "没读到可分享的内容"
            detail = "这个 App 分享出来的东西「鲸」接不住，可以复制链接后回鲸里粘贴。"
            return
        }

        let payload = makePayload(action: .chat)
        headline = payload.headline
        detail = payload.detail
        isGitHubRepo = SharePayloadReader.isGitHubRepo(read.url)
        if let data = read.imageData {
            previewImage = UIImage(data: data)
        }
        phase = .ready
    }

    // MARK: - 提交

    /// 点四个快捷动作之一：写完共享目录（或退回链接）后返回给扩展去 open URL
    @discardableResult
    func submit(_ action: ShareAction) -> URL? {
        guard phase == .ready else { return nil }

        var payload = makePayload(action: action)

        // 图片：先写共享目录，路径回填到载荷里；没有容器就只能丢弃并说明
        let hasImage = draft.imageData != nil
        if hasImage {
            if let data = draft.imageData, let relativePath = inbox.saveImage(data) {
                payload = SharePayload(
                    id: payload.id,
                    kind: .image,
                    url: payload.url,
                    text: payload.text,
                    action: payload.action,
                    imageRelativePath: relativePath,
                    createdAt: payload.createdAt
                )
            } else {
                fallbackNote = "这台设备没有共享目录，图片这次带不进对话。"
            }
        }

        // 优先：写共享目录 + 只带 id 的短链接
        if inbox.save(payload) {
            let link = URL(string: "gamemate://share?id=" + payload.id.uuidString)
                ?? SharePayloadLink.link(for: payload)
            pendingLink = link
            phase = .submitted
            return link
        }

        // 兜底：无 App Group。只带受控长度的短文本 / URL，绝不崩溃、不白屏
        let fallback = SharePayloadLink.link(for: payload)
        if payload.text == nil, payload.url == nil {
            // 纯图片又没有共享目录：至少把用户送进对话页，并留一句实话
            fallbackNote = "图片这次带不进对话，可以在鲸里重新选一张。"
        }
        pendingLink = fallback
        phase = .submitted
        return fallback
    }

    func cancel() {
        pendingLink = nil
    }

    // MARK: - 内部

    private func makePayload(action: ShareAction) -> SharePayload {
        SharePayload(
            kind: draft.kind,
            url: draft.url,
            text: draft.text,
            action: action,
            imageRelativePath: nil,
            createdAt: Date()
        )
    }
}