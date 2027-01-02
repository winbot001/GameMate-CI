import XCTest
@testable import GameMate

final class ActionReceiptCountdownTests: XCTestCase {
    private let created = Date(timeIntervalSince1970: 1_800_000_000)

    private func receipt(
        payload: ReceiptUndo? = .removeTodo(UUID()),
        undoable: Bool = true,
        undone: Bool = false
    ) -> ActionReceipt {
        ActionReceipt(
            action: "todo.add",
            target: "写周报",
            summary: "新建待办「写周报」",
            createdAt: created,
            undoable: undoable,
            undone: undone,
            payload: payload
        )
    }

    func testUndoWindowIsFourSeconds() {
        XCTAssertEqual(ActionReceipt.undoWindow, 4)
    }

    func testRemainingTimeCountsDownAndStopsAtZero() {
        let item = receipt()

        XCTAssertEqual(item.undoSecondsRemaining(at: created), 4, accuracy: 0.001)
        XCTAssertEqual(
            item.undoSecondsRemaining(at: created.addingTimeInterval(1.2)),
            2.8,
            accuracy: 0.001
        )
        XCTAssertEqual(item.undoSecondsRemaining(at: created.addingTimeInterval(9)), 0)
    }

    func testCountdownRoundsUpForDisplay() {
        let item = receipt()

        XCTAssertEqual(item.undoCountdown(at: created), 4)
        XCTAssertEqual(item.undoCountdown(at: created.addingTimeInterval(0.2)), 4)
        XCTAssertEqual(item.undoCountdown(at: created.addingTimeInterval(1.2)), 3)
        XCTAssertEqual(item.undoCountdown(at: created.addingTimeInterval(3.1)), 1)
        XCTAssertEqual(item.undoCountdown(at: created.addingTimeInterval(4)), 0)
    }

    func testUndoableOnlyInsideWindow() {
        let item = receipt()

        XCTAssertTrue(item.isUndoableNow(at: created))
        XCTAssertTrue(item.isUndoableNow(at: created.addingTimeInterval(3.9)))
        XCTAssertFalse(item.isUndoableNow(at: created.addingTimeInterval(4)))
    }

    func testUndoneOrNoPayloadIsNotUndoable() {
        XCTAssertFalse(receipt(undone: true).isUndoableNow(at: created))
        XCTAssertFalse(receipt(payload: nil).isUndoableNow(at: created))
        XCTAssertFalse(receipt(payload: ReceiptUndo.none).isUndoableNow(at: created))
        XCTAssertFalse(receipt(undoable: false).isUndoableNow(at: created))
    }
}