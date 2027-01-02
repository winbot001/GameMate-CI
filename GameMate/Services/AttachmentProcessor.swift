import Foundation
import UIKit
import PDFKit
import Vision
import UniformTypeIdentifiers

/// 图片进入模型的两种走法。
enum AttachmentRoute: Equatable {
    /// 当前模型原生支持多模态：图片按 OpenAI 兼容的 `image_url` 组装
    case nativeVision
    /// 纯文本模型：先在本地用 Apple Vision 把图里的字认出来，再当文字发
    case localOCR
}

/// 当前提供商 / 模型到底吃不吃图片。纯函数，零网络，直接单测。
///
/// 这里只认「明确的多模态模型」白名单前缀：未知模型一律按纯文本处理，
/// 宁可多走一次本地 OCR，也绝不向 deepseek-chat / glm-4-flash 这类
/// 纯文本模型发 `image_url` 换来一个 400。
enum ModelVisionCapability {
    /// 已知原生支持图片输入的模型族（全部按包含匹配，大小写不敏感）
    static let visionModelMarkers: [String] = [
        "glm-4v", "glm-4.5v", "glm-4v-plus", "glm-4v-flash",
        "gpt-4o", "gpt-4.1", "gpt-4-turbo", "gpt-5",
        "qwen-vl", "qwen2-vl", "qwen2.5-vl",
        "claude-3", "claude-4", "claude-sonnet", "claude-opus",
        "gemini", "deepseek-vl", "internvl", "minicpm-v", "llava"
    ]

    static func supportsVision(provider: AIProvider, model: String) -> Bool {
        let normalized = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return false }
        return visionModelMarkers.contains { normalized.contains($0) }
    }

    static func supportsVision(config: AIChatConfig) -> Bool {
        supportsVision(provider: config.provider, model: config.model)
    }

    static func route(for config: AIChatConfig) -> AttachmentRoute {
        supportsVision(config: config) ? .nativeVision : .localOCR
    }
}

/// `.fileImporter` 允许选的类型：纯文本、Markdown、代码、JSON、CSV、PDF、图片。
enum AttachmentFileTypes {
    static let allowedContentTypes: [UTType] = {
        var types: [UTType] = [
            .pdf,
            .image,
            .plainText,
            .text,
            .json,
            .commaSeparatedText,
            .sourceCode
        ]
        // `.markdown` 在部分部署目标 / SDK 上不可用，用扩展名解析保持 Markdown 可选。
        if let markdown = UTType(filenameExtension: "md") {
            types.append(markdown)
        }
        return types
    }()

    /// 常见文本 / 代码后缀：即使系统 UTI 表对某些扩展名没登记，也按文本读，
    /// 不会把 Markdown / 源码误判成「读不出正文的文件」。
    static let textExtensions: Set<String> = [
        "txt", "text", "md", "markdown", "json", "csv", "tsv",
        "swift", "m", "mm", "h", "c", "cc", "cpp", "hpp",
        "js", "jsx", "ts", "tsx", "py", "rb", "php", "go", "rs",
        "java", "kt", "kts", "cs", "sh", "bash", "zsh", "fish",
        "html", "htm", "css", "scss", "less", "xml", "yml", "yaml",
        "toml", "ini", "cfg", "conf", "log", "sql", "plist"
    ]

    static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tiff", "tif", "bmp"
    ]

    static func kind(for url: URL) -> ChatAttachmentKind {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" { return .pdf }
        if imageExtensions.contains(ext) { return .image }
        if textExtensions.contains(ext) { return .text }

        // 后缀不常见时再按系统 UTType 兜底
        let contentType = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
            ?? UTType(filenameExtension: ext)
        return kind(for: contentType)
    }

    static func kind(for type: UTType?) -> ChatAttachmentKind {
        guard let type else { return .file }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .text) { return .text }
        return .file
    }
}

/// 纯本地内容提取：文本安全截断、PDF 逐页取字、扫描件降级 Vision OCR、
/// 图片压缩与多模态消息组装。所有会读网络 / 模型的动作都不在这里。
enum AttachmentProcessor {
    /// 单个文件进上下文的硬上限：超了就在末尾写真实总字数
    static let maxTextCharacters = 12_000
    /// 进模型的原图长边上限
    static let maxImageDimension: CGFloat = 1600
    /// 列表缩略图长边
    static let thumbnailDimension: CGFloat = 320
    /// 扫描版 PDF 只为前 3 页做 OCR
    static let scannedPDFPageLimit = 3

