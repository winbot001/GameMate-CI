import SwiftUI
import UIKit

// MARK: - 输入框上方的待发送附件预览条

/// 缩略图 / 文件胶囊 + 44pt 删除热区。横向滚动，最多 5 条。
struct AttachmentDraftStrip: View {
    let items: [ComposedAttachment]
    let onRemove: (UUID) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.s) {
                ForEach(items) { item in
                    HStack(spacing: 4) {
                        if item.attachment.kind == .image, let image = item.previewImage {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 36, height: 36)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        } else {
                            Image(systemName: item.attachment.kind.symbol)
                                .font(.gmIcon(15, weight: .medium))
                                .foregroundStyle(Theme.accentText)
                                .frame(width: 36, height: 36)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(Theme.accentSoft)
                                )
                        }

                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.attachment.displayName)
                                .font(.gmCompactControl)
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                                .frame(maxWidth: 118, alignment: .leading)

                            Text(item.pending ? "读取中…" : item.attachment.summaryText)
                                .font(.gmMicroBadge)
                                .foregroundStyle(Theme.tertiaryText)
                                .lineLimit(1)
                        }

                        Button {
                            onRemove(item.id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.gmIcon(9, weight: .bold))
                                .foregroundStyle(Theme.secondaryText)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("移除附件 \(item.attachment.displayName)")
                    }
                    .padding(.leading, 6)
                    .background(Color.clear.glassPill())
                }
            }
            .padding(.horizontal, Space.l)
            .padding(.vertical, 4)
        }
        .frame(height: 56)
        .accessibilityLabel("待发送附件")
    }
}

// MARK: - 消息气泡里的附件

/// 气泡内：图片缩略图（点开全屏）或文件胶囊，下面一行克制小标记。
struct ChatAttachmentBubble: View {
    let attachments: [ChatAttachment]
    let onOpen: (ChatAttachment) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            ForEach(attachments) { attachment in
                VStack(alignment: .leading, spacing: 3) {
                    if attachment.isImage {
                        Button {
                            onOpen(attachment)
                        } label: {
                            ChatAttachmentThumbnail(attachment: attachment)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("查看图片 \(attachment.displayName)")
                    } else {
                        fileCapsule(attachment)
                    }

                    Text(attachment.summaryText)
                        .font(.gmMicroBadge)
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                }
            }
        }
    }

    private func fileCapsule(_ attachment: ChatAttachment) -> some View {
        HStack(spacing: Space.s) {
            Image(systemName: attachment.kind.symbol)
                .font(.gmIcon(14, weight: .medium))
                .foregroundStyle(Theme.accentText)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Theme.accentSoft))

            VStack(alignment: .leading, spacing: 1) {
                Text(attachment.displayName)
                    .font(.gmCompactControl.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)

                if !attachment.byteSizeText.isEmpty {
                    Text(attachment.byteSizeText)
                        .font(.gmMicroBadge)
                        .foregroundStyle(Theme.tertiaryText)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.s)
        .padding(.vertical, 6)
        .frame(maxWidth: 246, alignment: .leading)
        .background {
            Color.clear
                .softControl(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .accessibilityLabel("附件 \(attachment.displayName)")
    }
}

/// 本地图片缩略图：读盘 + 降采样放后台，列表滚动不卡。
struct ChatAttachmentThumbnail: View {
    let attachment: ChatAttachment
    var width: CGFloat = 210
    var height: CGFloat = 148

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
                        .font(.gmIcon(20))
                        .foregroundStyle(Theme.tertiaryText)
                }
            }
        }
        .frame(width: width, height: height)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.stroke, lineWidth: GlassSoft.hairline)
        }
        .task(id: attachment.relativePath) {
            image = await ChatAttachmentStore.shared.thumbnailImage(
                for: attachment.relativePath,
                maxPixel: Int(width * UIScreen.main.scale)
            )
        }
    }
}

// MARK: - 全屏预览

struct AttachmentFullScreenPreview: View {
    let attachment: ChatAttachment

    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var loaded = false
    /// Phase 3：PDF / 文本附件可以一键收进本机资料库
    @State private var savingToLibrary = false
    @State private var libraryNote: String?

    private var isImage: Bool { attachment.kind == .image }
    /// 图片只有走过 OCR 才有文字可索引；PDF / 文本天然有正文
    private var canSaveToLibrary: Bool {
        switch attachment.kind {
        case .pdf, .text: return true
        case .image: return attachment.ocrUsed
        case .file: return attachment.extractedCharCount > 0
        }
    }

