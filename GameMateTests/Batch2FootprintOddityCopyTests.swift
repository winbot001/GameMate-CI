import XCTest
@testable import GameMate

/// Batch 2 · P1-16 足迹标题与空态同一判据、P1-17 怪事册否定词与词边界。
@MainActor
final class Batch2FootprintAndOddityTests: XCTestCase {
    private func date(_ h: Int, _ min: Int) -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 11
        components.hour = h
        components.minute = min
        return Calendar.current.date(from: components)!
    }

    // MARK: - P1-16 emptyText 不顶掉节点、标题同判据

    func testEmptyTextNoLongerContradictsTitle() {
        // 报告里的现场：标题「走了 9,240 步」，正文「今天还没什么可讲的」。
        let input = DayStoryInput(
            day: LifeDay(dayKey: "2026-12-11"),
            steps: 9240,
            now: date(22, 0)
        )
        let story = FootprintStoryEngine.dayStory(input)

        XCTAssertEqual(story.steps, 9240)
        XCTAssertTrue(story.title.contains("9,240"))
        XCTAssertFalse(story.title.contains("没什么可讲"))
        // 有步数就不算「没内容」：补充说明也不能说「没什么可讲」。
        XCTAssertFalse(story.emptyText?.contains("没什么可讲") ?? false)
    }

    func testNodesAreKeptWhenEmptyTextIsPresent() {
        let input = DayStoryInput(
            day: LifeDay(dayKey: "2026-12-11"),
            interactions: [date(8, 0)],
            steps: 9240,
            now: date(22, 0)
        )
        let story = FootprintStoryEngine.dayStory(input)

        XCTAssertFalse(story.nodes.isEmpty)
        XCTAssertNotNil(story.emptyText)
        // emptyText 现在是「补充一句」，不是覆盖叙事。
        XCTAssertFalse(story.emptyText?.contains("还没打开过我") ?? false)
    }

    func testQuietDayUsesTheSameJudgementInTitleAndEmptyText() {
        let input = DayStoryInput(
            day: LifeDay(dayKey: "2026-12-11"),
            steps: 0,
            now: date(22, 0)
        )
        let story = FootprintStoryEngine.dayStory(input)

        XCTAssertTrue(story.nodes.isEmpty)
        XCTAssertEqual(story.title, "今天还没什么可讲的")
        XCTAssertTrue(story.emptyText?.contains("还没什么可讲") ?? false)
    }

    // MARK: - P1-17 否定词过滤

    func testNegatedHabitSentencesDoNotCreateOddities() {
        XCTAssertNil(OddityEngine.habitText(for: "今天没喝咖啡，状态还行"))
        XCTAssertNil(OddityEngine.habitText(for: "我已经戒了咖啡"))
        XCTAssertNil(OddityEngine.habitText(for: "现在不太想跑步"))
        XCTAssertNotNil(OddityEngine.habitText(for: "今天喝了咖啡，还行"))
        XCTAssertNotNil(OddityEngine.habitText(for: "早上跑步比以前轻松"))
    }

    // MARK: - P1-17 词边界

    func testSingleCharacterStepKeyDoesNotMatchSyncOrSteps() {
        XCTAssertFalse(OddityEngine.containsKeyword("先同步一下昨天的记录", "步"))
        XCTAssertFalse(OddityEngine.containsKeyword("按这三个步骤走就行", "步"))
        XCTAssertFalse(OddityEngine.containsKeyword("这是一次进步", "步"))
        XCTAssertTrue(OddityEngine.containsKeyword("今天走了八千步", "步"))
        XCTAssertTrue(OddityEngine.containsKeyword("今天步数够了", "步"))
    }

    // MARK: - P1-17 删除按 stableID、可恢复

    func testDeletedOddityIsBlockedByStableIDAndCanBeRestored() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("batch2-oddity-\(UUID().uuidString).json")
        let store = ExperienceStore(fileURL: url)
        let now = date(20, 0)

        var entry = DiaryEntry()
        entry.text = "今天喝了咖啡，还行"
        entry.date = now
        store.refreshDerived(diary: [entry], todos: [], chats: [], now: now)

        guard let oddity = store.oddities.first(where: { $0.text == "你常用咖啡给自己提神" }) else {
            return XCTFail("应生成咖啡那条怪事")
        }
        XCTAssertEqual(oddity.id, OddityEngine.stableID(oddity.text))

        store.deleteOddity(oddity)
        XCTAssertFalse(store.oddities.contains { $0.id == oddity.id })
        XCTAssertEqual(store.deletedOddities.count, 1)

        // 重新派生也不会复活
        store.refreshDerived(diary: [entry], todos: [], chats: [], now: now)
        XCTAssertFalse(store.oddities.contains { $0.id == oddity.id })

        // 恢复后回到列表，且下一次派生不会再被挡住
        XCTAssertTrue(store.restoreOddity(oddity))
        XCTAssertTrue(store.oddities.contains { $0.id == oddity.id })
        XCTAssertTrue(store.deletedOddities.isEmpty)
    }

    func testDeletingOneOddityDoesNotBanTheWholeTemplateSet() {
        XCTAssertNotEqual(
            OddityEngine.stableID("你常用咖啡给自己提神"),
            OddityEngine.stableID("你有跑步的习惯")
        )
        // 删一条不会写进 text 键：只有稳定的 id 进黑名单。
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("batch2-oddity2-\(UUID().uuidString).json")
        let store = ExperienceStore(fileURL: url)
        let oddity = Oddity(
            id: OddityEngine.stableID("你有跑步的习惯"),
            text: "你有跑步的习惯",
            evidence: "早上跑步比以前轻松",
            source: "日记",
            createdAt: date(8, 0)
        )
        store.deleteOddity(oddity)
        XCTAssertTrue(store.data.deletedOddityKeys.contains(oddity.id))
        XCTAssertFalse(store.data.deletedOddityKeys.contains(oddity.text))
    }
}

