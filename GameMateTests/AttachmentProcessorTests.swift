import XCTest
import UniformTypeIdentifiers
@testable import GameMate

/// Batch B：纯本地内容提取、PDF 页码格式与「纯文本模型 / 视觉模型」路由。
final class AttachmentProcessorTests: XCTestCase {

    // MARK: - 文本截断

    func testShortTextIsUntouched() {
        let text = "只有一句话。"
        XCTAssertEqual(AttachmentProcessor.truncated(text, limit: 100), text)
    }

    func testLongTextIsTruncatedWithRealTotal() {
        let text = String(repeating: "字", count: 30)
        let result = AttachmentProcessor.truncated(text, limit: 10)

        XCTAssertTrue(result.hasPrefix(String(repeating: "字", count: 10)))
        XCTAssertTrue(result.contains("原文共 30 字"))
        XCTAssertTrue(result.contains("保留前 10 字"))
    }

    // MARK: - PDF 页码格式

    func testPDFTranscriptUsesPageMarkers() {
        let transcript = AttachmentProcessor.pdfTranscript(pages: ["第一页正文", "第二页正文"])

        XCTAssertTrue(transcript.contains("【第 1 页】\n第一页正文"))
        XCTAssertTrue(transcript.contains("【第 2 页】\n第二页正文"))
    }

    func testPDFTranscriptKeepsEmptyPageMarker() {
        let transcript = AttachmentProcessor.pdfTranscript(pages: ["", "有字"])

        XCTAssertTrue(transcript.contains("【第 1 页】\n（这一页没有可提取的文字）"))
        XCTAssertTrue(transcript.contains("【第 2 页】\n有字"))
    }

    func testEmptyPDFTranscriptIsEmpty() {
        XCTAssertEqual(AttachmentProcessor.pdfTranscript(pages: []), "")
    }

    // MARK: - 模型路由：纯文本模型必须走 OCR

    func testTextOnlyModelsUseLocalOCR() {
        let models: [(AIProvider, String)] = [
            (.deepseek, "deepseek-chat"),
            (.deepseek, "deepseek-reasoner"),
            (.deepseek, "deepseek-flash"),
            (.zhipu, "glm-4-flash"),
            (.zhipu, "glm-4-flash-250414"),
            (.zhipu, "glm-4.5-flash"),
            (.zhipu, "glm-4-air")
        ]

        for (provider, model) in models {
            let config = AIChatConfig(provider: provider, model: model)
            XCTAssertFalse(
                ModelVisionCapability.supportsVision(config: config),
                "\(model) 不该被判成视觉模型"
            )
            XCTAssertEqual(ModelVisionCapability.route(for: config), .localOCR)
        }
    }

    func testVisionModelsUseNativeVision() {
        let models = ["glm-4v", "glm-4v-flash", "gpt-4o", "qwen-vl-max"]
        for model in models {
            let config = AIChatConfig(provider: .zhipu, model: model)
            XCTAssertTrue(
                ModelVisionCapability.supportsVision(config: config),
                "\(model) 应该直接发图片"
            )
            XCTAssertEqual(ModelVisionCapability.route(for: config), .nativeVision)
        }
    }

    /// 纯文本模型即使有图片，也绝不组装 `image_url`
    func testTextModelRequestTextHasNoImageURL() {
        let attachment = ChatAttachment(
            kind: .image,
            fileName: "截图.jpg",
            relativePath: "images/a.jpg",
            extractedCharCount: 12,
            ocrUsed: true,
            summaryLabel: "已提取图中文字 · 12 字"
        )
        let requestText = AttachmentProcessor.requestText(
            typed: "这是什么",
            attachments: [(attachment: attachment, text: "图里的离线文字")]
        )

        XCTAssertTrue(requestText.contains("这是什么"))
        XCTAssertTrue(requestText.contains("图里的离线文字"))
        XCTAssertFalse(requestText.contains("image_url"))
        XCTAssertFalse(requestText.contains("base64"))
    }

    func testVisionContentCarriesImageURL() {
        let content = AttachmentProcessor.visionContent(
            text: "看图",
            imageData: [Data([0xFF, 0xD8, 0xFF])]
        )

        XCTAssertEqual(content.count, 2)
        XCTAssertEqual(content.first?["type"] as? String, "text")
        XCTAssertEqual(content.last?["type"] as? String, "image_url")
        let image = content.last?["image_url"] as? [String: Any]
        XCTAssertTrue((image?["url"] as? String)?.hasPrefix("data:image/jpeg;base64,") == true)
    }

    /// 发送时按路由刷新图片元数据：纯文本模型标 OCR，视觉模型标「已随消息发送」
    func testRefreshedImageAttachmentFollowsRoute() {
        let base = ChatAttachment(
            kind: .image,
            fileName: "a.jpg",
            relativePath: "images/a.jpg",
            summaryLabel: "图片"
        )

        let ocr = AttachmentProcessor.refreshedImageAttachment(
            base,
            extractedText: "识别到的字",
            route: .localOCR
        )
        XCTAssertTrue(ocr.ocrUsed)
        XCTAssertEqual(ocr.extractedCharCount, 5)
        XCTAssertEqual(ocr.summaryLabel, "已提取图中文字 · 5 字")

        let vision = AttachmentProcessor.refreshedImageAttachment(
            base,
            extractedText: "",
            route: .nativeVision
        )
        XCTAssertFalse(vision.ocrUsed)
        XCTAssertEqual(vision.extractedCharCount, 0)
        XCTAssertEqual(vision.summaryLabel, "图片 · 已随消息发送")
    }

