import XCTest
@testable import GameMate

/// Batch B：附件元数据与断流标记的落盘兼容性。
final class ChatAttachmentModelsTests: XCTestCase {
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private func makeAttachment() -> ChatAttachment {
        ChatAttachment(
            kind: .pdf,
            fileName: "方案.pdf",
            byteSize: 4096,
            relativePath: "files/abc-方案.pdf",
            extractedCharCount: 328,
            pageCount: 4,
            ocrUsed: true,
            summaryLabel: "已识别扫描件 · 4 页"
        )
    }

    // MARK: - 附件编解码

    func testAttachmentRoundTrip() throws {
        let attachment = makeAttachment()
        let data = try encoder.encode(attachment)
        let restored = try decoder.decode(ChatAttachment.self, from: data)

        XCTAssertEqual(restored.id, attachment.id)
        XCTAssertEqual(restored.kind, .pdf)
        XCTAssertEqual(restored.fileName, "方案.pdf")
        XCTAssertEqual(restored.byteSize, 4096)
        XCTAssertEqual(restored.relativePath, "files/abc-方案.pdf")
        XCTAssertEqual(restored.extractedCharCount, 328)
        XCTAssertEqual(restored.pageCount, 4)
        XCTAssertTrue(restored.ocrUsed)
        XCTAssertEqual(restored.summaryLabel, "已识别扫描件 · 4 页")
    }

    /// 字段缺失 / 类型不对时退到安全默认值，不抛错
    func testAttachmentDecodesMissingFieldsWithDefaults() throws {
        let json = """
        {"kind":"image","fileName":"a.jpg"}
        """
        let attachment = try decoder.decode(ChatAttachment.self, from: Data(json.utf8))

        XCTAssertEqual(attachment.kind, .image)
        XCTAssertEqual(attachment.fileName, "a.jpg")
        XCTAssertTrue(attachment.relativePath.isEmpty)
        XCTAssertEqual(attachment.byteSize, 0)
        XCTAssertEqual(attachment.extractedCharCount, 0)
        XCTAssertNil(attachment.pageCount)
        XCTAssertFalse(attachment.ocrUsed)
        XCTAssertFalse(attachment.id.uuidString.isEmpty)
    }

    func testUnknownKindFallsBackToFile() throws {
        let json = """
        {"kind":"hologram","fileName":"x.bin","relativePath":"files/x.bin"}
        """
        let attachment = try decoder.decode(ChatAttachment.self, from: Data(json.utf8))

        XCTAssertEqual(attachment.kind, .file)
        XCTAssertEqual(attachment.displayName, "x.bin")
    }

    // MARK: - ChatMessage 新字段

    func testMessageWithAttachmentsAndInterruptionRoundTrip() throws {
        let attachment = makeAttachment()
        let message = ChatMessage(
            role: .user,
            parts: [.text("帮我看看这页")],
            attachments: [attachment],
            isInterrupted: true
        )

        let data = try encoder.encode([message])
        let restored = try decoder.decode([ChatMessage].self, from: data)

        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(restored[0].id, message.id)
        XCTAssertEqual(restored[0].attachmentList.count, 1)
        XCTAssertEqual(restored[0].attachmentList.first?.fileName, "方案.pdf")
        XCTAssertEqual(restored[0].isInterrupted, true)
    }

    /// 便捷初始化也要能带附件（只发附件时正文是兜底意图）
    func testTextConvenienceInitCarriesAttachments() {
        let attachment = makeAttachment()
        let message = ChatMessage(role: .user, text: "请结合附件内容帮我分析。", attachments: [attachment])

        XCTAssertEqual(message.parts.count, 1)
        XCTAssertEqual(message.attachmentList.count, 1)
        XCTAssertNil(message.isInterrupted)
    }

    /// 旧会话只有 id / role / date / text：两个新字段都必须读成 nil
    func testLegacyMessageWithoutNewFieldsDecodesToNil() throws {
        let json = """
        [{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","role":"user","text":"你好","date":760000000}]
        """
        let messages = try decoder.decode([ChatMessage].self, from: Data(json.utf8))

        XCTAssertEqual(messages.count, 1)
        XCTAssertNil(messages[0].attachments)
        XCTAssertTrue(messages[0].attachmentList.isEmpty)
        XCTAssertNil(messages[0].isInterrupted)
        XCTAssertEqual(messages[0].text, "你好")
    }

    /// 旧会话（parts 版）里也没有这两个键，同样不能读崩
    func testLegacyPartsMessageWithoutNewFieldsDecodesToNil() throws {
        let json = """
        [{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","role":"assistant","date":760000000,
          "parts":[{"type":"text","text":"在的"}]}]
        """
        let messages = try decoder.decode([ChatMessage].self, from: Data(json.utf8))

        XCTAssertEqual(messages.first?.text, "在的")
        XCTAssertNil(messages.first?.attachments)
        XCTAssertNil(messages.first?.isInterrupted)
    }

