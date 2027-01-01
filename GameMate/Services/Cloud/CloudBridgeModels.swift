import CryptoKit
import Foundation

// MARK: - 时间与编解码

/// 云端协议里的时间一律是 `2026-01-02T03:04:05Z`。
/// 服务端发得规整，但客户端仍然两种都认（带/不带小数秒），手机时间乱掉也不至于整条解码失败。
enum CloudCoding {
    static let fractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static let plainFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func date(from string: String?) -> Date? {
        guard let raw = string?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if let parsed = fractionalFormatter.date(from: raw) { return parsed }
        if let parsed = plainFormatter.date(from: raw) { return parsed }
        return nil
    }

    static func string(from date: Date) -> String {
        plainFormatter.string(from: date)
    }

    /// 统一的解码器：云端报告里的 `generatedAt` 是 ISO 字符串，
    /// 用 `.iso8601` 才能让 `DeepTaskReportPayload` 顺利解出时间。
    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return encoder
    }
}

// MARK: - /v1/health

struct CloudHermesStatus: Codable, Equatable, Hashable {
    var gateway: Bool
    var cli: Bool
    var mode: String?
    var gatewayUrl: String?

    var modeTitle: String {
        switch mode {
        case "gateway": return "Hermes Gateway"
        case "cli": return "Hermes CLI"
        case "unavailable": return "Hermes 未就绪"
        default: return gateway ? "Hermes Gateway" : (cli ? "Hermes CLI" : "Hermes 未就绪")
        }
    }

    private enum CodingKeys: String, CodingKey { case gateway, cli, mode, gatewayUrl }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        gateway = (try? container.decodeIfPresent(Bool.self, forKey: .gateway)) ?? false
        cli = (try? container.decodeIfPresent(Bool.self, forKey: .cli)) ?? false
        mode = try? container.decodeIfPresent(String.self, forKey: .mode)
        gatewayUrl = try? container.decodeIfPresent(String.self, forKey: .gatewayUrl)
    }

    init(gateway: Bool = false, cli: Bool = false, mode: String? = nil, gatewayUrl: String? = nil) {
        self.gateway = gateway
        self.cli = cli
        self.mode = mode
        self.gatewayUrl = gatewayUrl
    }
}

struct CloudLimits: Codable, Equatable, Hashable {
    var rateLimitPerMinute: Int?
    var authFailLimit: Int?
    var authLockSeconds: Int?
    var maxBackupBytes: Int?

    private enum CodingKeys: String, CodingKey {
        case rateLimitPerMinute, authFailLimit, authLockSeconds, maxBackupBytes
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        rateLimitPerMinute = try? container.decodeIfPresent(Int.self, forKey: .rateLimitPerMinute)
        authFailLimit = try? container.decodeIfPresent(Int.self, forKey: .authFailLimit)
        authLockSeconds = try? container.decodeIfPresent(Int.self, forKey: .authLockSeconds)
        maxBackupBytes = try? container.decodeIfPresent(Int.self, forKey: .maxBackupBytes)
    }

    init(
        rateLimitPerMinute: Int? = nil,
        authFailLimit: Int? = nil,
        authLockSeconds: Int? = nil,
        maxBackupBytes: Int? = nil
    ) {
        self.rateLimitPerMinute = rateLimitPerMinute
        self.authFailLimit = authFailLimit
        self.authLockSeconds = authLockSeconds
        self.maxBackupBytes = maxBackupBytes
    }
}

struct CloudHealth: Codable, Equatable {
    var service: String
    var version: String
    var protocolVersion: Int?
    var serverTime: String?
    var uptimeSeconds: Int?
    var publicIp: String?
    var port: Int?
    var hermes: CloudHermesStatus?
    var limits: CloudLimits?

    /// 「Hermes Gateway · 已跑 2 小时 13 分」
    var summaryLine: String {
        var pieces: [String] = []
        if let hermes { pieces.append(hermes.modeTitle) }
        if let uptimeSeconds { pieces.append("已跑 " + CloudHealth.durationText(uptimeSeconds)) }
        if pieces.isEmpty { pieces.append("版本 " + version) }
        return pieces.joined(separator: " · ")
    }

    static func durationText(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let days = total / 86_400
        let hours = (total % 86_400) / 3_600
        let minutes = (total % 3_600) / 60
        if days > 0 { return "\(days) 天 \(hours) 小时" }
        if hours > 0 { return "\(hours) 小时 \(minutes) 分" }
        return "\(minutes) 分钟"
    }

