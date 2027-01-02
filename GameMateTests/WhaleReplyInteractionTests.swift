import XCTest
@testable import GameMate

final class WhaleReplyInteractionTests: XCTestCase {
    func testRightSwipeRejectsScrollTapAndReverse() {
        XCTAssertTrue(WhaleReplyInteraction.qualifies(CGSize(width: 63, height: 12)))
        XCTAssertFalse(WhaleReplyInteraction.qualifies(CGSize(width: 57, height: 0)))
        XCTAssertFalse(WhaleReplyInteraction.qualifies(CGSize(width: 100, height: 110)))
        XCTAssertFalse(WhaleReplyInteraction.qualifies(CGSize(width: -98, height: 1)))
    }

    func testQuotedMessageUsesOriginalTextWithoutDisplayingPrompt() throws {
        let original = "先定海面色调。\n再看细节。"
        let prompt = QuoteReference.prompt(question: "用什么颜色？", quote: original)
        let split = try XCTUnwrap(WhaleReplyInteraction.quotedQuestion(prompt))
        XCTAssertEqual(split.quote, original)
        XCTAssertEqual(split.question, "用什么颜色？")
        XCTAssertNil(WhaleReplyInteraction.quotedQuestion("普通提问\n\n追问：另一问"))
        let answer = ChatMessage(role: .assistant, text: original)
        let sent = ChatMessage(role: .user, text: prompt)
        let repeatAnswer = ChatMessage(role: .assistant, text: original)
        let messages = [answer, sent, repeatAnswer]
        XCTAssertEqual(WhaleReplyInteraction.referencedID(for: original, in: messages, before: sent.id), answer.id)
        XCTAssertEqual(WhaleReplyInteraction.referencedID(for: original, in: messages, before: nil), repeatAnswer.id)
        XCTAssertNil(WhaleReplyInteraction.referencedID(for: original, in: [sent], before: sent.id))
    }

    func testSampleIsARealCompositeCommand() throws {
        let intent = try XCTUnwrap(WorkIntentParser.command(WhaleReplyInteraction.example))
        XCTAssertEqual(intent.task, "整理海面参考图")
        XCTAssertEqual(intent.journal, "海面要留白")
        XCTAssertNotNil(intent.due)
    }
}