    /// 一条坏附件只丢它自己，不拖垮整段对话
    func testBrokenAttachmentIsSkipped() throws {
        let json = """
        [{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","role":"user","date":760000000,
          "parts":[{"type":"text","text":"看图"}],
          "attachments":[
            {"kind":"image","fileName":"a.jpg","relativePath":"images/a.jpg","summaryLabel":"图片"},
            "坏数据"
          ]}]
        """
        let messages = try decoder.decode([ChatMessage].self, from: Data(json.utf8))

        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0].attachmentList.count, 1)
        XCTAssertEqual(messages[0].attachmentList.first?.fileName, "a.jpg")
    }

    /// 只有 true 才落盘；false / nil 一律存 nil，不制造「假中断」
    func testInterruptedFlagNormalizesToNil() throws {
        let normal = ChatMessage(role: .assistant, parts: [.text("完整回答")], isInterrupted: false)
        XCTAssertNil(normal.isInterrupted)

        let data = try encoder.encode(normal)
        let object = try XCTUnwrap(
            (try JSONSerialization.jsonObject(with: data)) as? [String: Any]
        )
        XCTAssertNil(object["isInterrupted"])
    }

    /// 续写改写正文时保留 id / 时间 / 附件，只换文字与中断标记
    func testReplacingTextKeepsIdentity() {
        let attachment = makeAttachment()
        let original = ChatMessage(
            role: .user,
            parts: [.text("半截")],
            attachments: [attachment],
            isInterrupted: true
        )
        let updated = original.replacingText("半截 + 后半段", isInterrupted: false)

        XCTAssertEqual(updated.id, original.id)
        XCTAssertEqual(updated.date, original.date)
        XCTAssertEqual(updated.text, "半截 + 后半段")
        XCTAssertEqual(updated.attachmentList.count, 1)
        XCTAssertNil(updated.isInterrupted)
    }

    // MARK: - 摘要文案

    func testSummaryLabels() {
        XCTAssertEqual(
            ChatAttachment.makeSummaryLabel(kind: .image, extractedCharCount: 328, ocrUsed: true),
            "已提取图中文字 · 328 字"
        )
        XCTAssertEqual(
            ChatAttachment.makeSummaryLabel(kind: .image, extractedCharCount: 0, ocrUsed: false, visionSent: true),
            "图片 · 已随消息发送"
        )
        XCTAssertEqual(
            ChatAttachment.makeSummaryLabel(kind: .image, extractedCharCount: 0, ocrUsed: false),
            "图片里没识别到文字"
        )
        XCTAssertEqual(
            ChatAttachment.makeSummaryLabel(kind: .pdf, extractedCharCount: 900, pageCount: 4),
            "已读取 PDF · 4 页"
        )
        XCTAssertEqual(
            ChatAttachment.makeSummaryLabel(kind: .pdf, extractedCharCount: 300, pageCount: 3, ocrUsed: true),
            "已识别扫描件 · 3 页"
        )
        XCTAssertEqual(
            ChatAttachment.makeSummaryLabel(kind: .text, extractedCharCount: 120),
            "已读取文本 · 120 字"
        )
        XCTAssertEqual(
            ChatAttachment.makeSummaryLabel(kind: .file, extractedCharCount: 0),
            "文件 · 已保存到本地"
        )
    }

    func testDisplayNameFallsBackToKind() {
        let empty = ChatAttachment(kind: .image, fileName: "   ", relativePath: "images/a.jpg")
        XCTAssertEqual(empty.displayName, "图片")
        XCTAssertEqual(empty.summaryText, "图片")
        XCTAssertEqual(empty.byteSizeText, "")
    }

    // MARK: - 附件存储路径

    func testThumbnailPathDerivation() {
        XCTAssertEqual(
            ChatAttachmentStore.thumbnailRelativePath(for: "images/a.jpg"),
            "images/a-thumb.jpg"
        )
        XCTAssertNil(ChatAttachmentStore.thumbnailRelativePath(for: "files/a.txt"))
        XCTAssertNil(ChatAttachmentStore.thumbnailRelativePath(for: ""))
    }

    func testResolvedURLRejectsEscape() {
        let store = ChatAttachmentStore(
            root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        )
        XCTAssertNotNil(store.resolvedURL(for: "images/a.jpg"))
        XCTAssertNil(store.resolvedURL(for: "../outside.jpg"))
        XCTAssertNil(store.resolvedURL(for: "/etc/passwd"))
        XCTAssertNil(store.resolvedURL(for: ""))
    }

    func testSanitizedFileNameStripsPathSeparators() {
        XCTAssertEqual(ChatAttachmentStore.sanitizedFileName("a/b\\c:d.txt"), "a-b-c-d.txt")
        XCTAssertFalse(ChatAttachmentStore.sanitizedFileName("///").contains("/"))
        XCTAssertFalse(ChatAttachmentStore.sanitizedFileName("").isEmpty)
    }
}