    private enum CodingKeys: String, CodingKey {
        case service, version, protocolVersion, serverTime, uptimeSeconds
        case publicIp, port, hermes, limits
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        service = (try? container.decodeIfPresent(String.self, forKey: .service)) ?? ""
        version = (try? container.decodeIfPresent(String.self, forKey: .version)) ?? ""
        protocolVersion = try? container.decodeIfPresent(Int.self, forKey: .protocolVersion)
        serverTime = try? container.decodeIfPresent(String.self, forKey: .serverTime)
        uptimeSeconds = try? container.decodeIfPresent(Int.self, forKey: .uptimeSeconds)
        publicIp = try? container.decodeIfPresent(String.self, forKey: .publicIp)
        port = try? container.decodeIfPresent(Int.self, forKey: .port)
        hermes = try? container.decodeIfPresent(CloudHermesStatus.self, forKey: .hermes)
        limits = try? container.decodeIfPresent(CloudLimits.self, forKey: .limits)
    }

    init(
        service: String = "gamemate-hermes-bridge",
        version: String = "",
        protocolVersion: Int? = nil,
        serverTime: String? = nil,
        uptimeSeconds: Int? = nil,
        publicIp: String? = nil,
        port: Int? = nil,
        hermes: CloudHermesStatus? = nil,
        limits: CloudLimits? = nil
    ) {
        self.service = service
        self.version = version
        self.protocolVersion = protocolVersion
        self.serverTime = serverTime
        self.uptimeSeconds = uptimeSeconds
        self.publicIp = publicIp
        self.port = port
        self.hermes = hermes
        self.limits = limits
    }
}

/// `/v1/health` 的测量结果：不只是「通了」，还带上这一趟的往返延迟。
struct CloudHealthProbe: Equatable {
    var health: CloudHealth
    var latencyMilliseconds: Int

    var latencyText: String {
        latencyMilliseconds < 0 ? "—" : "\(latencyMilliseconds) ms"
    }

    var statusTitle: String {
        if latencyMilliseconds < 200 { return "连接正常" }
        if latencyMilliseconds < 800 { return "连接一般" }
        return "连接偏慢"
    }
}

// MARK: - /v1/chat

struct CloudChatMessage: Codable, Equatable, Hashable {
    var role: String
    var content: String

    init(role: String = "user", content: String) {
        self.role = role
        self.content = content
    }

    static func user(_ content: String) -> CloudChatMessage {
        CloudChatMessage(role: "user", content: content)
    }

    static func system(_ content: String) -> CloudChatMessage {
        CloudChatMessage(role: "system", content: content)
    }
}

struct CloudChatReply: Codable, Equatable {
    var text: String
    var servedAt: String?

    private enum CodingKeys: String, CodingKey { case text, servedAt }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        text = (try? container.decodeIfPresent(String.self, forKey: .text)) ?? ""
        servedAt = try? container.decodeIfPresent(String.self, forKey: .servedAt)
    }

    init(text: String, servedAt: String? = nil) {
        self.text = text
        self.servedAt = servedAt
    }
}

// MARK: - /v1/tasks

enum CloudTaskStatus: String, Codable, CaseIterable, Hashable {
    case queued
    case running
    case succeeded
    case failed
    case cancelled

    var title: String {
        switch self {
        case .queued: return "排队中"
        case .running: return "云端执行中"
        case .succeeded: return "云端已完成"
        case .failed: return "没跑完"
        case .cancelled: return "已取消"
        }
    }

    var isTerminal: Bool { self == .succeeded || self == .failed || self == .cancelled }
    var isActive: Bool { !isTerminal }

    /// 对应到本地深度任务的状态，好让既有报告卡 / 历史页原样复用
    var deepTaskStatus: DeepTaskStatus {
        switch self {
        case .queued, .running: return .running
        case .succeeded: return .completed
        case .failed: return .failed
        case .cancelled: return .canceled
        }
    }
}

/// 云端重任务的一次快照。字段名与 `bridge_server.py` 的落盘 JSON 一一对应。
struct CloudTaskSnapshot: Identifiable, Codable, Equatable {
    var id: String
    var goal: String
    var status: CloudTaskStatus
    var progress: Double
    var stepText: String?
    var createdAt: String
    var updatedAt: String
    var finishedAt: String?
    var errorNote: String?
    /// 直接解成既有的 `DeepTaskReportPayload`，这样 `DeepTaskReportCardView` 不用改一行
    var report: DeepTaskReportPayload?
    var markdown: String?
    var html: String?

    var createdAtDate: Date? { CloudCoding.date(from: createdAt) }
    var updatedAtDate: Date? { CloudCoding.date(from: updatedAt) }

