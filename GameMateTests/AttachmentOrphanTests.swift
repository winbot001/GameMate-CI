import XCTest
@testable import GameMate

/// 附件 / 分享图片的孤儿清理：
/// - 分享被 consume 后图片一起删；
/// - prune 扫掉没有任何 JSON 引用的图片；
/// - 删除会话后，其独占附件被清掉、仍被别的会话引用的保留。
@MainActor
final class AttachmentOrphanTests: XCTestCase {

    private var directories: [URL] = []

    override func tearDown() {
        for directory in directories {
            try? FileManager.default.removeItem(at: directory)
        }
        directories.removeAll()
        super.tearDown()
    }

    private func temporaryDirectory(_ label: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        directories.append(url)
        return url
    }

    // MARK: - ShareInboxStore

    func testConsumeRemovesSharedImage() throws {
        let root = try temporaryDirectory("share-consume")
        let store = ShareInboxStore(containerURL: root)
        let relative = try XCTUnwrap(store.saveImage(Data([0x01, 0x02, 0x03])))
        let payload = SharePayload(kind: .image, imageRelativePath: relative)
        XCTAssertTrue(store.save(payload))

        let consumed = store.consume(id: payload.id)
        XCTAssertEqual(consumed?.imageRelativePath, relative)
        XCTAssertNil(store.load(id: payload.id), "JSON 只消费一次")
        XCTAssertNil(store.imageData(for: relative), "consume 后图片原件也要删掉")
    }

    func testPruneRemovesUnreferencedImagesAndKeepsReferencedOnes() throws {
        let root = try temporaryDirectory("share-prune")
        let store = ShareInboxStore(containerURL: root)

        let referenced = try XCTUnwrap(store.saveImage(Data([0x11])))
        let orphan = try XCTUnwrap(store.saveImage(Data([0x22])))
        let payload = SharePayload(kind: .image, imageRelativePath: referenced)
        XCTAssertTrue(store.save(payload))

        store.prune(olderThan: 24 * 60 * 60, now: Date())

        XCTAssertNotNil(store.imageData(for: referenced), "仍被 JSON 引用的图片必须保留")
        XCTAssertNil(store.imageData(for: orphan), "没有任何引用的图片应被清掉")
    }

    // MARK: - ChatAttachmentStore

    func testPruneOrphansKeepsReferencedFiles() throws {
        let root = try temporaryDirectory("attachments-prune")
        let store = ChatAttachmentStore(root: root)
        let kept = try store.saveFile(data: Data("保留".utf8), fileName: "kept.txt")
        let orphan = try store.saveFile(data: Data("孤儿".utf8), fileName: "orphan.txt")

        store.pruneOrphans(keeping: [kept])

        XCTAssertTrue(store.fileExists(relativePath: kept))
        XCTAssertFalse(store.fileExists(relativePath: orphan))
    }

    // MARK: - 删除会话

    func testDeletingConversationRemovesItsOrphanAttachments() throws {
        let support = try temporaryDirectory("conversation-delete")
        let attachments = ChatAttachmentStore(root: support)
        let conversations = ConversationStore(
            root: support,
            attachmentStore: attachments
        )

        let id = conversations.newConversation()
        let relativePath = try attachments.saveFile(data: Data("会话附件".utf8), fileName: "note.txt")
        let attachment = ChatAttachment(
            kind: .text,
            fileName: "note.txt",
            byteSize: 12,
            relativePath: relativePath
        )
        conversations.save(
            [ChatMessage(role: .user, text: "带附件的消息", attachments: [attachment])],
            into: id
        )
        XCTAssertTrue(attachments.fileExists(relativePath: relativePath))

        conversations.delete(id)

        XCTAssertFalse(attachments.fileExists(relativePath: relativePath), "会话删掉后附件应被清理")
    }

    func testDeletingOneConversationKeepsAttachmentReferencedByAnother() throws {
        let support = try temporaryDirectory("conversation-keep")
        let attachments = ChatAttachmentStore(root: support)
        let conversations = ConversationStore(
            root: support,
            attachmentStore: attachments
        )

        let relativePath = try attachments.saveFile(data: Data("共享附件".utf8), fileName: "shared.txt")
        let attachment = ChatAttachment(
            kind: .text,
            fileName: "shared.txt",
            byteSize: 12,
            relativePath: relativePath
        )

        let first = conversations.newConversation()
        conversations.save(
            [ChatMessage(role: .user, text: "第一段", attachments: [attachment])],
            into: first
        )
        let second = conversations.newConversation()
        conversations.save(
            [ChatMessage(role: .user, text: "第二段", attachments: [attachment])],
            into: second
        )

        conversations.delete(first)

        XCTAssertTrue(
            attachments.fileExists(relativePath: relativePath),
            "另一个会话还引用着它，不能误删"
        )
    }
}