    // MARK: - 纯函数

    /// 安全截断：保留前 `limit` 个字符，并在末尾写明真实总字数与保留量。
    static func truncated(_ text: String, limit: Int = maxTextCharacters) -> String {
        let safeLimit = max(1, limit)
        guard text.count > safeLimit else { return text }
        let head = String(text.prefix(safeLimit))
        return head + "\n\n…（已截断：原文共 \(text.count) 字，这里保留前 \(safeLimit) 字）"
    }

    /// PDF 逐页文字 → 带动页码的正文；空页也留页码，方便模型引用。
    static func pdfTranscript(pages: [String]) -> String {
        guard !pages.isEmpty else { return "" }
        return pages.enumerated().map { index, page in
            let body = page.trimmingCharacters(in: .whitespacesAndNewlines)
            return "【第 \(index + 1) 页】\n" + (body.isEmpty ? "（这一页没有可提取的文字）" : page)
        }
        .joined(separator: "\n\n")
    }

    /// 一条附件拼进用户提问的上下文块
    static func contextBlock(for attachment: ChatAttachment, extractedText: String) -> String {
        let header = "【\(attachment.kind.contextLabel)：\(attachment.displayName)】"
        let body = extractedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else {
            switch attachment.kind {
            case .image:
                return header + "\n（这张图里没有可提取的文字。）"
            case .pdf:
                return header + "\n（这份 PDF 里没有可提取的文字。）"
            case .text, .file:
                return header + "\n（文件里没有可提取的文字。）"
            }
        }
        return header + "\n" + body
    }

    /// 用户原话 + 全部附件块；用户只发附件时这里就只剩附件内容
    static func requestText(
        typed: String,
        attachments: [(attachment: ChatAttachment, text: String)]
    ) -> String {
        let base = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !attachments.isEmpty else { return base }
        let blocks = attachments.map { contextBlock(for: $0.attachment, extractedText: $0.text) }
        let joined = blocks.joined(separator: "\n\n")
        return base.isEmpty ? joined : base + "\n\n" + joined
    }

    /// 只发附件、没打字时的简明意图
    static func defaultIntent(hasImage: Bool) -> String {
        hasImage
            ? "请看看这张图，结合附件里的内容帮我分析。"
            : "请结合附件内容帮我分析。"
    }

    /// 视觉模型直发：OpenAI 兼容的 `content` 数组
    static func visionContent(text: String, imageData: [Data]) -> [[String: Any]] {
        var parts: [[String: Any]] = [["type": "text", "text": text]]
        for data in imageData {
            parts.append([
                "type": "image_url",
                "image_url": ["url": "data:image/jpeg;base64,\(data.base64EncodedString())"]
            ])
        }
        return parts
    }

    static func route(for config: AIChatConfig) -> AttachmentRoute {
        ModelVisionCapability.route(for: config)
    }

    // MARK: - 读取

    /// UTF-8 优先；带 BOM 的 UTF-16 也认，最后回退 Latin-1，读坏就当空串。
    static func plainText(from data: Data) -> String? {
        if let text = String(data: data, encoding: .utf8) { return text }
        if let text = String(data: data, encoding: .utf16) { return text }
        if let text = String(data: data, encoding: .isoLatin1) { return text }
        return nil
    }