    /// 0...1 的进度，界面上的进度条直接用
    var clampedProgress: Double { min(max(progress, 0), 1) }

    var progressText: String {
        let percent = Int((clampedProgress * 100).rounded())
        let step = (stepText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if step.isEmpty { return "\(status.title) · \(percent)%" }
        return "\(status.title) · \(percent)% · \(step)"
    }

    private enum CodingKeys: String, CodingKey {
        case id, goal, status, progress, stepText, createdAt, updatedAt
        case finishedAt, errorNote, report, markdown, html
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decodeIfPresent(String.self, forKey: .id)) ?? ""
        goal = (try? container.decodeIfPresent(String.self, forKey: .goal)) ?? ""
        let rawStatus = (try? container.decodeIfPresent(String.self, forKey: .status)) ?? ""
        status = CloudTaskStatus(rawValue: rawStatus) ?? .failed
        progress = (try? container.decodeIfPresent(Double.self, forKey: .progress)) ?? 0
        stepText = try? container.decodeIfPresent(String.self, forKey: .stepText)
        createdAt = (try? container.decodeIfPresent(String.self, forKey: .createdAt)) ?? ""
        updatedAt = (try? container.decodeIfPresent(String.self, forKey: .updatedAt)) ?? createdAt
        finishedAt = try? container.decodeIfPresent(String.self, forKey: .finishedAt)
        errorNote = try? container.decodeIfPresent(String.self, forKey: .errorNote)
        report = try? container.decodeIfPresent(DeepTaskReportPayload.self, forKey: .report)
        markdown = try? container.decodeIfPresent(String.self, forKey: .markdown)
        html = try? container.decodeIfPresent(String.self, forKey: .html)
    }

    init(
        id: String,
        goal: String,
        status: CloudTaskStatus,
        progress: Double = 0,
        stepText: String? = nil,
        createdAt: String = CloudCoding.string(from: Date()),
        updatedAt: String? = nil,
        finishedAt: String? = nil,
        errorNote: String? = nil,
        report: DeepTaskReportPayload? = nil,
        markdown: String? = nil,
        html: String? = nil
    ) {
        self.id = id
        self.goal = goal
        self.status = status
        self.progress = progress
        self.stepText = stepText
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.finishedAt = finishedAt
        self.errorNote = errorNote
        self.report = report
        self.markdown = markdown
        self.html = html
    }

    /// 转成既有的 `DeepTaskRecord`：单步计划 + 云端报告载荷，
    /// 于是 `DeepTaskReportCardView` / `DeepTaskReportWebView` / 历史页全都能直接复用。
    func makeDeepTaskRecord(htmlRelativePath: String? = nil, now: Date = Date()) -> DeepTaskRecord {
        let stepStatus: DeepTaskStepStatus
        switch status {
        case .succeeded: stepStatus = .done
        case .failed: stepStatus = .skipped
        case .cancelled: stepStatus = .skipped
        case .queued, .running: stepStatus = .pending
        }
        let step = DeepTaskStep(
            id: "cloud-step-1",
            title: "云端调研",
            query: goal,
            toolHint: .webSearch,
            expectedOutput: "",
            dependsOn: [],
            status: stepStatus,
            retryCount: 0,
            errorNote: errorNote
        )
        let summary = (stepText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let plan = DeepTaskPlan(summary: summary.isEmpty ? goal : summary, steps: [step])
        return DeepTaskRecord(
            id: Self.localRecordID(for: id),
            goal: goal,
            status: status.deepTaskStatus,
            plan: plan,
            stepResults: [:],
            userGuidance: [],
            report: report,
            htmlRelativePath: htmlRelativePath,
            verification: nil,
            createdAt: createdAtDate ?? now,
            updatedAt: updatedAtDate ?? now,
            budget: .standard,
            errorNote: errorNote
        )
    }

    /// 云端 id 前面加个前缀，避免和本地深度任务的 id 撞车
    static func localRecordID(for cloudID: String) -> String {
        "cloud-" + cloudID
    }
}

struct CloudTaskListPage: Codable, Equatable {
    var tasks: [CloudTaskSnapshot]

    private enum CodingKeys: String, CodingKey { case tasks }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tasks = (try? container.decodeIfPresent([CloudTaskSnapshot].self, forKey: .tasks)) ?? []
    }

    init(tasks: [CloudTaskSnapshot]) { self.tasks = tasks }
}

// MARK: - /v1/briefings