// MARK: - 「聊过 N 次」只增不减

@MainActor
final class Batch2RelationshipTallyTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "Batch2Tally-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testChatCountOnlyMovesForward() {
        let key = "batch2.tally"

        XCTAssertEqual(
            RelationshipContext.cumulativeChatCount(observed: 12, defaults: defaults, storageKey: key),
            12
        )
        XCTAssertEqual(
            RelationshipContext.cumulativeChatCount(observed: 15, defaults: defaults, storageKey: key),
            15
        )
        // 删了一个会话 / 超过 100 条被裁剪：能数到的变少了，但累计值绝不倒退。
        XCTAssertEqual(
            RelationshipContext.cumulativeChatCount(observed: 4, defaults: defaults, storageKey: key),
            15
        )
        // 继续聊：只把增量加上去。
        XCTAssertEqual(
            RelationshipContext.cumulativeChatCount(observed: 20, defaults: defaults, storageKey: key),
            20
        )
        XCTAssertEqual(
            RelationshipContext.cumulativeChatCount(observed: 2, defaults: defaults, storageKey: key),
            20
        )
    }

    func testChatCountPersistsAcrossLaunches() {
        let key = "batch2.tally"
        _ = RelationshipContext.cumulativeChatCount(observed: 7, defaults: defaults, storageKey: key)
        // 模拟重启：同一份 UserDefaults 再算一次，读数不变。
        XCTAssertEqual(
            RelationshipContext.cumulativeChatCount(observed: 3, defaults: defaults, storageKey: key),
            7
        )
    }
}

// MARK: - P1-22 人话报错

@MainActor
final class Batch2UserFacingCopyTests: XCTestCase {
    func testModelErrorsNeverLeakEngineeringText() {
        let bad400 = UserFacingCopy.ai(status: 400)
        XCTAssertFalse(bad400.text.contains("400"))
        XCTAssertFalse(bad400.text.contains("模型返回"))
        XCTAssertEqual(bad400.recovery, .retry)

        XCTAssertEqual(UserFacingCopy.ai(status: 401).recovery, .configureKey)
        XCTAssertEqual(UserFacingCopy.ai(status: 403).recovery, .configureKey)
        // 配额 / 服务端 → 稍后再试
        XCTAssertEqual(UserFacingCopy.ai(status: 429).recovery, .wait)
        XCTAssertEqual(UserFacingCopy.ai(status: 503).recovery, .wait)
        // 超时 → 重试
        XCTAssertEqual(UserFacingCopy.ai(status: 504).recovery, .retry)
    }

    func testNetworkAndSpeechMapToTheRightAction() {
        XCTAssertEqual(UserFacingCopy.network(URLError(.timedOut)).recovery, .retry)
        XCTAssertEqual(UserFacingCopy.network(URLError(.notConnectedToInternet)).recovery, .retry)
        XCTAssertEqual(UserFacingCopy.speechPermission().recovery, .openSettings)
        XCTAssertEqual(UserFacingCopy.speechUnavailable().recovery, .wait)
        XCTAssertEqual(UserFacingCopy.speechFailure(nil).recovery, .retry)
    }

    func testDeepSeekErrorDescriptionIsHumanReadable() {
        let error = DeepSeekError.badResponse(400, "invalid request: bad payload")
        XCTAssertFalse(error.errorDescription?.contains("模型返回") ?? true)
        XCTAssertFalse(error.errorDescription?.contains("400") ?? true)
        XCTAssertEqual(error.recovery, .retry)

        XCTAssertEqual(DeepSeekError.unauthorized.recovery, .configureKey)
        XCTAssertEqual(DeepSeekError.missingKey.recovery, .configureKey)
        XCTAssertEqual(DeepSeekError.toolLoopExceeded.recovery, .retry)
    }

