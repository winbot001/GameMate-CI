import XCTest
import Foundation
@testable import GameMate

/// 换模型重答：附件上下文、目标模型能力门槛、旧回答痕迹清理。
final class RegeneratePayloadTests: XCTestCase {

    private func imageAttachment(name: String = "shot.jpg") -> ChatAttachment {
        ChatAttachment(
            kind: .image,
            fileName: name,
            byteSize: 4,
            relativePath: "images/\(name)",
            summaryLabel: "图片"
        )
    }

    private func input(
        _ attachment: ChatAttachment,
        text: String = "",
        imageData: Data? = nil
    ) -> RegeneratePayload.AttachmentInput {
        RegeneratePayload.AttachmentInput(
            attachment: attachment,
            extractedText: text,
            imageData: imageData
        )
    }

    // MARK: - payload 带附件

    func testImageMessagePayloadCarriesImageAndQuestion() throws {
        let data = Data("jpeg-bytes".utf8)
        let prepared = try XCTUnwrap(RegeneratePayload.userContent(
            typed: "这张图里是什么？",
            attachments: [input(imageAttachment(), imageData: data)],
            supportsVision: true
        ))

        XCTAssertTrue(prepared.includesImages)
        let parts = try XCTUnwrap(prepared.content as? [[String: Any]])
        XCTAssertEqual(parts.first?["type"] as? String, "text")
        XCTAssertTrue((parts.first?["text"] as? String ?? "").contains("这张图里是什么？"))

        let imagePart = try XCTUnwrap(parts.first { $0["type"] as? String == "image_url" })
        let imageObject = try XCTUnwrap(imagePart["image_url"] as? [String: Any])
        let url = try XCTUnwrap(imageObject["url"] as? String)
        XCTAssertTrue(url.hasPrefix("data:image/jpeg;base64,"))
        XCTAssertTrue(url.contains(data.base64EncodedString()))
    }

    func testTextOnlyTargetCannotRegenerateImageMessage() {
        let prepared = RegeneratePayload.userContent(
            typed: "看看这张图",
            attachments: [input(imageAttachment(), imageData: Data([0x01]))],
            supportsVision: false
        )

        XCTAssertNil(prepared, "目标模型看不了图时必须走禁用路径，而不是静默丢图")
    }

    func testTextAttachmentBodyIsCarriedIntoPayload() throws {
        let attachment = ChatAttachment(
            kind: .pdf,
            fileName: "设计稿.pdf",
            relativePath: "files/设计稿.pdf",
            pageCount: 2
        )
        let prepared = try XCTUnwrap(RegeneratePayload.userContent(
            typed: "帮我总结",
            attachments: [input(attachment, text: "【第 1 页】\n着色器缓存要按帧失效")],
            supportsVision: false
        ))

        XCTAssertFalse(prepared.includesImages)
        let content = try XCTUnwrap(prepared.content as? String)
        XCTAssertTrue(content.contains("帮我总结"))
        XCTAssertTrue(content.contains("设计稿.pdf"))
        XCTAssertTrue(content.contains("着色器缓存要按帧失效"))
    }

    func testImageWithoutDataIsRejectedInsteadOfDropped() {
        let prepared = RegeneratePayload.userContent(
            typed: "看看这张图",
            attachments: [input(imageAttachment(), imageData: nil)],
            supportsVision: true
        )

        XCTAssertNil(prepared, "图片读不出来时不能悄悄退化成纯文字")
    }

    // MARK: - 目标模型能力门槛

    func testImageRegenerationBlockedForTextOnlyTarget() {
        let message = ChatMessage(
            role: .user,
            text: "看看这张图",
            attachments: [imageAttachment()]
        )

        XCTAssertNotNil(ModelSwitchTarget.imageRegenerationBlockReason(
            userMessage: message,
            config: AIChatConfig(provider: .deepseek, model: "deepseek-chat")
        ))
        XCTAssertNotNil(ModelSwitchTarget.imageRegenerationBlockReason(
            userMessage: message,
            config: AIChatConfig(provider: .zhipu, model: "glm-4-flash")
        ))
        XCTAssertNil(ModelSwitchTarget.imageRegenerationBlockReason(
            userMessage: message,
            config: AIChatConfig(provider: .zhipu, model: "glm-4v-flash")
        ), "视觉模型应该允许带图重答")
    }

    func testTextOnlyMessageIsNotBlocked() {
        let message = ChatMessage(role: .user, text: "纯文字提问")

        XCTAssertNil(ModelSwitchTarget.imageRegenerationBlockReason(
            userMessage: message,
            config: AIChatConfig(provider: .deepseek, model: "deepseek-chat")
        ))
        XCTAssertNil(ModelSwitchTarget.imageRegenerationBlockReason(
            userMessage: nil,
            config: AIChatConfig(provider: .deepseek, model: "deepseek-chat")
        ))
    }

    // MARK: - 换模型后的痕迹

    func testRegeneratedAnswerDropsOldModelTracesSourcesAndCards() {
        let source = ChatSource(title: "旧来源", url: URL(string: "https://example.com/a")!)
        let original = ChatMessage(
            role: .assistant,
            parts: [.text("旧模型的回答"), .sources([source])],
            toolTraces: [
                ChatToolTrace(
                    id: "call_1",
                    toolName: "web_search",
                    displayTitle: "搜索网页",
                    status: .success
                )
            ],
            sourceLinks: [
                ChatSourceLink(title: "旧来源", url: "https://example.com/a", snippet: "旧摘要")
            ],
            reasoningContent: "旧模型的思考",
            reasoningSeconds: 1.2,
            modelLabel: "DeepSeek"
        )

        let next = original.replacedByRegeneration("新模型的回答", modelLabel: "GLM-4-Flash")

        XCTAssertEqual(next.id, original.id, "原地替换，气泡身份不变")
        XCTAssertEqual(next.text, "新模型的回答")
        XCTAssertEqual(next.modelLabel, "GLM-4-Flash")
        XCTAssertTrue(next.toolTraceList.isEmpty)
        XCTAssertTrue(next.sourceLinkList.isEmpty)
        XCTAssertTrue(next.sources.isEmpty)
        XCTAssertNil(next.reasoningContent)
        XCTAssertNil(next.reasoningSeconds)
        XCTAssertFalse(next.hasProcessDetail)
    }
}