/// 云端简报。`generatedAt` 是 ISO 字符串，落进本地收件箱前会转成 `Date`。
struct CloudBriefing: Identifiable, Codable, Equatable {
    var id: String
    var topicTitle: String
    var generatedAt: String
    var summaryLine: String
    var markdownBody: String
    var sources: [ChatSourceLink]

    var generatedAtDate: Date { CloudCoding.date(from: generatedAt) ?? Date() }

    /// 同一个主题标题永远落到同一个本地 `topicId`，
    /// 于是 `BriefingInboxStore.hasItem(topicId:dayKey:)` 的「同主题同一天只留一份」自然成立。
    var localTopicID: UUID { Self.topicID(for: topicTitle) }

    /// 同一个云端 id 永远落到同一个本地 `BriefingItem.id`，重复同步不会插出第二条。
    var localItemID: UUID { Self.stableUUID(seed: "gamemate.cloud.briefing.item:" + id) }

    func asBriefingItem(topicID: UUID? = nil) -> BriefingItem {
        BriefingItem(
            id: localItemID,
            topicId: topicID ?? localTopicID,
            topicTitle: topicTitle,
            generatedAt: generatedAtDate,
            dayKey: BriefingRules.dayKey(generatedAtDate),
            summaryLine: summaryLine,
            markdownBody: markdownBody,
            sources: sources,
            isRead: false,
            savedToKnowledgeBase: false
        )
    }

    static func topicID(for title: String) -> UUID {
        stableUUID(seed: "gamemate.cloud.briefing.topic:" + title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    /// 从任意字符串稳定推出一个 UUID（SHA-256 前 16 字节，按 v5 的位规则打标）。
    /// 不用 `hashValue`：那个每次进程启动都变，幂等就废了。
    static func stableUUID(seed: String) -> UUID {
        let digest = SHA256.hash(data: Data(seed.utf8))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    private enum CodingKeys: String, CodingKey {
        case id, topicTitle, generatedAt, summaryLine, markdownBody, sources
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        topicTitle = (try? container.decodeIfPresent(String.self, forKey: .topicTitle)) ?? "云端简报"
        generatedAt = (try? container.decodeIfPresent(String.self, forKey: .generatedAt))
            ?? CloudCoding.string(from: Date())
        summaryLine = (try? container.decodeIfPresent(String.self, forKey: .summaryLine)) ?? ""
        markdownBody = (try? container.decodeIfPresent(String.self, forKey: .markdownBody)) ?? ""
        sources = (try? container.decodeIfPresent([ChatSourceLink].self, forKey: .sources)) ?? []
    }

    init(
        id: String,
        topicTitle: String,
        generatedAt: String,
        summaryLine: String = "",
        markdownBody: String = "",
        sources: [ChatSourceLink] = []
    ) {
        self.id = id
        self.topicTitle = topicTitle
        self.generatedAt = generatedAt
        self.summaryLine = summaryLine
        self.markdownBody = markdownBody
        self.sources = sources
    }
}

struct CloudBriefingPage: Codable, Equatable {
    var serverTime: String?
    var since: String?
    var items: [CloudBriefing]

    private enum CodingKeys: String, CodingKey { case serverTime, since, items }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        serverTime = try? container.decodeIfPresent(String.self, forKey: .serverTime)
        since = try? container.decodeIfPresent(String.self, forKey: .since)
        items = (try? container.decodeIfPresent([CloudBriefing].self, forKey: .items)) ?? []
    }

    init(serverTime: String? = nil, since: String? = nil, items: [CloudBriefing] = []) {
        self.serverTime = serverTime
        self.since = since
        self.items = items
    }
}

// MARK: - /v1/backup

struct CloudBackupReceipt: Codable, Equatable {
    var stored: Bool
    var sha256: String
    var size: Int
    var updatedAt: String?
    var version: Int?

    private enum CodingKeys: String, CodingKey { case stored, sha256, size, updatedAt, version }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        stored = (try? container.decodeIfPresent(Bool.self, forKey: .stored)) ?? false
        sha256 = (try? container.decodeIfPresent(String.self, forKey: .sha256)) ?? ""
        size = (try? container.decodeIfPresent(Int.self, forKey: .size)) ?? 0
        updatedAt = try? container.decodeIfPresent(String.self, forKey: .updatedAt)
        version = try? container.decodeIfPresent(Int.self, forKey: .version)
    }

    init(stored: Bool, sha256: String, size: Int, updatedAt: String? = nil, version: Int? = nil) {
        self.stored = stored
        self.sha256 = sha256
        self.size = size
        self.updatedAt = updatedAt
        self.version = version
    }
}

/// `GET /v1/backup/latest` 的响应：服务端存的原始载荷 + 传输层校验和。
///
/// 两级完整性：
/// 1. `sha256` / `size` 是服务端对**落盘字节**算的传输校验和（上传时客户端会自己核一遍）；
/// 2. `payload.digest` 是 App 在生成备份时对内容算的摘要，下载后重算比对，
///    即使中间某个代理改了字节也能立刻发现。
struct CloudBackupEnvelope: Codable, Equatable {
    var sha256: String
    var size: Int
    var updatedAt: String?
    var payload: CloudBackupPayload

