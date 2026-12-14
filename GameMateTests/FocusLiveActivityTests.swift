import XCTest
@testable import GameMate

final class FocusLiveActivityTests: XCTestCase {
    func testStateMachineStartsAndRejectsEmptyTitle() {
        var state = FocusLiveActivityState()
        XCTAssertFalse(state.isRunning)
        XCTAssertFalse(state.start(title: "   "))
        XCTAssertFalse(state.isRunning)

        let start = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(state.start(title: "写周报", at: start))
        XCTAssertTrue(state.isRunning)
        XCTAssertEqual(state.title, "写周报")
        XCTAssertEqual(state.startedAt, start)
    }

    func testSecondStartDoesNotResetTimer() {
        var state = FocusLiveActivityState()
        let first = Date(timeIntervalSince1970: 1_800_000_000)
        let second = first.addingTimeInterval(300)
        XCTAssertTrue(state.start(title: "写周报", at: first))
        XCTAssertFalse(state.start(title: "另一件", at: second))
        XCTAssertEqual(state.startedAt, first)
        XCTAssertEqual(state.title, "写周报")
    }

    func testFinishOnlyOnce() {
        var state = FocusLiveActivityState()
        XCTAssertFalse(state.finish(completed: true))
        state.start(title: "写周报", at: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertTrue(state.finish(completed: true, at: Date(timeIntervalSince1970: 1_800_000_010)))
        XCTAssertFalse(state.isRunning)
        XCTAssertFalse(state.finish(completed: false))
        XCTAssertEqual(state.phase, .ended(at: Date(timeIntervalSince1970: 1_800_000_010), completed: true))
    }

    func testReset() {
        var state = FocusLiveActivityState()
        state.start(title: "写周报")
        state.reset()
        XCTAssertEqual(state.phase, .idle)
        XCTAssertFalse(state.isRunning)
    }

    func testStartDecision() {
        XCTAssertEqual(FocusActivityPolicy.startDecision(areActivitiesEnabled: false, isRunning: false), .disabled)
        XCTAssertEqual(FocusActivityPolicy.startDecision(areActivitiesEnabled: true, isRunning: true), .alreadyRunning)
        XCTAssertEqual(FocusActivityPolicy.startDecision(areActivitiesEnabled: true, isRunning: false), .allowed)
    }

    func testElapsedMath() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(FocusActivityPolicy.elapsedSeconds(from: start, to: start.addingTimeInterval(754)), 754)
        XCTAssertEqual(FocusActivityPolicy.elapsedSeconds(from: start, to: start.addingTimeInterval(-5)), 0)
        XCTAssertEqual(FocusActivityPolicy.elapsedText(754), "12:34")
        XCTAssertEqual(FocusActivityPolicy.elapsedText(3_723), "1:02:03")
        XCTAssertEqual(FocusActivityPolicy.elapsedText(-3), "00:00")
    }
}