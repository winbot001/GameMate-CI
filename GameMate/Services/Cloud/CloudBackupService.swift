import Foundation
import Observation

// MARK: - 备份载荷

/// 资料库只备份**元数据**：正文（可能几百 MB）不进云备份，重装后可以重新导入。
/// 记下标题、出处、切片数、摘要，是为了「重装之后知道原来收过什么」。
struct CloudBackupKnowledgeDocument: Codable, Equatable, Hashable {
    var id: String
    var title: String
    var sourceKind: String
    var sourceURL: String?
    var createdAt: Date
    var charCount: Int
    var chunkCount: Int
    var summary: String

    init(
        id: String,
        title: String,
        sourceKind: String,
        sourceURL: String? = nil,
        createdAt: Date = Date(),
        charCount: Int = 0,
        chunkCount: Int = 0,
        summary: String = ""
    ) {
        self.id = id
        self.title = title
        self.sourceKind = sourceKind
        self.sourceURL = sourceURL
        self.createdAt = createdAt
        self.charCount = max(0, charCount)
        self.chunkCount = max(0, chunkCount)
        self.summary = summary
    }

    init(_ document: KnowledgeDocument) {
        self.init(
            id: document.id,
            title: document.title,
            sourceKind: document.sourceKind.rawValue,
            sourceURL: document.sourceURL,
            createdAt: document.createdAt,
            charCount: document.charCount,
            chunkCount: document.chunkCount,
            summary: document.summary
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, sourceKind, sourceURL, createdAt, charCount, chunkCount, summary
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        title = (try? container.decodeIfPresent(String.self, forKey: .title)) ?? ""
        sourceKind = (try? container.decodeIfPresent(String.self, forKey: .sourceKind)) ?? "file"
        sourceURL = try? container.decodeIfPresent(String.self, forKey: .sourceURL)
        createdAt = (try? container.decodeIfPresent(Date.self, forKey: .createdAt)) ?? Date()
        charCount = (try? container.decodeIfPresent(Int.self, forKey: .charCount)) ?? 0
        chunkCount = (try? container.decodeIfPresent(Int.self, forKey: .chunkCount)) ?? 0
        summary = (try? container.decodeIfPresent(String.self, forKey: .summary)) ?? ""
    }
}

/// 跨重装的个人数据备份。版本化 + 自带 SHA-256 摘要。
///
/// 摘要算的是「除了 `digest` 之外全部字段的规范 JSON」（键排序、无空白、时间截到秒），
/// 所以下载回来重算一遍就能判断内容有没有被动过——
/// 不依赖服务端的序列化细节，也不受字段顺序影响。
struct CloudBackupPayload: Codable, Equatable {
    static let currentVersion = 1
    /// 与 `bridge_server.py` 的 `MAX_BACKUP_BYTES` 对齐
    static let maxBytes = 10 * 1024 * 1024

    var version: Int
    var generatedAt: Date
    var rules: [UserRule]
    var skills: [QuickSkill]
    var openLoops: [OpenLoop]
    var briefingTopics: [BriefingTopic]
    var knowledgeDocuments: [CloudBackupKnowledgeDocument]
    var digest: String

    init(
        version: Int = CloudBackupPayload.currentVersion,
        generatedAt: Date = Date(),
        rules: [UserRule] = [],
        skills: [QuickSkill] = [],
        openLoops: [OpenLoop] = [],
        briefingTopics: [BriefingTopic] = [],
        knowledgeDocuments: [CloudBackupKnowledgeDocument] = [],
        digest: String = ""
    ) {
        self.version = version
        self.generatedAt = generatedAt
        self.rules = rules
        self.skills = skills
        self.openLoops = openLoops
        self.briefingTopics = briefingTopics
        self.knowledgeDocuments = knowledgeDocuments
        self.digest = digest
    }