    var updatedAtDate: Date? { CloudCoding.date(from: updatedAt) }

    private enum CodingKeys: String, CodingKey { case sha256, size, updatedAt, payload }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sha256 = (try? container.decodeIfPresent(String.self, forKey: .sha256)) ?? ""
        size = (try? container.decodeIfPresent(Int.self, forKey: .size)) ?? 0
        updatedAt = try? container.decodeIfPresent(String.self, forKey: .updatedAt)
        payload = try container.decode(CloudBackupPayload.self, forKey: .payload)
    }

    init(sha256: String, size: Int, updatedAt: String? = nil, payload: CloudBackupPayload) {
        self.sha256 = sha256
        self.size = size
        self.updatedAt = updatedAt
        self.payload = payload
    }
}

// MARK: - 错误

/// 云端引擎的所有失败都会被翻成这里的某一种。
/// 界面上永远只说人话（`userFacingMessage`），不泄露 Token 原文、不直出状态码。
enum CloudBridgeError: Error, Equatable {
    /// 还没配对 / 凭据丢了
    case notConfigured
    /// TLS 握手阶段证书指纹或 host 对不上（Pinning 直接拒绝）
    case certificateMismatch
    /// 401：Token 不对
    case unauthorized
    /// 429 rate_limited
    case rateLimited(retryAfter: Int?)
    /// 429 ip_locked：连续鉴权失败被锁
    case locked(retryAfter: Int?)
    /// 413：备份体超过 10MB
    case payloadTooLarge
    /// 5xx / 502 / 503
    case serverUnavailable
    /// 其它 4xx
    case requestRejected(status: Int)
    /// 超时
    case timeout
    /// 没网 / 连接断了
    case offline
    /// 用户主动取消
    case cancelled
    /// 回包看不懂
    case malformedReply

    /// 一句人话 + 一个对得上的动作（接入既有 `UserFacingCopy` 的口径）
    var userFacingMessage: UserFacingMessage {
        UserFacingCopy.cloud(self)
    }
}

extension UserFacingCopy {
    /// 云端引擎专用的错误文案：接入全站唯一的对外文案出口。
    static func cloud(_ error: CloudBridgeError) -> UserFacingMessage {
        switch error {
        case .notConfigured:
            return UserFacingMessage(
                text: "这台设备的云端引擎还没配对，先粘贴配置串。",
                recovery: .configureKey
            )
        case .certificateMismatch:
            return UserFacingMessage(
                text: "服务器证书和配对时的指纹对不上，连接已经断开。",
                recovery: .configureKey
            )
        case .unauthorized:
            return UserFacingMessage(
                text: "云端凭据过期了，重新粘贴一次配置串。",
                recovery: .configureKey
            )
        case .rateLimited:
            return UserFacingMessage(
                text: "云端这会儿有点忙，缓一分钟再试。",
                recovery: .wait
            )
        case .locked:
            return UserFacingMessage(
                text: "连续验证失败太多次，云端暂时锁了这个地址，等几分钟再试。",
                recovery: .wait
            )
        case .payloadTooLarge:
            return UserFacingMessage(
                text: "备份内容超过 10MB 上限，先精简一下再传。",
                recovery: .none
            )
        case .serverUnavailable:
            return UserFacingMessage(
                text: "云端服务器这会儿不太稳，等一会儿再试。",
                recovery: .wait
            )
        case .requestRejected:
            return UserFacingMessage(
                text: "云端没接住这次请求，换个时间再试。",
                recovery: .wait
            )
        case .timeout:
            return UserFacingMessage(
                text: "云端想得有点久，我这边先停下了。",
                recovery: .retry
            )
        case .offline:
            return UserFacingMessage(
                text: "现在连不上云端，本地能力照常可用。",
                recovery: .retry
            )
        case .cancelled:
            return UserFacingMessage(text: "这次先停下了。", recovery: .none)
        case .malformedReply:
            return UserFacingMessage(
                text: "云端回的内容我看不懂，再试一次？",
                recovery: .retry
            )
        }
    }
}