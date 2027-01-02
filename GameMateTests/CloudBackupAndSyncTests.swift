import XCTest
@testable import GameMate

/// 备份载荷编解码与校验和、恢复合并防重复、云端简报幂等合入 `BriefingInboxStore`、
/// 云端不可用时自动降级本地。
///
/// 全部走纯逻辑 + 临时文件，不发任何网络请求。
@MainActor
final class CloudBackupAndSyncTests: XCTestCase {

    private var temporaryURLs: [URL] = []

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        calendar.locale = Locale(identifier: "zh_CN")
        return calendar
    }()

    /// 只用于构造凭据夹具，不是任何真实服务器的 Token
    private let tokenFixture = "a1b2c3d4e5f60718293a4b5c6d7e8f90" + "00112233445566778899aabbccddeeff"
    private let fingerprintFixture = "4ef7e8a45721b609c7b4a04991e16ed333488e3ddec4772308fa5332e149690d"

    override func tearDown() {
        for url in temporaryURLs {
            try? FileManager.default.removeItem(at: url)
        }
        temporaryURLs.removeAll()
        super.tearDown()
    }

    private func temporaryFile(_ name: String) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name)_\(UUID().uuidString).json")
        temporaryURLs.append(url)
        return url
    }

    private func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return encoder
    }

    private func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private func sampleRule(_ text: String) -> UserRule {
        UserRule(content: text, createdAt: Date(timeIntervalSince1970: 1_700_000_000))
    }

    private func sampleSkill(_ name: String, id: String? = nil) -> QuickSkill {
        QuickSkill(
            id: id ?? ("custom." + UUID().uuidString),
            name: name,
            summary: "摘要",
            template: "模板 \(name)",
            needsSubject: false,
            placeholder: "",
            isBuiltin: false,
            symbol: "bolt.fill"
        )
    }

    private func sampleLoop(_ content: String) -> OpenLoop {
        OpenLoop(
            content: content,
            evidence: "原话",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            source: .conversation
        )
    }

    // MARK: - 备份载荷：摘要与编解码

    func testPayloadDigestIsStableAndIntact() {
        let payload = CloudBackupPayload(
            generatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            rules: [sampleRule("先做最重要的一件事")],
            digest: ""
        ).sealed()

        XCTAssertEqual(payload.digest.count, 64)
        XCTAssertEqual(payload.digest, payload.digest.lowercased())
        XCTAssertTrue(payload.isIntact)
        XCTAssertEqual(payload.digest, payload.canonicalFingerprint, "封口之后重算必须一致")
    }

    func testPayloadDigestIgnoresTheDigestFieldItself() {
        var payload = CloudBackupPayload(generatedAt: Date(timeIntervalSince1970: 1_700_000_000)).sealed()
        let original = payload.digest
        payload.digest = String(repeating: "0", count: 64)
        XCTAssertFalse(payload.isIntact)
        XCTAssertEqual(payload.canonicalFingerprint, original)
    }

    func testPayloadSurvivesJSONRoundTrip() throws {
        let payload = CloudBackupPayload(
            generatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            rules: [sampleRule("规则一"), sampleRule("规则二")],
            skills: [sampleSkill("周报")],
            openLoops: [sampleLoop("下周把方案交出去")],
            briefingTopics: [BriefingTopic(kind: .githubTrending)],
            knowledgeDocuments: [
                CloudBackupKnowledgeDocument(
                    id: "doc-1",
                    title: "一份资料",
                    sourceKind: "pdf",
                    charCount: 1200,
                    chunkCount: 3
                )
            ],
            digest: ""
        ).sealed()

        let data = try makeEncoder().encode(payload)
        let decoded = try makeDecoder().decode(CloudBackupPayload.self, from: data)
        XCTAssertEqual(decoded.rules.count, 2)
        XCTAssertEqual(decoded.skills.count, 1)
        XCTAssertEqual(decoded.openLoops.count, 1)
        XCTAssertEqual(decoded.briefingTopics.count, 1)
        XCTAssertEqual(decoded.knowledgeDocuments.first?.chunkCount, 3)
        XCTAssertTrue(decoded.isIntact, "编码 → 解码之后摘要仍然要对得上")
    }

    func testPayloadDetectsTamperedContent() throws {
        let payload = CloudBackupPayload(
            generatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            rules: [sampleRule("原规则")],
            digest: ""
        ).sealed()

        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: try makeEncoder().encode(payload)) as? [String: Any]
        )
        var rules = try XCTUnwrap(object["rules"] as? [[String: Any]])
        rules[0]["content"] = "被改过的规则"
        object["rules"] = rules
        let tampered = try JSONSerialization.data(withJSONObject: object)
        let decoded = try makeDecoder().decode(CloudBackupPayload.self, from: tampered)

        XCTAssertFalse(decoded.isIntact, "内容被改过之后摘要必须对不上")
        XCTAssertEqual(decoded.rules.first?.content, "被改过的规则")
    }

    func testPayloadWithEmptyDigestIsNotIntact() {
        XCTAssertFalse(CloudBackupPayload(generatedAt: Date(), digest: "").isIntact)
    }

    func testPayloadItemCountCoversAllFiveBuckets() {
        let payload = CloudBackupPayload(
            rules: [sampleRule("a")],
            skills: [sampleSkill("b")],
            openLoops: [sampleLoop("c")],
            briefingTopics: [BriefingTopic(kind: .stockWatch)],
            knowledgeDocuments: [
                CloudBackupKnowledgeDocument(id: "d", title: "t", sourceKind: "file")
            ],
            digest: ""
        )
        XCTAssertEqual(payload.itemCount, 5)
    }

    func testPayloadDecodeToleratesMissingFields() throws {
        let json = "{\"version\":1}"
        let decoded = try makeDecoder().decode(CloudBackupPayload.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.version, 1)
        XCTAssertTrue(decoded.rules.isEmpty)
        XCTAssertTrue(decoded.skills.isEmpty)
        XCTAssertFalse(decoded.isIntact)
    }

    // MARK: - 恢复合并：防重复

    func testMergePlanSkipsExistingRules() {
        let payload = CloudBackupPayload(rules: [sampleRule("先做最重要的")], digest: "")
        let plan = CloudRestoreMerger.plan(
            payload: payload,
            existingRules: [sampleRule("先做最重要的")],
            existingSkills: [],
            existingOpenLoops: [],
            existingTopics: []
        )
        XCTAssertTrue(plan.rules.isEmpty)
        XCTAssertGreaterThanOrEqual(plan.skippedCount, 1)
        XCTAssertTrue(plan.isNoop)
    }

    func testMergePlanAddsNewRulesOnly() {
        let payload = CloudBackupPayload(rules: [sampleRule("旧规则"), sampleRule("新规则")], digest: "")
        let plan = CloudRestoreMerger.plan(
            payload: payload,
            existingRules: [sampleRule("旧规则")],
            existingSkills: [],
            existingOpenLoops: [],
            existingTopics: []
        )
        XCTAssertEqual(plan.rules.map(\.content), ["新规则"])
        XCTAssertFalse(plan.isNoop)
    }

    func testMergePlanRespectsRuleLimit() {
        let payload = CloudBackupPayload(
            rules: (0..<3).map { sampleRule("规则\($0)") },
            digest: ""
        )
        let plan = CloudRestoreMerger.plan(
            payload: payload,
            existingRules: [sampleRule("已有")],
            existingSkills: [],
            existingOpenLoops: [],
            existingTopics: [],
            ruleLimit: 2
        )
        XCTAssertEqual(plan.rules.count, 1, "1 条已有 + 1 条新增刚好到上限 2")
    }

    func testMergePlanSkipsExistingSkillsByIDAndByName() {
        let existing = sampleSkill("周报", id: "custom.known")
        let payload = CloudBackupPayload(
            skills: [
                sampleSkill("周报", id: "custom.other"),
                sampleSkill("另一个", id: "custom.known"),
                sampleSkill("全新的", id: "custom.brand-new")
            ],
            digest: ""
        )
        let plan = CloudRestoreMerger.plan(
            payload: payload,
            existingRules: [],
            existingSkills: [existing],
            existingOpenLoops: [],
            existingTopics: []
        )
        XCTAssertEqual(plan.skills.map(\.name), ["全新的"])
    }

    func testMergePlanDedupesOpenLoopsByContent() {
        let payload = CloudBackupPayload(
            openLoops: [sampleLoop("把体检预约了"), sampleLoop("另一件事")],
            digest: ""
        )
        let plan = CloudRestoreMerger.plan(
            payload: payload,
            existingRules: [],
            existingSkills: [],
            existingOpenLoops: [sampleLoop("把体检预约了")],
            existingTopics: []
        )
        XCTAssertEqual(plan.openLoops.map(\.content), ["另一件事"])
    }

    func testMergePlanDedupesTopicsByID() {
        let topic = BriefingTopic(kind: .stockWatch)
        let other = BriefingTopic(kind: .keywordDigest, keywords: ["AI"])
        let payload = CloudBackupPayload(briefingTopics: [topic, other, BriefingTopic(kind: .githubTrending)], digest: "")
        let plan = CloudRestoreMerger.plan(
            payload: payload,
            existingRules: [],
            existingSkills: [],
            existingOpenLoops: [],
            existingTopics: [topic]
        )
        XCTAssertEqual(plan.topics.map(\.id), [other.id])
    }

    func testMergePlanIsIdempotentOnSecondPass() {
        let payload = CloudBackupPayload(
            rules: [sampleRule("A")],
            skills: [sampleSkill("B")],
            openLoops: [sampleLoop("C")],
            briefingTopics: [BriefingTopic(kind: .stockWatch)],
            digest: ""
        )
        let first = CloudRestoreMerger.plan(
            payload: payload,
            existingRules: [],
            existingSkills: [],
            existingOpenLoops: [],
            existingTopics: []
        )
        XCTAssertEqual(first.addedCount, 4)

        let second = CloudRestoreMerger.plan(
            payload: payload,
            existingRules: first.rules,
            existingSkills: first.skills,
            existingOpenLoops: first.openLoops,
            existingTopics: first.topics
        )
        XCTAssertTrue(second.isNoop, "同样的备份再合并一次必须是空操作")
        XCTAssertEqual(second.addedCount, 0)
    }

    func testMergePlanCountsKnowledgeMetadataWithoutContents() {
        let payload = CloudBackupPayload(
            knowledgeDocuments: [
                CloudBackupKnowledgeDocument(id: "1", title: "A", sourceKind: "pdf"),
                CloudBackupKnowledgeDocument(id: "2", title: "B", sourceKind: "file")
            ],
            digest: ""
        )
        let plan = CloudRestoreMerger.plan(
            payload: payload,
            existingRules: [],
            existingSkills: [],
            existingOpenLoops: [],
            existingTopics: []
        )
        XCTAssertEqual(plan.knowledgeDocumentCount, 2)
        XCTAssertTrue(plan.isNoop, "只恢复元数据不算合并动作")
    }

    func testNormalizedTextIgnoresCaseAndWhitespace() {
        XCTAssertEqual(CloudRestoreMerger.normalized("  Hello  "), CloudRestoreMerger.normalized("hello"))
        XCTAssertNotEqual(CloudRestoreMerger.normalized("a"), CloudRestoreMerger.normalized("b"))
    }

    func testRestoreOutcomeSummaryMentionsCounts() {
        let outcome = CloudRestoreOutcome(
            rulesAdded: 2,
            skillsAdded: 1,
            loopsAdded: 0,
            topicsAdded: 1,
            knowledgeDocuments: 3,
            skippedCount: 4,
            isNoop: false
        )
        XCTAssertTrue(outcome.summaryText.contains("2 条规则"))
        XCTAssertTrue(outcome.summaryText.contains("1 个技能"))
        XCTAssertTrue(outcome.summaryText.contains("3 份索引记录"))
        XCTAssertFalse(outcome.summaryText.isEmpty)
    }

    func testRestoreOutcomeNoopSummary() {
        let outcome = CloudRestoreOutcome(
            rulesAdded: 0,
            skillsAdded: 0,
            loopsAdded: 0,
            topicsAdded: 0,
            knowledgeDocuments: 0,
            skippedCount: 5,
            isNoop: true
        )
        XCTAssertTrue(outcome.summaryText.contains("没有需要合并的新内容"))
    }

    // MARK: - 云端简报：幂等合入 BriefingInboxStore
    //
    // 简报夹具的时间必须落在「最近 60 天」之内：`BriefingInboxStore.add` 会按
    // `BriefingRules.retentionDays` 立即裁剪，写死成 2026-06 这种历史日期，
    // 在真实时钟（runner 上是 2026-12）下刚插进去就被裁掉，断言会假阴性。

    /// 距现在 N 小时前的 ISO8601（保证落在保留窗口内）
    private func isoHoursAgo(_ hours: Double) -> String {
        CloudCoding.string(from: Date().addingTimeInterval(-hours * 3600))
    }

    /// 同一个本地日里的第 N 小时（用当天零点做锚点，绝不会跨零点）
    private func isoToday(hourOffset: Double) -> String {
        let startOfDay = Calendar.current.startOfDay(for: Date())
        return CloudCoding.string(from: startOfDay.addingTimeInterval(hourOffset * 3600))
    }

    private func sampleBriefing(
        id: String = "brief-1",
        topic: String = "AI 编程",
        generatedAt: String? = nil,
        body: String = "正文"
    ) -> CloudBriefing {
        CloudBriefing(
            id: id,
            topicTitle: topic,
            generatedAt: generatedAt ?? isoHoursAgo(1),
            summaryLine: "摘要",
            markdownBody: body
        )
    }

    func testBriefingMapsIntoLocalItem() {
        let briefing = sampleBriefing()
        let item = briefing.asBriefingItem()
        XCTAssertEqual(item.topicTitle, "AI 编程")
        XCTAssertEqual(item.markdownBody, "正文")
        XCTAssertEqual(item.id, briefing.localItemID)
        XCTAssertEqual(item.topicId, briefing.localTopicID)
        XCTAssertNotNil(CloudCoding.date(from: briefing.generatedAt))
    }

    func testBriefingStableIDsAreDeterministic() {
        XCTAssertEqual(sampleBriefing().localItemID, sampleBriefing().localItemID)
        XCTAssertEqual(sampleBriefing().localTopicID, sampleBriefing(topic: "AI 编程").localTopicID)
        XCTAssertNotEqual(sampleBriefing(topic: "AI 编程").localTopicID, sampleBriefing(topic: "GitHub 涨星").localTopicID)
    }

    func testBriefingMergeIsIdempotentAgainstRealInbox() {
        let url = temporaryFile("briefing")
        let inbox = BriefingInboxStore(fileURL: url, calendar: calendar)
        let remote = [sampleBriefing()]

        let first = CloudBriefingMerger.merge(remote, existing: inbox.items)
        XCTAssertEqual(first.count, 1)
        for item in first { XCTAssertNotNil(inbox.add(item)) }
        XCTAssertEqual(inbox.items.count, 1)

        let second = CloudBriefingMerger.merge(remote, existing: inbox.items)
        XCTAssertTrue(second.isEmpty, "同样的云端简报再同步一次不能插第二条")
        XCTAssertEqual(inbox.items.count, 1)
        let stored = inbox.items[0]
        XCTAssertTrue(inbox.hasItem(topicId: stored.topicId, dayKey: stored.dayKey))
    }

    func testBriefingMergeKeepsDifferentDays() {
        let url = temporaryFile("briefing")
        let inbox = BriefingInboxStore(fileURL: url, calendar: calendar)
        let dayOne = sampleBriefing(id: "b1", generatedAt: isoToday(hourOffset: -12))
        let dayTwo = sampleBriefing(id: "b2", generatedAt: isoToday(hourOffset: 12))

        for item in CloudBriefingMerger.merge([dayOne], existing: inbox.items) { inbox.add(item) }
        let second = CloudBriefingMerger.merge([dayTwo], existing: inbox.items)
        XCTAssertEqual(second.count, 1, "同主题不同日期是两份不同的简报")
        for item in second { inbox.add(item) }
        XCTAssertEqual(inbox.items.count, 2)
    }

    func testBriefingMergeSkipsSameTopicSameDayWithDifferentID() {
        let url = temporaryFile("briefing")
        let inbox = BriefingInboxStore(fileURL: url, calendar: calendar)
        let first = sampleBriefing(id: "b1", generatedAt: isoToday(hourOffset: 12))
        for item in CloudBriefingMerger.merge([first], existing: inbox.items) { inbox.add(item) }

        // 同主题同一天、但服务端给了另一个 id：仍然要按「同主题同一天只留一份」跳过
        // 两个时间点用「当天零点 + 12h / + 13h」，跨任何时区都必然是同一天
        let duplicate = sampleBriefing(id: "b2", generatedAt: isoToday(hourOffset: 13))
        let merged = CloudBriefingMerger.merge([duplicate], existing: inbox.items)
        XCTAssertTrue(merged.isEmpty)
    }

    func testBriefingMergeSortsNewestFirst() {
        let older = sampleBriefing(id: "old", generatedAt: "2026-06-01T08:30:00Z")
        let newer = sampleBriefing(id: "new", topic: "GitHub 涨星", generatedAt: "2026-06-03T08:30:00Z")
        let merged = CloudBriefingMerger.merge([older, newer], existing: [])
        XCTAssertEqual(merged.map(\.topicTitle), ["GitHub 涨星", "AI 编程"])
    }

    // MARK: - 云端不可用：自动降级本地

    func testSyncDegradesWhenNotPaired() async {
        let config = CloudBridgeConfig(
            fileURL: temporaryFile("cloud_config"),
            credentialStore: InMemoryCloudCredentialStore()
        )
        let inbox = BriefingInboxStore(fileURL: temporaryFile("briefing"), calendar: calendar)
        let sync = CloudBriefingSync(config: config, inbox: inbox)

        let result = await sync.syncIfNeeded()
        XCTAssertTrue(result.isDegraded)
        XCTAssertEqual(result.addedCount, 0)
        XCTAssertFalse(result.message.isEmpty)
        XCTAssertTrue(inbox.items.isEmpty, "降级时一条简报都不该动")
    }

    func testSyncDegradesWhenAutoSyncIsOff() async throws {
        // 先做成「已配对」，再把自动同步关掉：整条同步路径必须安静地什么都不做
        let configURL = temporaryFile("cloud_config")
        let store = InMemoryCloudCredentialStore(
            credentials: CloudBridgeCredentials(bearerToken: tokenFixture, certificateSHA256: fingerprintFixture)
        )
        try Data(
            "{\"enabled\":true,\"host\":\"203.0.113.10\",\"port\":8443,\"autoSyncBriefings\":false}".utf8
        ).write(to: configURL)

        let config = CloudBridgeConfig(fileURL: configURL, credentialStore: store)
        XCTAssertTrue(config.isReady)
        XCTAssertFalse(config.autoSyncBriefings)

        let inbox = BriefingInboxStore(fileURL: temporaryFile("briefing"), calendar: calendar)
        let sync = CloudBriefingSync(config: config, inbox: inbox)
        let result = await sync.syncIfNeeded()

        XCTAssertTrue(result.isDegraded)
        XCTAssertFalse(sync.isSyncEnabled)
        XCTAssertTrue(inbox.items.isEmpty)
    }

    // MARK: - 云端任务快照 → 既有本地记录

    func testSnapshotMapsToCompletedDeepTaskRecord() {
        let snapshot = CloudTaskSnapshot(
            id: "abc123",
            goal: "调研三款 RAG 框架",
            status: .succeeded,
            progress: 1,
            stepText: "云端已完成",
            report: DeepTaskReportPayload(title: "云端调研报告"),
            html: "<html></html>"
        )
        let record = snapshot.makeDeepTaskRecord(htmlRelativePath: "agent_tasks/cloud-abc123.html")
        XCTAssertEqual(record.id, "cloud-abc123")
        XCTAssertEqual(record.status, .completed)
        XCTAssertEqual(record.report?.title, "云端调研报告")
        XCTAssertEqual(record.totalSteps, 1)
        XCTAssertEqual(record.plan.steps.first?.status, .done)
        XCTAssertEqual(record.htmlRelativePath, "agent_tasks/cloud-abc123.html")
        XCTAssertEqual(record.goal, "调研三款 RAG 框架")
    }

    func testSnapshotMapsEveryStatus() {
        let pairs: [(CloudTaskStatus, DeepTaskStatus, DeepTaskStepStatus)] = [
            (.queued, .running, .pending),
            (.running, .running, .pending),
            (.succeeded, .completed, .done),
            (.failed, .failed, .skipped),
            (.cancelled, .canceled, .skipped)
        ]
        for (cloud, deep, step) in pairs {
            let snapshot = CloudTaskSnapshot(id: "x", goal: "g", status: cloud)
            let record = snapshot.makeDeepTaskRecord()
            XCTAssertEqual(record.status, deep, "云端状态 \(cloud.rawValue) 映射错了")
            XCTAssertEqual(record.plan.steps.first?.status, step)
        }
    }

    func testSnapshotDecodesTolerantJSON() throws {
        let json = """
        {"id":"t1","goal":"目标","status":"succeeded","progress":1,
         "createdAt":"2026-06-01T08:00:00Z","updatedAt":"2026-06-01T09:00:00Z",
         "report":{"title":"报告","executiveSummary":"结论","generatedAt":"2026-06-01T09:00:00Z"},
         "markdown":"# 报告","html":"<html></html>"}
        """
        let snapshot = try CloudCoding.makeDecoder().decode(CloudTaskSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(snapshot.status, .succeeded)
        XCTAssertEqual(snapshot.report?.title, "报告")
        XCTAssertEqual(snapshot.clampedProgress, 1)
        XCTAssertNotNil(snapshot.createdAtDate)
        XCTAssertTrue(snapshot.progressText.contains("云端已完成"))
    }

    func testSnapshotDecodeToleratesUnknownStatusAndMissingFields() throws {
        let json = "{\"id\":\"t2\",\"status\":\"weird\"}"
        let snapshot = try CloudCoding.makeDecoder().decode(CloudTaskSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(snapshot.status, .failed, "认不出的状态一律按失败处理，不假装在跑")
        XCTAssertEqual(snapshot.progress, 0)
        XCTAssertNil(snapshot.report)
        XCTAssertTrue(snapshot.goal.isEmpty)
    }

    func testSnapshotProgressIsClamped() {
        let snapshot = CloudTaskSnapshot(id: "t", goal: "g", status: .running, progress: 5)
        XCTAssertEqual(snapshot.clampedProgress, 1)
        let negative = CloudTaskSnapshot(id: "t", goal: "g", status: .running, progress: -1)
        XCTAssertEqual(negative.clampedProgress, 0)
    }

    func testTaskTrackDecodeToleratesMissingFields() throws {
        let json = "{\"id\":\"t1\",\"goal\":\"目标\"}"
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let track = try decoder.decode(CloudTaskTrack.self, from: Data(json.utf8))
        XCTAssertEqual(track.id, "t1")
        XCTAssertEqual(track.cloudStatus, .failed)
        XCTAssertFalse(track.recordSaved)
        XCTAssertTrue(track.isTerminal)
    }

    // MARK: - 错误文案

    func testEveryCloudErrorHasUserFacingCopy() {
        let errors: [CloudBridgeError] = [
            .notConfigured,
            .certificateMismatch,
            .unauthorized,
            .rateLimited(retryAfter: 60),
            .locked(retryAfter: 300),
            .payloadTooLarge,
            .serverUnavailable,
            .requestRejected(status: 404),
            .timeout,
            .offline,
            .cancelled,
            .malformedReply
        ]
        for error in errors {
            let message = error.userFacingMessage
            XCTAssertFalse(message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(error) 没有文案")
            XCTAssertFalse(message.text.contains("Bearer"), "文案里不能出现凭据字样")
        }
    }

    func testCredentialMismatchCopyPointsToRepairing() {
        let message = CloudBridgeError.certificateMismatch.userFacingMessage
        XCTAssertTrue(message.text.contains("证书"))
        XCTAssertEqual(message.recovery, .configureKey)
    }

    func testOfflineCopyPromisesLocalStillWorks() {
        let message = CloudBridgeError.offline.userFacingMessage
        XCTAssertTrue(message.text.contains("本地"))
    }

    // MARK: - 客户端纯逻辑

    func testPathSafeStripsUnsafeCharacters() {
        XCTAssertEqual(CloudBridgeClient.pathSafe("abc-123_X"), "abc-123_X")
        XCTAssertEqual(CloudBridgeClient.pathSafe("../../etc/passwd"), "etcpasswd")
        XCTAssertEqual(CloudBridgeClient.pathSafe(""), "unknown")
        XCTAssertEqual(CloudBridgeClient.pathSafe("中文"), "unknown")
    }

    func testErrorCodeExtraction() {
        let body = Data("{\"error\":{\"code\":\"ip_locked\",\"message\":\"x\"}}".utf8)
        XCTAssertEqual(CloudBridgeClient.errorCode(in: body), "ip_locked")
        XCTAssertNil(CloudBridgeClient.errorCode(in: Data("{}".utf8)))
        XCTAssertNil(CloudBridgeClient.errorCode(in: Data("not json".utf8)))
    }

    func testDeltaTextExtraction() {
        XCTAssertEqual(CloudBridgeClient.deltaText(in: Data("{\"delta\":\"你好\"}".utf8)), "你好")
        XCTAssertNil(CloudBridgeClient.deltaText(in: Data("{\"other\":1}".utf8)))
        XCTAssertNil(CloudBridgeClient.deltaText(in: Data("[DONE]".utf8)))
    }

    func testBackendErrorRecognition() {
        let body = Data("{\"error\":{\"code\":\"backend_unavailable\"}}".utf8)
        XCTAssertEqual(CloudBridgeClient.backendError(in: body), .serverUnavailable)
        XCTAssertNil(CloudBridgeClient.backendError(in: Data("{\"delta\":\"ok\"}".utf8)))
    }

    func testMapStatusTranslatesHTTPCodes() {
        func response(_ code: Int, retryAfter: String? = nil) -> HTTPURLResponse {
            var headers: [String: String] = [:]
            if let retryAfter { headers["Retry-After"] = retryAfter }
            return HTTPURLResponse(
                url: URL(string: "https://203.0.113.10:8443/v1/health")!,
                statusCode: code,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            )!
        }

        XCTAssertEqual(CloudBridgeClient.mapStatus(response(401), data: Data()), .unauthorized)
        XCTAssertEqual(CloudBridgeClient.mapStatus(response(413), data: Data()), .payloadTooLarge)
        XCTAssertEqual(
            CloudBridgeClient.mapStatus(response(429, retryAfter: "30"), data: Data()),
            .rateLimited(retryAfter: 30)
        )
        let locked = Data("{\"error\":{\"code\":\"ip_locked\"}}".utf8)
        XCTAssertEqual(CloudBridgeClient.mapStatus(response(429), data: locked), .locked(retryAfter: nil))
        XCTAssertEqual(CloudBridgeClient.mapStatus(response(503), data: Data()), .serverUnavailable)
    }

    func testCloudCodingDateParsingAcceptsBothShapes() {
        XCTAssertNotNil(CloudCoding.date(from: "2026-06-01T08:30:00Z"))
        XCTAssertNotNil(CloudCoding.date(from: "2026-06-01T08:30:00.250Z"))
        XCTAssertNil(CloudCoding.date(from: ""))
        XCTAssertNil(CloudCoding.date(from: nil))
        XCTAssertNil(CloudCoding.date(from: "not-a-date"))
    }

    func testHealthDurationText() {
        XCTAssertEqual(CloudHealth.durationText(0), "0 分钟")
        XCTAssertEqual(CloudHealth.durationText(90), "1 分钟")
        XCTAssertEqual(CloudHealth.durationText(3_660), "1 小时 1 分")
        XCTAssertEqual(CloudHealth.durationText(90_000), "1 天 1 小时")
    }

    func testHealthSummaryFallsBackToVersion() {
        let health = CloudHealth(version: "4.0.0")
        XCTAssertTrue(health.summaryLine.contains("4.0.0"))
    }

    func testHermesModeTitle() {
        XCTAssertEqual(CloudHermesStatus(gateway: true, mode: "gateway").modeTitle, "Hermes Gateway")
        XCTAssertEqual(CloudHermesStatus(gateway: false, cli: true, mode: "cli").modeTitle, "Hermes CLI")
        XCTAssertEqual(CloudHermesStatus(mode: "unavailable").modeTitle, "Hermes 未就绪")
    }
}