    func testEveryRecoveryHasAClearActionTitle() {
        XCTAssertEqual(UserFacingRecovery.openSettings.actionTitle, "去系统设置")
        XCTAssertEqual(UserFacingRecovery.retry.actionTitle, "再试一次")
        XCTAssertEqual(UserFacingRecovery.wait.actionTitle, "好，等会儿")
        XCTAssertEqual(UserFacingRecovery.configureKey.actionTitle, "去设置看看")
        XCTAssertNil(UserFacingRecovery.none.actionTitle)
    }
}

// MARK: - P1-7 组件完成不撒谎

final class Batch2WidgetHonestyTests: XCTestCase {
    private func snapshot(title: String = "写周报", todoID: String? = nil) -> WidgetSnapshot {
        WidgetSnapshot(oneThingTitle: title, oneThingTodoID: todoID)
    }

    func testWidgetConfirmationIsHonestWithoutAppGroup() {
        let plan = CompleteOneThingPlan.completeTodo(id: UUID().uuidString)
        let text = CompleteOneThingLogic.widgetConfirmation(
            plan: plan,
            snapshot: snapshot(),
            savedToSharedStore: false,
            queuedForApp: false
        )

        XCTAssertEqual(text, "还没和主 App 同步上，点开鲸确认一下。")
        XCTAssertNotEqual(
            text,
            CompleteOneThingLogic.confirmation(for: plan, snapshot: snapshot())
        )
        XCTAssertFalse(text.contains("收好了"))
    }

    func testWidgetConfirmationOnlyClaimsSuccessWhenBothWritesWorked() {
        let plan = CompleteOneThingPlan.markSnapshotDone
        XCTAssertEqual(
            CompleteOneThingLogic.widgetConfirmation(
                plan: plan,
                snapshot: snapshot(),
                savedToSharedStore: true,
                queuedForApp: false
            ),
            "还没和主 App 同步上，点开鲸确认一下。"
        )
        XCTAssertEqual(
            CompleteOneThingLogic.widgetConfirmation(
                plan: plan,
                snapshot: snapshot(),
                savedToSharedStore: true,
                queuedForApp: true
            ),
            "今天这件事收好了。"
        )
    }

    func testNoopPlansKeepTheirNormalCopy() {
        XCTAssertEqual(
            CompleteOneThingLogic.widgetConfirmation(
                plan: .alreadyDone,
                snapshot: snapshot(),
                savedToSharedStore: false,
                queuedForApp: false
            ),
            "今天那件事已经收好了。"
        )
        XCTAssertEqual(
            CompleteOneThingLogic.widgetConfirmation(
                plan: .nothingToDo,
                snapshot: nil,
                savedToSharedStore: false,
                queuedForApp: false
            ),
            "今天还没有要收的事。"
        )
    }

    func testStoreAndQueueReportFailureWithoutSharedContainer() {
        let store = WidgetSnapshotStore(
            appGroupID: "group.invalid.batch2",
            localDirectory: nil,
            containerURLProvider: { _ in nil }
        )
        XCTAssertFalse(store.canWriteSharedSnapshot)
        XCTAssertFalse(store.save(snapshot()))
        XCTAssertNil(store.writableDirectory)

        let queue = WidgetActionQueue(
            appGroupID: "group.invalid.batch2",
            containerURLProvider: { _ in nil }
        )
        XCTAssertFalse(queue.enqueueCompleteOneThing())
        XCTAssertNil(queue.consume())
    }
}

// MARK: - §2.5 OpenLoop 人称

final class Batch2OpenLoopPronounTests: XCTestCase {
    func testGroupPronounIsNotTurnedIntoSecondPersonPlural() {
        XCTAssertEqual(OpenLoopCopy.secondPerson("我们周末去爬山"), "我们周末去爬山")
        XCTAssertEqual(OpenLoopCopy.secondPerson("我想去跑步"), "你想去跑步")
        XCTAssertEqual(OpenLoopCopy.secondPerson("我们和我都要早睡"), "我们和你都要早睡")
    }

    func testOpenerKeepsTheUsersOwnWords() {
        let loop = OpenLoop(
            content: "我们周末去爬山",
            evidence: "我们周末去爬山。",
            source: .conversation
        )
        let text = OpenLoopCopy.opener(
            for: loop,
            evidence: LoopEvidence(steps: 1200, awayMinutes: 30),
            now: Date()
        )
        XCTAssertTrue(text.contains("我们周末去爬山"))
        XCTAssertFalse(text.contains("你们"))
    }
}