    var body: some View {
        ZStack {
            if isImage {
                imageViewer
            } else {
                documentViewer
            }

            VStack {
                HStack {
                    Spacer(minLength: 0)

                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.gmIcon(15, weight: .semibold))
                            .foregroundStyle(isImage ? Color.white : Theme.textPrimary)
                            .frame(width: 44, height: 44)
                            .background(
                                Circle().fill(isImage
                                    ? AnyShapeStyle(Color.black.opacity(0.4))
                                    : AnyShapeStyle(Theme.surface2))
                            )
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭附件预览")
                }
                .padding(.horizontal, Space.l)
                .padding(.top, Space.s)

                Spacer(minLength: 0)
            }
        }
        .task(id: attachment.relativePath) {
            guard isImage else {
                loaded = true
                return
            }
            image = await ChatAttachmentStore.shared.fullImage(for: attachment.relativePath)
            loaded = true
        }
    }

    // MARK: - 图片

    private var imageViewer: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .ignoresSafeArea()
            } else if loaded {
                VStack(spacing: Space.s) {
                    Image(systemName: "photo")
                        .font(.gmIcon(28))
                        .foregroundStyle(.white.opacity(0.7))
                    Text("这张图已经不在本机了")
                        .font(.gmBody)
                        .foregroundStyle(.white.opacity(0.7))
                }
            } else {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
            }
        }
    }

    // MARK: - PDF / 文本

    private var documentViewer: some View {
        ZStack {
            AppBackground().ignoresSafeArea()

            VStack(alignment: .leading, spacing: Space.l) {
                Spacer(minLength: 56)

                VStack(alignment: .leading, spacing: Space.s) {
                    HStack(spacing: Space.s) {
                        Image(systemName: attachment.kind.symbol)
                            .font(.gmIcon(20, weight: .semibold))
                            .foregroundStyle(Theme.accentText)
                        Text(attachment.kind.title)
                            .font(.gmMicroBadge)
                            .foregroundStyle(Theme.tertiaryText)
                    }

                    Text(attachment.displayName)
                        .font(.gmPageTitle)
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(attachment.summaryText)
                        .font(.gmBody)
                        .foregroundStyle(Theme.secondaryText)

                    if !attachment.byteSizeText.isEmpty {
                        Text(attachment.byteSizeText)
                            .font(.gmMeta)
                            .foregroundStyle(Theme.tertiaryText)
                    }
                }

                if canSaveToLibrary {
                    Button {
                        Task { await saveToLibrary() }
                    } label: {
                        Label(
                            savingToLibrary ? "正在收进资料库…" : "收进资料库",
                            systemImage: "books.vertical"
                        )
                        .font(.gmControl)
                        .foregroundStyle(Theme.onAccent)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Theme.accent)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(savingToLibrary)
                    .accessibilityLabel("把《\(attachment.displayName)》收进资料库")

                    Text("正文会切片进本机资料库，之后在对话里能直接检索引用；原件不上传。")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("这份附件里没有可索引的文字，暂时收不进资料库。")
                        .font(.gmMeta)
                        .foregroundStyle(Theme.tertiaryText)
                }

                if let libraryNote {
                    Text(libraryNote)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.l)
            .padding(.bottom, 40)
        }
    }

    private func saveToLibrary() async {
        guard !savingToLibrary else { return }
        savingToLibrary = true
        defer { savingToLibrary = false }

        guard let outcome = await KnowledgeLibrary.shared.importAttachment(attachment) else {
            libraryNote = KnowledgeLibrary.shared.lastError ?? "没能收进资料库，稍后再试"
            return
        }
        if !outcome.isNew {
            ActionReceiptStore.shared.record(
                action: "knowledge.add",
                target: outcome.document.title,
                summary: outcome.receiptSummary,
                undoable: false
            )
        }
        libraryNote = outcome.isNew
            ? "已收进资料库：\(outcome.document.metaLine)"
            : "资料库里已经有《\(outcome.document.title)》了"
        Haptics.success()
    }
}

// MARK: - 断流状态条

/// 气泡底部一行：「连接中断，已保留前半段」+ 苔原绿「继续生成」（≥44pt 热区）。
struct InterruptedStatusBar: View {
    let isBusy: Bool
    let onContinue: () -> Void

    var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "wifi.exclamationmark")
                .font(.gmIcon(11, weight: .semibold))
                .foregroundStyle(Theme.tertiaryText)

            Text("连接中断，已保留前半段")
                .font(.gmMeta)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)

            Spacer(minLength: 0)

            Button(action: onContinue) {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.clockwise")
                        .font(.gmIcon(10, weight: .bold))
                    Text("继续生成")
                        .font(.gmCompactControl.weight(.semibold))
                }
                .foregroundStyle(Theme.accentText)
                .padding(.horizontal, 10)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isBusy)
            .opacity(isBusy ? 0.5 : 1)
            .accessibilityLabel("继续生成被中断的回答")
        }
        .padding(.leading, Space.s + 2)
        .padding(.trailing, 2)
        .background(Color.clear.glassPill())
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}