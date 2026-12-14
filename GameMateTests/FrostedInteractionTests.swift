import XCTest
@testable import GameMate

final class FrostedInteractionTests: XCTestCase {
    func testSearchMatchesRepositoryMetadataAndIgnoresOuterSpaces() {
        let repo = TrendingRepo(owner: "whale", name: "reader", description: "快速阅读",
                                language: "Swift", stars: "3", todayStars: nil, url: nil)
        for query in [" swift ", "WHALE/reader", "阅读", "\n "] {
            XCTAssertEqual(DiscoverFilter(query).repos([repo]), [repo])
        }
        XCTAssertTrue(DiscoverFilter("Rust").repos([repo]).isEmpty)
    }

    func testReaderRejectsCustomAndRelativeLinks() throws {
        for value in ["gamemate://ask", "mailto:user@example.org", "/article", "file:///tmp/notes"] {
            XCTAssertFalse(try XCTUnwrap(URL(string: value)).isReadableWebLink)
        }
        XCTAssertTrue(try XCTUnwrap(URL(string: "https://example.org")).isReadableWebLink)
    }

    @MainActor
    func testDraftSurvivesSwitchAndPruningButNotConversationDeletion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = ChatAttachmentStore(root: root)
        let store = ConversationStore(root: root, attachmentStore: files)
        let first = store.newConversation()
        let draft = store.draft(for: first)
        draft.text = "未发送"
        draft.append("分享内容")
        let path = try files.saveFile(data: Data("note".utf8), fileName: "note.txt")
        let file = ChatAttachment(kind: .text, fileName: "note.txt", relativePath: path)
        draft.attachments.items = [
            ComposedAttachment(attachment: file, extractedText: "note", previewImage: nil,
                               visionImageJPEG: nil, pending: false, failureNote: nil)
        ]
        let second = store.newConversation()
        XCTAssertTrue(store.draft(for: second).text.isEmpty)
        store.delete(second)
        XCTAssertEqual(store.draft(for: first).text, "未发送\n分享内容")
        XCTAssertTrue(files.fileExists(relativePath: path))
        store.delete(first)
        XCTAssertFalse(files.fileExists(relativePath: path))
    }

    @MainActor
    func testCompletingSendPreservesNextAttachment() {
        let composer = AttachmentComposer()
        let file = ChatAttachment(kind: .text, fileName: "note.txt", relativePath: "files/note.txt")
        let sent = ComposedAttachment(attachment: file, extractedText: "", previewImage: nil,
                                      visionImageJPEG: nil, pending: false, failureNote: nil)
        var next = sent
        next.attachment.id = UUID()
        composer.items = [sent, next]
        composer.markSent([sent])
        XCTAssertEqual(composer.items.map(\.id), [next.id])
    }
}