    // MARK: - 上下文拼接

    func testRequestTextIncludesAttachmentBlocks() {
        let pdf = ChatAttachment(
            kind: .pdf,
            fileName: "报告.pdf",
            relativePath: "files/report.pdf",
            extractedCharCount: 20,
            pageCount: 2
        )
        let text = AttachmentProcessor.requestText(
            typed: "读一下",
            attachments: [
                (attachment: pdf, text: "【第 1 页】\n正文")
            ]
        )

        XCTAssertTrue(text.contains("读一下"))
        XCTAssertTrue(text.contains("【PDF：报告.pdf】"))
        XCTAssertTrue(text.contains("【第 1 页】\n正文"))
    }

    func testRequestTextWithoutAttachmentIsPlainTyped() {
        XCTAssertEqual(
            AttachmentProcessor.requestText(typed: "  你好  ", attachments: []),
            "你好"
        )
    }

    func testEmptyOCRContextBlockIsHonest() {
        let image = ChatAttachment(
            kind: .image,
            fileName: "风景.jpg",
            relativePath: "images/a.jpg",
            ocrUsed: false
        )
        let block = AttachmentProcessor.contextBlock(for: image, extractedText: "")

        XCTAssertTrue(block.contains("【图片：风景.jpg】"))
        XCTAssertTrue(block.contains("没有可提取的文字"))
    }

    func testDefaultIntentMentionsAttachment() {
        XCTAssertTrue(AttachmentProcessor.defaultIntent(hasImage: true).contains("图"))
        XCTAssertTrue(AttachmentProcessor.defaultIntent(hasImage: false).contains("附件"))
    }

    // MARK: - 文件类型

    func testFileTypeRouting() {
        // 直接用系统 UTType 静态值断言「类型 → 读取方式」的映射，不依赖具体扩展名的注册表
        XCTAssertEqual(AttachmentFileTypes.kind(for: UTType.pdf), .pdf)
        XCTAssertEqual(AttachmentFileTypes.kind(for: UTType.image), .image)
        XCTAssertEqual(AttachmentFileTypes.kind(for: UTType.png), .image)
        XCTAssertEqual(AttachmentFileTypes.kind(for: UTType.plainText), .text)
        XCTAssertEqual(AttachmentFileTypes.kind(for: UTType.text), .text)
        XCTAssertEqual(AttachmentFileTypes.kind(for: UTType(filenameExtension: "md")), .text)
        XCTAssertEqual(AttachmentFileTypes.kind(for: UTType.sourceCode), .text)
        XCTAssertEqual(AttachmentFileTypes.kind(for: UTType.json), .text)
        XCTAssertEqual(AttachmentFileTypes.kind(for: UTType.commaSeparatedText), .text)
        XCTAssertEqual(AttachmentFileTypes.kind(for: nil), .file)

        // 从 URL 推断：常见后缀不依赖系统 UTI 注册表
        XCTAssertEqual(AttachmentFileTypes.kind(for: URL(fileURLWithPath: "/tmp/note.txt")), .text)
        XCTAssertEqual(AttachmentFileTypes.kind(for: URL(fileURLWithPath: "/tmp/note.md")), .text)
        XCTAssertEqual(AttachmentFileTypes.kind(for: URL(fileURLWithPath: "/tmp/main.swift")), .text)
        XCTAssertEqual(AttachmentFileTypes.kind(for: URL(fileURLWithPath: "/tmp/data.csv")), .text)
        XCTAssertEqual(AttachmentFileTypes.kind(for: URL(fileURLWithPath: "/tmp/report.pdf")), .pdf)
        XCTAssertEqual(AttachmentFileTypes.kind(for: URL(fileURLWithPath: "/tmp/photo.png")), .image)
    }

    // MARK: - 文本文件落盘

    func testPrepareTextFileCopiesIntoStore() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ChatAttachmentStore(root: root)
        let source = root.appendingPathComponent("笔记.md")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let body = "# 标题\n正文内容"
        try Data(body.utf8).write(to: source)
        defer { try? FileManager.default.removeItem(at: root) }

        let item = await AttachmentProcessor.prepareFile(at: source, store: store)
        let composed = try XCTUnwrap(item)

        XCTAssertEqual(composed.attachment.kind, .text)
        XCTAssertEqual(composed.attachment.fileName, "笔记.md")
        XCTAssertEqual(composed.extractedText, body)
        XCTAssertEqual(composed.attachment.extractedCharCount, body.count)
        XCTAssertFalse(composed.attachment.relativePath.isEmpty)
        XCTAssertNotNil(store.data(for: composed.attachment.relativePath))
    }

    func testPrepareMissingFileReturnsNil() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ChatAttachmentStore(root: root)
        let missing = root.appendingPathComponent("没有这个.txt")

        let item = await AttachmentProcessor.prepareFile(at: missing, store: store)
        XCTAssertNil(item)
    }
}