    private enum CodingKeys: String, CodingKey {
        case version, generatedAt, rules, skills, openLoops
        case briefingTopics, knowledgeDocuments, digest
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? container.decodeIfPresent(Int.self, forKey: .version)) ?? 0
        generatedAt = (try? container.decodeIfPresent(Date.self, forKey: .generatedAt)) ?? Date()
        rules = (try? container.decodeIfPresent([UserRule].self, forKey: .rules)) ?? []
        skills = (try? container.decodeIfPresent([QuickSkill].self, forKey: .skills)) ?? []
        openLoops = (try? container.decodeIfPresent([OpenLoop].self, forKey: .openLoops)) ?? []
        briefingTopics = (try? container.decodeIfPresent([BriefingTopic].self, forKey: .briefingTopics)) ?? []
        knowledgeDocuments = (try? container.decodeIfPresent(
            [CloudBackupKnowledgeDocument].self,
            forKey: .knowledgeDocuments
        )) ?? []
        digest = (try? container.decodeIfPresent(String.self, forKey: .digest)) ?? ""
    }

    /// 条目总数（界面上「共 28 项」）
    var itemCount: Int {
        rules.count + skills.count + openLoops.count + briefingTopics.count + knowledgeDocuments.count
    }

    /// 除 `digest` 外全部字段的规范 JSON 的 SHA-256
    var canonicalFingerprint: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        var mirror = self
        mirror.digest = ""
        guard let data = try? encoder.encode(mirror) else { return "" }
        return PinnedHTTPSessionDelegate.sha256Hex(of: data)
    }

    /// 下载回来的载荷自校验
    var isIntact: Bool {
        guard !digest.isEmpty else { return false }
        return digest == canonicalFingerprint
    }

    /// 封口：把摘要算好再写死
    func sealed() -> CloudBackupPayload {
        var copy = self
        copy.digest = copy.canonicalFingerprint
        return copy
    }
}

// MARK: - 恢复合并计划（纯逻辑）

struct CloudRestorePlan: Equatable {
    var rules: [UserRule]
    var skills: [QuickSkill]
    var openLoops: [OpenLoop]
    var topics: [BriefingTopic]
    var knowledgeDocumentCount: Int
    var skippedCount: Int

    var isNoop: Bool {
        rules.isEmpty && skills.isEmpty && openLoops.isEmpty && topics.isEmpty
    }

    var addedCount: Int {
        rules.count + skills.count + openLoops.count + topics.count
    }

    var summaryText: String {
        if isNoop { return "云端备份里没有需要合并的新内容" }
        var pieces: [String] = []
        if !rules.isEmpty { pieces.append("\(rules.count) 条规则") }
        if !skills.isEmpty { pieces.append("\(skills.count) 个技能") }
        if !openLoops.isEmpty { pieces.append("\(openLoops.count) 条未闭环") }
        if !topics.isEmpty { pieces.append("\(topics.count) 个简报主题") }
        return "合并了 " + pieces.joined(separator: "、")
    }
}

/// 恢复合并规则：**只增不减**，绝不动本地已有数据。
///
/// 去重口径：
/// * 规则：正文归一化后比较（去空白 + 忽略大小写）；
/// * 技能：同 id 或同名都算重复；
/// * 未闭环：正文归一化后比较；
/// * 简报主题：同 id 算重复。
enum CloudRestoreMerger {
    /// 与 `UserRuleStore.maxRules` 保持同口径（这里不直接引用，避免跨 actor 隔离）
    static let defaultRuleLimit = 40

