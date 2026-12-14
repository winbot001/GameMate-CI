import XCTest
@testable import GameMate

/// Batch B：断流续写拼接（纯函数）与后台保活（注入假调度器）。
final class BackgroundContinuationTests: XCTestCase {

    // MARK: - StreamContinuationMerger

    func testMergePlainContinuation() {
        XCTAssertEqual(
            StreamContinuationMerger.merge(existing: "前半段", continuation: "接着写"),
            "前半段接着写"
        )
    }

    /// 模型把断点前那半句重新吐一遍：重叠部分只留一份
    func testMergeDeduplicatesOverlap() {
        let existing = "第一句。第二句已经写了半"
        let continuation = "已经写了半，接着说完。"
        let merged = StreamContinuationMerger.merge(existing: existing, continuation: continuation)

        XCTAssertEqual(merged, "第一句。第二句已经写了半，接着说完。")
        XCTAssertEqual(merged.components(separatedBy: "已经写了半").count - 1, 1)
    }

    func testMergeSkipsDuplicateNewline() {
        let merged = StreamContinuationMerger.merge(existing: "上一段\n", continuation: "\n下一段")
        XCTAssertEqual(merged, "上一段\n下一段")
    }

    func testMergeEmptyContinuationKeepsExisting() {
        XCTAssertEqual(
            StreamContinuationMerger.merge(existing: "已保留", continuation: ""),
            "已保留"
        )
        XCTAssertEqual(
            StreamContinuationMerger.merge(existing: "已保留", continuation: "   "),
            "已保留"
        )
    }

    func testMergeEmptyExistingReturnsContinuation() {
        XCTAssertEqual(
            StreamContinuationMerger.merge(existing: "", continuation: "整段新内容"),
            "整段新内容"
        )
    }

    /// 模型整段重写：直接取新文本，不把旧的拼在前面
    func testMergeFullRewrite() {
        let existing = "第一版回答"
        let continuation = "第一版回答，并且补充了更多细节。"
        XCTAssertEqual(
            StreamContinuationMerger.merge(existing: existing, continuation: continuation),
            continuation
        )
    }

    func testOverlapLengthIsCapped() {
        let existing = String(repeating: "长", count: 5_000)
        let continuation = String(repeating: "长", count: 5_000)
        XCTAssertEqual(
            StreamContinuationMerger.overlapLength(existing: existing, continuation: continuation),
            StreamContinuationMerger.maxOverlap
        )
    }

    func testPreviewMergesBufferedChunk() {
        XCTAssertEqual(
            StreamContinuationMerger.preview(existing: "前半段", buffered: "半段续写"),
            "前半段续写"
        )
    }

    // MARK: - BackgroundTaskGuard

    private final class MockScheduler: BackgroundTaskScheduling {
        private(set) var beginCount = 0
        private(set) var endedTokens: [BackgroundTaskToken] = []
        private var expirations: [() -> Void] = []

        func begin(name: String, expiration: @escaping () -> Void) -> BackgroundTaskToken {
            beginCount += 1
            expirations.append(expiration)
            return beginCount
        }

        func end(_ token: BackgroundTaskToken) {
            endedTokens.append(token)
        }

        func fireExpiration() {
            expirations.last?()
        }
    }

    func testGuardBeginsOnlyOnce() {
        let scheduler = MockScheduler()
        let guardTask = BackgroundTaskGuard(scheduler: scheduler)

        guardTask.begin()
        guardTask.begin()

        XCTAssertEqual(scheduler.beginCount, 1)
        XCTAssertTrue(guardTask.isActive)
    }

    func testGuardEndsIdempotently() {
        let scheduler = MockScheduler()
        let guardTask = BackgroundTaskGuard(scheduler: scheduler)

        guardTask.begin()
        guardTask.finish()
        guardTask.finish()
        guardTask.finish()

        XCTAssertEqual(scheduler.endedTokens, [1])
        XCTAssertFalse(guardTask.isActive)
    }

    func testExpirationHandlerTriggersFinish() {
        let scheduler = MockScheduler()
        let guardTask = BackgroundTaskGuard(scheduler: scheduler)

        guardTask.begin()
        scheduler.fireExpiration()

        XCTAssertEqual(scheduler.endedTokens, [1])
        XCTAssertFalse(guardTask.isActive)

        // 到期回调之后再次 finish 也不该重复 end
        guardTask.finish()
        XCTAssertEqual(scheduler.endedTokens, [1])
    }

    func testFinishWithoutBeginIsNoop() {
        let scheduler = MockScheduler()
        let guardTask = BackgroundTaskGuard(scheduler: scheduler)

        guardTask.finish()

        XCTAssertTrue(scheduler.endedTokens.isEmpty)
        XCTAssertFalse(guardTask.isActive)
    }

    func testGuardCanRestartAfterFinish() {
        let scheduler = MockScheduler()
        let guardTask = BackgroundTaskGuard(scheduler: scheduler)

        guardTask.begin()
        guardTask.finish()
        guardTask.begin()

        XCTAssertEqual(scheduler.beginCount, 2)
        XCTAssertTrue(guardTask.isActive)
        guardTask.finish()
        XCTAssertEqual(scheduler.endedTokens, [1, 2])
    }
}