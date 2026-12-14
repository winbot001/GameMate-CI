import XCTest
@testable import GameMate

final class IFlytekTTSTests: XCTestCase {
    func testChunksKeepOriginalPunctuation() {
        let text = "你好吗？我很好！走吧。"
        let chunks = IFlytekTTS.chunks(of: text)
        XCTAssertEqual(chunks.joined(), text)
        XCTAssertFalse(chunks.contains { $0.contains("？。") || $0.contains("！。") })
    }

    func testLongTextWithoutPunctuationIsHardSplit() {
        let text = String(repeating: "字", count: 750)
        let chunks = IFlytekTTS.chunks(of: text, limit: 300)
        XCTAssertTrue(chunks.allSatisfy { $0.count <= 300 })
        XCTAssertEqual(chunks.joined(), text)
    }

    func testShortTextStaysOneChunk() {
        XCTAssertEqual(IFlytekTTS.chunks(of: "早。"), ["早。"])
    }
}