    static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func plan(
        payload: CloudBackupPayload,
        existingRules: [UserRule],
        existingSkills: [QuickSkill],
        existingOpenLoops: [OpenLoop],
        existingTopics: [BriefingTopic],
        ruleLimit: Int = CloudRestoreMerger.defaultRuleLimit
    ) -> CloudRestorePlan {
        let knownRuleTexts = Set(existingRules.map { normalized($0.displayText) })
        let knownSkillIDs = Set(existingSkills.map(\.id))
        let knownSkillNames = Set(existingSkills.map { normalized($0.name) })
        let knownLoopTexts = Set(existingOpenLoops.map { normalized($0.content) })
        let knownTopicIDs = Set(existingTopics.map(\.id))

        var skipped = 0

        var rules: [UserRule] = []
        var ruleTexts = knownRuleTexts
        for rule in payload.rules {
            let key = normalized(rule.displayText)
            guard !key.isEmpty else { skipped += 1; continue }
            guard !ruleTexts.contains(key) else { skipped += 1; continue }
            guard existingRules.count + rules.count < ruleLimit else { skipped += 1; continue }
            ruleTexts.insert(key)
            // 换成本地新 id，避免两份备份里同一条规则撞 id
            rules.append(UserRule(content: rule.content, createdAt: rule.createdAt, enabled: rule.enabled))
        }

        var skills: [QuickSkill] = []
        var skillIDs = knownSkillIDs
        var skillNames = knownSkillNames
        for skill in payload.skills {
            let nameKey = normalized(skill.name)
            guard !nameKey.isEmpty else { skipped += 1; continue }
            guard !skillIDs.contains(skill.id), !skillNames.contains(nameKey) else { skipped += 1; continue }
            skillIDs.insert(skill.id)
            skillNames.insert(nameKey)
            skills.append(
                QuickSkill(
                    id: "custom." + UUID().uuidString,
                    name: skill.name,
                    summary: skill.summary,
                    template: skill.template,
                    needsSubject: skill.needsSubject,
                    placeholder: skill.placeholder,
                    isBuiltin: false,
                    symbol: skill.symbol
                )
            )
        }

        var loops: [OpenLoop] = []
        var loopTexts = knownLoopTexts
        for loop in payload.openLoops {
            let key = normalized(loop.content)
            guard !key.isEmpty else { skipped += 1; continue }
            guard !loopTexts.contains(key) else { skipped += 1; continue }
            loopTexts.insert(key)
            loops.append(loop)
        }

        var topics: [BriefingTopic] = []
        var topicIDs = knownTopicIDs
        for topic in payload.briefingTopics {
            guard !topic.kind.isRetired, !topicIDs.contains(topic.id) else { skipped += 1; continue }
            topicIDs.insert(topic.id)
            topics.append(topic)
        }

        return CloudRestorePlan(
            rules: rules,
            skills: skills,
            openLoops: loops,
            topics: topics,
            knowledgeDocumentCount: payload.knowledgeDocuments.count,
            skippedCount: skipped
        )
    }
}

/// 恢复完之后给用户看的结果。
struct CloudRestoreOutcome: Equatable {
    var rulesAdded: Int
    var skillsAdded: Int
    var loopsAdded: Int
    var topicsAdded: Int
    var knowledgeDocuments: Int
    var skippedCount: Int
    var isNoop: Bool

    var summaryText: String {
        if isNoop {
            return knowledgeDocuments > 0
                ? "云端备份里没有新内容（资料库有 \(knowledgeDocuments) 份索引记录，正文不在云备份里）"
                : "云端备份里没有需要合并的新内容"
        }
        var pieces: [String] = []
        if rulesAdded > 0 { pieces.append("\(rulesAdded) 条规则") }
        if skillsAdded > 0 { pieces.append("\(skillsAdded) 个技能") }
        if loopsAdded > 0 { pieces.append("\(loopsAdded) 条未闭环") }
        if topicsAdded > 0 { pieces.append("\(topicsAdded) 个简报主题") }
        var text = "从云端恢复并合并了 " + pieces.joined(separator: "、")
        if knowledgeDocuments > 0 {
            text += "；资料库另有 \(knowledgeDocuments) 份索引记录（正文不在云备份里，需要重新导入）"
        }
        return text
    }
}

// MARK: - 服务

