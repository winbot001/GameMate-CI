import Foundation
import Observation
import SwiftUI
import UIKit
import PhotosUI

/// 输入框上方「待发送附件」：元数据 + 本地提取正文 + 预览图。
/// 只在内存里活一轮；真正落盘的只有 `ChatAttachment` 元数据与沙盒里的原件。
struct ComposedAttachment: Identifiable {
    var attachment: ChatAttachment
    var extractedText: String
    var previewImage: UIImage?
    /// 视觉模型直发用的压缩 JPEG（纯文本模型不会用到）
    var visionImageJPEG: Data?
    var pending: Bool
    var failureNote: String?

    var id: UUID { attachment.id }
}

/// 附件选择 / 处理队列：相册、拍照、文件三个入口最终都汇到这里。
/// 读盘 / 压缩走 `AttachmentProcessor`，界面只观察 `items` 与 `lastError`。
@MainActor
@Observable
final class AttachmentComposer {
    /// 一次最多带几条，避免一口气把 20 张图全塞进上下文
    static let maxCount = 5

    var items: [ComposedAttachment] = []
    private var pendingImports = 0
    var isProcessing: Bool { pendingImports > 0 }
    var lastError: String?

    /// 可以随消息一起发的（读完、没坏）
    var readyItems: [ComposedAttachment] {
        items.filter { !$0.pending && $0.failureNote == nil }
    }

    var isEmpty: Bool { items.isEmpty }

    var canAddMore: Bool { items.count + pendingImports < Self.maxCount }

    func addPhotos(_ photos: [PhotosPickerItem]) async {
        for photo in photos {
            guard canAddMore else {
                lastError = "一次最多带 \(Self.maxCount) 个附件。"
                return
            }
            pendingImports += 1
            let data = try? await photo.loadTransferable(type: Data.self)
            pendingImports -= 1
            guard let data else {
                lastError = "照片加载失败，请检查网络后重试。"
                continue
            }
            await addPhotoData(data)
        }
    }

    /// 相册 / 拍照拿到的图片数据
    func addPhotoData(_ data: Data, fileName: String = "照片.jpg") async {
        guard canAddMore else {
            lastError = "一次最多带 \(Self.maxCount) 个附件。"
            return
        }
        pendingImports += 1
        defer { pendingImports -= 1 }

        guard let item = await AttachmentProcessor.prepareImage(data: data, fileName: fileName) else {
            lastError = "这张图读不出来，换一张试试。"
            return
        }
        items.append(item)
    }

    /// 文件选择器返回的 URL（已在内部处理安全作用域）
    func addFile(at url: URL) async {
        guard canAddMore else {
            lastError = "一次最多带 \(Self.maxCount) 个附件。"
            return
        }
        pendingImports += 1
        defer { pendingImports -= 1 }

        guard let item = await AttachmentProcessor.prepareFile(at: url) else {
            lastError = "这个文件读不出来，换一个试试。"
            return
        }
        items.append(item)
    }

    func remove(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let removed = items.remove(at: index)
        // 还没发出去的附件连原件一起删，别在沙盒里留垃圾
        if !removed.attachment.relativePath.isEmpty {
            ChatAttachmentStore.shared.delete(relativePath: removed.attachment.relativePath)
        }
    }

    func markSent(_ sent: [ComposedAttachment]) {
        let sentIDs = Set(sent.map(\.id))
        items.removeAll { sentIDs.contains($0.id) }
    }
}