    /// PDFKit 逐页取字。全部页面都没文字时视为扫描件，交给上层降级 OCR。
    static func extractPDF(data: Data) -> (pages: [String], pageCount: Int, needsOCR: Bool) {
        guard let document = PDFDocument(data: data) else { return ([], 0, false) }
        let pageCount = document.pageCount
        var pages: [String] = []
        var hasText = false
        for index in 0..<pageCount {
            let raw = document.page(at: index)?.string ?? ""
            if !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                hasText = true
            }
            pages.append(raw)
        }
        return (pages, pageCount, pageCount > 0 && !hasText)
    }

    /// 把 PDF 前几页光栅化成 JPEG，给 Vision OCR 用
    static func rasterizePages(from data: Data, limit: Int = scannedPDFPageLimit) -> [Data] {
        guard let document = PDFDocument(data: data), document.pageCount > 0 else { return [] }
        let count = min(max(0, limit), document.pageCount)
        var images: [Data] = []
        for index in 0..<count {
            guard let page = document.page(at: index) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            let longest = max(max(bounds.width, bounds.height), 1)
            let scale = min(2.0, max(1.0, 1600 / longest))
            let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
            let image = page.thumbnail(of: size, for: .mediaBox)
            if let jpeg = image.jpegData(compressionQuality: 0.8) {
                images.append(jpeg)
            }
        }
        return images
    }

    /// Apple Vision 离线 OCR：中文简繁 + 英文，`.accurate` + 语言校正。
    /// 识别不到（纯风景图 / 全模糊）时返回空串，调用方给一句人话即可，绝不卡死。
    static func ocrText(
        fromImageData data: Data,
        languages: [String] = ["zh-Hans", "zh-Hant", "en-US"]
    ) async -> String {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.recognitionLanguages = languages

                let handler = VNImageRequestHandler(data: data, options: [:])
                do {
                    try handler.perform([request])
                } catch {
                    continuation.resume(returning: "")
                    return
                }

                // 有的 SDK 把 results 暴露成 [VNObservation]；这里统一窄化成文字观测
                let observations = (request.results ?? []).compactMap { observation in
                    observation as? VNRecognizedTextObservation
                }
                let lines: [String] = observations.compactMap { observation in
                    observation.topCandidates(1).first?.string
                }
                continuation.resume(returning: lines.joined(separator: "\n"))
            }
        }
    }

    // MARK: - 落盘 + 组装

    /// 图片：压缩原图 + 缩略图落盘，返回待发送附件（OCR 在发送时按模型能力决定）
    static func prepareImage(
        data: Data,
        fileName: String,
        store: ChatAttachmentStore = .shared
    ) async -> ComposedAttachment? {
        let maxDimension = maxImageDimension
        let thumbDimension = thumbnailDimension
        let prepared = await Task.detached(priority: .userInitiated) { () -> (original: Data, thumbnail: Data)? in
            guard let image = UIImage(data: data) else { return nil }
            guard let original = AttachmentProcessor.compressedJPEG(
                from: image,
                maxDimension: maxDimension,
                quality: 0.72
            ) else {
                return nil
            }
            let thumbnail = AttachmentProcessor.compressedJPEG(
                from: image,
                maxDimension: thumbDimension,
                quality: 0.6
            ) ?? original
            return (original, thumbnail)
        }.value

        guard let prepared else { return nil }
        guard let relativePath = try? store.saveImage(original: prepared.original, thumbnail: prepared.thumbnail) else {
            return nil
        }
        let preview = UIImage(data: prepared.thumbnail) ?? UIImage(data: prepared.original)
        let attachment = ChatAttachment(
            kind: .image,
            fileName: fileName,
            byteSize: prepared.original.count,
            relativePath: relativePath,
            extractedCharCount: 0,
            pageCount: nil,
            ocrUsed: false,
            summaryLabel: "图片"
        )
        return ComposedAttachment(
            attachment: attachment,
            extractedText: "",
            previewImage: preview,
            visionImageJPEG: prepared.original,
            pending: false,
            failureNote: nil
        )
    }

    /// 文件：安全作用域读取 → 按类型提取 → 原件拷进沙盒
    static func prepareFile(
        at url: URL,
        store: ChatAttachmentStore = .shared
    ) async -> ComposedAttachment? {
        let didStart = url.startAccessingSecurityScopedResource()
        defer {
            if didStart { url.stopAccessingSecurityScopedResource() }
        }

        // 安全作用域只保到读完为止；大文件读盘放到后台，别卡住聊天页
        let loaded = await Task.detached(priority: .userInitiated) { () -> Data? in
            try? Data(contentsOf: url)
        }.value
        guard let data = loaded else { return nil }
        let fileName = url.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = fileName.isEmpty ? "附件" : fileName
        let kind = AttachmentFileTypes.kind(for: url)

        switch kind {
        case .image:
            return await prepareImage(data: data, fileName: displayName, store: store)
        case .pdf:
            return await preparePDF(data: data, fileName: displayName, store: store)
        case .text:
            let raw = plainText(from: data) ?? ""
            let text = truncated(raw)
            guard let relativePath = try? store.saveFile(data: data, fileName: displayName) else { return nil }
            let attachment = ChatAttachment(
                kind: .text,
                fileName: displayName,
                byteSize: data.count,
                relativePath: relativePath,
                extractedCharCount: text.count,
                pageCount: nil,
                ocrUsed: false,
                summaryLabel: ChatAttachment.makeSummaryLabel(
                    kind: .text,
                    extractedCharCount: text.count
                )
            )
            return ComposedAttachment(
                attachment: attachment,
                extractedText: text,
                previewImage: nil,
                visionImageJPEG: nil,
                pending: false,
                failureNote: nil
            )
        case .file:
            guard let relativePath = try? store.saveFile(data: data, fileName: displayName) else { return nil }
            let attachment = ChatAttachment(
                kind: .file,
                fileName: displayName,
                byteSize: data.count,
                relativePath: relativePath,
                extractedCharCount: 0,
                pageCount: nil,
                ocrUsed: false,
                summaryLabel: ChatAttachment.makeSummaryLabel(kind: .file, extractedCharCount: 0)
            )
            return ComposedAttachment(
                attachment: attachment,
                extractedText: "",
                previewImage: nil,
                visionImageJPEG: nil,
                pending: false,
                failureNote: nil
            )
        }
    }

    /// PDF：逐页取字；扫描件对前 3 页光栅化后走 Vision OCR
    static func preparePDF(
        data: Data,
        fileName: String,
        store: ChatAttachmentStore = .shared
    ) async -> ComposedAttachment? {
        let extracted = await Task.detached(priority: .userInitiated) { () -> (pages: [String], pageCount: Int, needsOCR: Bool) in
            AttachmentProcessor.extractPDF(data: data)
        }.value
        guard extracted.pageCount > 0 else { return nil }

        var pages = extracted.pages
        var ocrUsed = false
        if extracted.needsOCR {
            let limit = scannedPDFPageLimit
            let images = await Task.detached(priority: .userInitiated) { () -> [Data] in
                AttachmentProcessor.rasterizePages(from: data, limit: limit)
            }.value
            var recognized: [String] = []
            for jpeg in images {
                let text = await ocrText(fromImageData: jpeg)
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { ocrUsed = true }
                recognized.append(text)
            }
            pages = recognized
        }

        var transcript = pdfTranscript(pages: pages)
        if extracted.needsOCR, extracted.pageCount > pages.count {
            transcript += "\n\n（这是一份扫描件，只识别了前 \(pages.count) 页。）"
        }
        let finalText = truncated(transcript)
        guard let relativePath = try? store.saveFile(data: data, fileName: fileName) else { return nil }
        let attachment = ChatAttachment(
            kind: .pdf,
            fileName: fileName,
            byteSize: data.count,
            relativePath: relativePath,
            extractedCharCount: finalText.count,
            pageCount: extracted.pageCount,
            ocrUsed: ocrUsed,
            summaryLabel: ChatAttachment.makeSummaryLabel(
                kind: .pdf,
                extractedCharCount: finalText.count,
                pageCount: extracted.needsOCR ? pages.count : extracted.pageCount,
                ocrUsed: ocrUsed
            )
        )
        return ComposedAttachment(
            attachment: attachment,
            extractedText: finalText,
            previewImage: nil,
            visionImageJPEG: nil,
            pending: false,
            failureNote: nil
        )
    }

    /// 发送时按当前模型能力刷新图片附件的摘要（OCR 结果 / 直发标记）
    static func refreshedImageAttachment(
        _ attachment: ChatAttachment,
        extractedText: String,
        route: AttachmentRoute
    ) -> ChatAttachment {
        var next = attachment
        let trimmed = extractedText.trimmingCharacters(in: .whitespacesAndNewlines)
        switch route {
        case .localOCR:
            next.ocrUsed = !trimmed.isEmpty
            next.extractedCharCount = trimmed.isEmpty ? 0 : extractedText.count
            next.summaryLabel = ChatAttachment.makeSummaryLabel(
                kind: .image,
                extractedCharCount: next.extractedCharCount,
                ocrUsed: next.ocrUsed
            )
        case .nativeVision:
            next.ocrUsed = false
            next.extractedCharCount = 0
            next.summaryLabel = ChatAttachment.makeSummaryLabel(
                kind: .image,
                extractedCharCount: 0,
                visionSent: true
            )
        }
        return next
    }

    // MARK: - 图片压缩

    static func compressedJPEG(from image: UIImage, maxDimension: CGFloat, quality: CGFloat) -> Data? {
        let resized = resizedImage(image, maxDimension: maxDimension)
        return resized.jpegData(compressionQuality: quality)
    }

    static func resizedImage(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard maxDimension > 0, longest > maxDimension else { return image }

        let scale = maxDimension / longest
        let target = CGSize(
            width: max(1, (size.width * scale).rounded()),
            height: max(1, (size.height * scale).rounded())
        )
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}