/// 加密云备份与恢复。
///
/// 打包范围就是任务里点名的那五件：`UserRuleStore` 规则、`QuickSkillStore` 自定义技能、
/// `OpenLoopStore` 未闭环、`BriefingInboxStore` 订阅主题、`KnowledgeBaseStore` 文档元数据。
/// 恢复走 `CloudRestoreMerger` 的「只增不减」，本地旧数据一条都不会被覆盖。
@MainActor
@Observable
final class CloudBackupService {
    static let shared = CloudBackupService()

    private(set) var isUploading = false
    private(set) var isRestoring = false
    /// 最近一次失败的一句人话
    private(set) var lastError: String?
    private(set) var lastReceipt: CloudBackupReceipt?
    private(set) var lastRestoreOutcome: CloudRestoreOutcome?
    /// 云端最新备份的时间（下拉前先看一眼，界面上「上次备份」用）
    private(set) var latestBackupAt: Date?

    @ObservationIgnored private let config: CloudBridgeConfig
    @ObservationIgnored private let rules: UserRuleStore
    @ObservationIgnored private let skills: QuickSkillStore
    @ObservationIgnored private let openLoops: OpenLoopStore
    @ObservationIgnored private let inbox: BriefingInboxStore
    @ObservationIgnored private let knowledge: KnowledgeLibrary
    @ObservationIgnored private let clientFactory: (CloudBridgeEndpoint) -> CloudBridgeClient
    @ObservationIgnored private let nowProvider: () -> Date

    init(
        config: CloudBridgeConfig? = nil,
        rules: UserRuleStore? = nil,
        skills: QuickSkillStore? = nil,
        openLoops: OpenLoopStore? = nil,
        inbox: BriefingInboxStore? = nil,
        knowledge: KnowledgeLibrary? = nil,
        clientFactory: ((CloudBridgeEndpoint) -> CloudBridgeClient)? = nil,
        nowProvider: @escaping () -> Date = Date.init
    ) {
        self.config = config ?? CloudBridgeConfig.shared
        self.rules = rules ?? UserRuleStore.shared
        self.skills = skills ?? QuickSkillStore.shared
        self.openLoops = openLoops ?? OpenLoopStore.shared
        self.inbox = inbox ?? BriefingInboxStore.shared
        self.knowledge = knowledge ?? KnowledgeLibrary.shared
        self.clientFactory = clientFactory ?? { CloudBridgeClient(endpoint: $0) }
        self.nowProvider = nowProvider
    }

    // MARK: - 打包

    /// 把当前用户数据收成一份带摘要的载荷（不联网）。
    func makePayload(now: Date? = nil) async -> CloudBackupPayload {
        let stamp = now ?? nowProvider()
        // 打包前刷新一次元数据，保证云端备份额度里是最新的一批文档标题/统计。
        await knowledge.reload()
        let documents = knowledge.documents
        let payload = CloudBackupPayload(
            generatedAt: stamp,
            rules: rules.rules,
            skills: skills.customs,
            openLoops: openLoops.openLoops(),
            briefingTopics: inbox.topics,
            knowledgeDocuments: documents.map(CloudBackupKnowledgeDocument.init),
            digest: ""
        )
        return payload.sealed()
    }

    /// 编码成上传用的字节；超过 10MB 直接失败（不偷偷截断内容）。
    func encodedPayload(now: Date? = nil) async -> Data? {
        let payload = await makePayload(now: now)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(payload) else {
            lastError = "备份打包失败，先看看本地数据是否完整。"
            return nil
        }
        guard data.count <= CloudBackupPayload.maxBytes else {
            lastError = CloudBridgeError.payloadTooLarge.userFacingMessage.text
            return nil
        }
        return data
    }

    // MARK: - 上传

