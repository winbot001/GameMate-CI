import XCTest
@testable import GameMate

/// 板块二：单段引用追问的上下文拼装。
final class QuoteReferenceTests: XCTestCase {

    func testNormalizedTrimsAndKeepsShortText() {
        XCTAssertEqual(QuoteReference.normalized("  一段话  \n"), "一段话")
    }

    func testNormalizedClampsLongText() {
        let long = String(repeating: "字", count: 50)
        let result = QuoteReference.normalized(long, limit: 10)

        XCTAssertEqual(result.count, 11)
        XCTAssertTrue(result.hasSuffix("…"))
    }

    func testShouldOfferRequiresRealContent() {
        XCTAssertFalse(QuoteReference.shouldOffer(""))
        XCTAssertFalse(QuoteReference.shouldOffer("  "))
        XCTAssertFalse(QuoteReference.shouldOffer("a"))
        XCTAssertTrue(QuoteReference.shouldOffer("好的"))
    }

    func testCardPreviewFlattensNewlines() {
        let preview = QuoteReference.cardPreview("第一行\n第二行\n第三行")
        XCTAssertEqual(preview, "第一行 第二行 第三行")
    }

    func testPromptCarriesQuoteBeforeQuestion() throws {
        let prompt = QuoteReference.prompt(question: "这里为什么这么写？", quote: "let x = try? foo()")
        let quoteRange = try XCTUnwrap(prompt.range(of: "let x = try? foo()"))
        let questionRange = try XCTUnwrap(prompt.range(of: "追问：这里为什么这么写？"))

        XCTAssertLessThan(quoteRange.lowerBound, questionRange.lowerBound)
        XCTAssertTrue(prompt.contains("只回答这一段里的内容"))
    }

    func testPromptWithoutQuestionGivesAFocusedDefault() {
        let prompt = QuoteReference.prompt(question: "   ", quote: "引用内容")
        XCTAssertTrue(prompt.contains("引用内容"))
        XCTAssertFalse(prompt.contains("追问："))
    }

    func testEmptyQuoteFallsBackToQuestionOnly() {
        XCTAssertEqual(
            QuoteReference.prompt(question: "直接问一句", quote: "  "),
            "直接问一句"
        )
    }
}

/// 板块二：换模型重答的目标选择（含无 Key 降级）。
final class ModelSwitchTargetTests: XCTestCase {

    func testAlternativeIsAlwaysTheOtherProvider() {
        XCTAssertEqual(ModelSwitchTarget.alternative(to: .deepseek), .zhipu)
        XCTAssertEqual(ModelSwitchTarget.alternative(to: .zhipu), .deepseek)
    }

    func testActionTitleFollowsCurrentProvider() {
        XCTAssertEqual(ModelSwitchTarget.actionTitle(from: .zhipu), "用 DeepSeek 重答")
        XCTAssertEqual(ModelSwitchTarget.actionTitle(from: .deepseek), "用 智谱 重答")
    }

    func testModelNameFormatting() {
        XCTAssertEqual(ModelSwitchTarget.formattedModelName("glm-4-flash"), "GLM-4-Flash")
        XCTAssertEqual(ModelSwitchTarget.formattedModelName("glm-4.5-flash"), "GLM-4.5-Flash")
        XCTAssertEqual(ModelSwitchTarget.formattedModelName("deepseek-chat"), "deepseek-chat")
        XCTAssertEqual(ModelSwitchTarget.formattedModelName("  "), "智谱")
    }

    func testDisplayNamePerProvider() {
        XCTAssertEqual(
            ModelSwitchTarget.displayName(for: AIChatConfig(provider: .deepseek, model: "deepseek-chat")),
            "DeepSeek"
        )
        XCTAssertEqual(
            ModelSwitchTarget.displayName(for: AIChatConfig(provider: .zhipu, model: "glm-4-flash")),
            "GLM-4-Flash"
        )
    }

    func testProviderFromStoredLabel() {
        XCTAssertEqual(ModelSwitchTarget.provider(fromLabel: "GLM-4-Flash"), .zhipu)
        XCTAssertEqual(ModelSwitchTarget.provider(fromLabel: "智谱"), .zhipu)
        XCTAssertEqual(ModelSwitchTarget.provider(fromLabel: "DeepSeek"), .deepseek)
        XCTAssertNil(ModelSwitchTarget.provider(fromLabel: nil))
        XCTAssertNil(ModelSwitchTarget.provider(fromLabel: "  "))
    }

    func testOptionWithoutKeyDegradesToSettingsHint() {
        let option = ModelSwitchTarget.option(current: .zhipu) { _ in false }

        XCTAssertEqual(option.provider, .deepseek)
        XCTAssertFalse(option.hasKey)
        XCTAssertFalse(option.isAvailable)
        XCTAssertTrue(option.missingKeyHint.contains("设置"))
        // 入口不隐藏，按钮文案照常给出来
        XCTAssertEqual(option.actionTitle, "用 DeepSeek 重答")
    }

    func testOptionWithKeyIsAvailable() {
        let option = ModelSwitchTarget.option(current: .zhipu) { $0 == .deepseek }

        XCTAssertTrue(option.hasKey)
        XCTAssertTrue(option.isAvailable)
        XCTAssertTrue(option.missingKeyHint.isEmpty == false || option.hasKey)
    }
}