    /// 一键云端备份。成功返回服务端回执（含传输层校验和）。
    func upload(now: Date? = nil) async -> CloudBackupReceipt? {
        guard let endpoint = config.endpoint else {
            lastError = CloudBridgeError.notConfigured.userFacingMessage.text
            return nil
        }
        guard let data = await encodedPayload(now: now) else { return nil }
        guard !isUploading else { return nil }

        isUploading = true
        defer { isUploading = false }

        let client = clientFactory(endpoint)
        do {
            let receipt = try await client.uploadBackup(data)
            lastReceipt = receipt
            lastError = nil
            config.markBackup(at: now ?? nowProvider())
            return receipt
        } catch {
            lastError = ((error as? CloudBridgeError) ?? .malformedReply).userFacingMessage.text
            return nil
        }
    }

    // MARK: - 拉取

    /// 只取云端最新一份备份（恢复前的第一步）。
    func fetchLatest() async -> CloudBackupEnvelope? {
        guard let endpoint = config.endpoint else {
            lastError = CloudBridgeError.notConfigured.userFacingMessage.text
            return nil
        }
        let client = clientFactory(endpoint)
        do {
            let envelope = try await client.latestBackup()
            latestBackupAt = envelope.updatedAtDate
            lastError = nil
            return envelope
        } catch {
            lastError = ((error as? CloudBridgeError) ?? .malformedReply).userFacingMessage.text
            return nil
        }
    }

    // MARK: - 恢复

    /// 带完整性校验的恢复：摘要不对直接拒绝，绝不把坏数据合进本地。
    func restore(_ envelope: CloudBackupEnvelope) async -> CloudRestoreOutcome? {
        guard envelope.payload.isIntact else {
            lastError = "云端备份的校验和对不上，这次没有动本地数据。"
            return nil
        }
        guard !isRestoring else { return nil }
        isRestoring = true
        defer { isRestoring = false }

        let plan = CloudRestoreMerger.plan(
            payload: envelope.payload,
            existingRules: rules.rules,
            existingSkills: skills.customs,
            existingOpenLoops: openLoops.openLoops(),
            existingTopics: inbox.topics
        )
        let outcome = apply(plan)
        lastRestoreOutcome = outcome
        lastError = nil
        return outcome
    }

    /// 一步到位：拉最新 + 校验 + 合并。
    func restoreLatest() async -> CloudRestoreOutcome? {
        guard let envelope = await fetchLatest() else { return nil }
        return await restore(envelope)
    }

    /// 把合并计划真正落到各个 Store。
    func apply(_ plan: CloudRestorePlan, now: Date? = nil) -> CloudRestoreOutcome {
        let stamp = now ?? nowProvider()
        var rulesAdded = 0
        for rule in plan.rules {
            if rules.add(rule.content, now: stamp) != nil { rulesAdded += 1 }
        }

        var skillsAdded = 0
        for skill in plan.skills {
            if skills.add(
                name: skill.name,
                summary: skill.summary,
                template: skill.template,
                needsSubject: skill.needsSubject,
                placeholder: skill.placeholder,
                symbol: skill.symbol
            ) != nil {
                skillsAdded += 1
            }
        }

        var loopsAdded = 0
        for loop in plan.openLoops {
            let candidate = OpenLoopCandidate(
                content: loop.content,
                evidence: loop.evidence,
                strength: .strong,
                dueAt: loop.dueAt,
                topicKey: loop.topicKey
            )
            if openLoops.add(candidate, source: loop.source, now: stamp) != nil { loopsAdded += 1 }
        }

        var topicsAdded = 0
        for topic in plan.topics {
            guard inbox.topic(id: topic.id) == nil else { continue }
            inbox.upsert(topic)
            topicsAdded += 1
        }

        return CloudRestoreOutcome(
            rulesAdded: rulesAdded,
            skillsAdded: skillsAdded,
            loopsAdded: loopsAdded,
            topicsAdded: topicsAdded,
            knowledgeDocuments: plan.knowledgeDocumentCount,
            skippedCount: plan.skippedCount,
            isNoop: rulesAdded + skillsAdded + loopsAdded + topicsAdded == 0
        )
    }
}