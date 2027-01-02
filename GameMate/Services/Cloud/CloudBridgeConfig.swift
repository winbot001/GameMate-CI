import Foundation
import Observation

// MARK: - 凭据（只进 Keychain）

/// 云端凭据：这两项**永远不落明文 JSON / UserDefaults**，只存现有 `KeychainStore`。
struct CloudBridgeCredentials: Equatable, Hashable {
    /// `gamemate-cloud://pair?...` 里的 Bearer Token
    var bearerToken: String
    /// 归一化后的 64 位小写 hex 证书指纹
    var certificateSHA256: String

    var isEmpty: Bool { bearerToken.isEmpty || certificateSHA256.isEmpty }
}

/// 凭据仓库抽象。
///
/// 生产实现走现有 `KeychainStore`；单测注入内存实现，
/// 这样 `CloudBridgeConfigTests` 永远不会污染真实钥匙串。
protocol CloudCredentialStoring: AnyObject {
    @discardableResult
    func save(_ credentials: CloudBridgeCredentials) -> Bool
    func load() -> CloudBridgeCredentials?
    /// 幂等：本来就没有凭据时也返回 true
    @discardableResult
    func clear() -> Bool
}

/// 复用现有 `KeychainStore` 的生产实现。
final class KeychainCloudCredentialStore: CloudCredentialStoring {
    /// 两个 key 都挂在既有 `KeychainStore` 的 service（`com.example.gamemate`）下
    static let bearerTokenKey = "cloud.bearerToken"
    static let certificateSHA256Key = "cloud.certSHA256"

    @discardableResult
    func save(_ credentials: CloudBridgeCredentials) -> Bool {
        let token = credentials.bearerToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let fingerprint = CloudPairingParser.normalizeFingerprint(credentials.certificateSHA256),
              !token.isEmpty else {
            return false
        }
        let tokenSaved = KeychainStore.save(token, for: Self.bearerTokenKey)
        let fingerprintSaved = KeychainStore.save(fingerprint, for: Self.certificateSHA256Key)
        if tokenSaved, fingerprintSaved { return true }
        // 半成功（只写进去一项）会把状态弄脏：整体回滚
        KeychainStore.delete(Self.bearerTokenKey)
        KeychainStore.delete(Self.certificateSHA256Key)
        return false
    }

    func load() -> CloudBridgeCredentials? {
        guard let token = KeychainStore.read(Self.bearerTokenKey),
              let rawFingerprint = KeychainStore.read(Self.certificateSHA256Key),
              let fingerprint = CloudPairingParser.normalizeFingerprint(rawFingerprint),
              !token.isEmpty else {
            return nil
        }
        return CloudBridgeCredentials(bearerToken: token, certificateSHA256: fingerprint)
    }

    @discardableResult
    func clear() -> Bool {
        KeychainStore.delete(Self.bearerTokenKey)
        KeychainStore.delete(Self.certificateSHA256Key)
        return true
    }
}

/// 内存实现：单测与预览专用。
final class InMemoryCloudCredentialStore: CloudCredentialStoring {
    private(set) var credentials: CloudBridgeCredentials?
    /// 记录 `save` 被调用了几次，方便断言「重新配对会覆盖旧凭据」
    private(set) var saveCount = 0
    private(set) var clearCount = 0

    init(credentials: CloudBridgeCredentials? = nil) {
        self.credentials = credentials
    }

    @discardableResult
    func save(_ credentials: CloudBridgeCredentials) -> Bool {
        saveCount += 1
        let token = credentials.bearerToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let fingerprint = CloudPairingParser.normalizeFingerprint(credentials.certificateSHA256),
              !token.isEmpty else {
            return false
        }
        self.credentials = CloudBridgeCredentials(bearerToken: token, certificateSHA256: fingerprint)
        return true
    }

    func load() -> CloudBridgeCredentials? { credentials }

    @discardableResult
    func clear() -> Bool {
        clearCount += 1
        credentials = nil
        return true
    }
}

// MARK: - 端点

/// 一次请求要用的全部连接信息（Token 在里面，所以只活在内存里，不落盘）。
struct CloudBridgeEndpoint: Equatable {
    var host: String
    var port: Int
    var bearerToken: String
    var certificateSHA256: String

    var baseURL: URL? {
        guard !host.isEmpty, (1...65535).contains(port) else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.port = port
        return components.url
    }

    var displayText: String { "\(host):\(port)" }
}

// MARK: - 配置

/// 云端引擎的本地配置。
///
/// 分工很明确：
/// * **非敏感元数据**（是否启用、地址、端口、两个开关、三个时间戳）
///   落 `Application Support/cloud_bridge.json`；
/// * **敏感字段**（`bearerToken` / `certSHA256`）只进 `KeychainStore`，
///   通过 `saveCredentials / loadCredentials / clearCredentials` 统一进出。
///
/// 逐字段 `decodeIfPresent`：以后加字段不会让旧文件整份读不出来。
@MainActor
@Observable
final class CloudBridgeConfig {
    static let shared = CloudBridgeConfig()

    /// 落盘文件名（相对 `Application Support/`）
    static let fileName = "cloud_bridge.json"
    static let currentVersion = 1
    static let defaultPort = 8443

    // MARK: 状态

    /// 用户是否完成过配对
    private(set) var enabled: Bool = false
    /// 公网 IP / 域名（小写）
    private(set) var host: String = ""
    private(set) var port: Int = CloudBridgeConfig.defaultPort
    /// 深度任务默认走云端
    private(set) var preferCloudForDeepTasks: Bool = false
    /// 全屏对话顶栏的「本地 / 云端」胶囊选的是云端
    private(set) var preferCloudForChat: Bool = false
    /// 回前台自动同步云端简报
    private(set) var autoSyncBriefings: Bool = true
    private(set) var lastConnectedAt: Date?
    private(set) var lastBackupAt: Date?
    /// 上次成功同步云端简报的时间（`/v1/briefings?since=` 的分界点）
    private(set) var lastBriefingSyncedAt: Date?

    /// 内存里的凭据副本；真相在 Keychain，读失败就是 nil
    private(set) var credentials: CloudBridgeCredentials?

    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private let credentialStore: CloudCredentialStoring
    @ObservationIgnored private let calendar: Calendar
    /// 连续写入时不要每次都重建 encoder（`outputFormatting` 每次构造都挺贵）
    @ObservationIgnored private let encoder: JSONEncoder

    // MARK: 初始化

    /// 单测注入临时文件 + 内存凭据仓库，绝不碰真实 Application Support 与钥匙串。
    init(
        fileURL: URL? = nil,
        credentialStore: CloudCredentialStoring = KeychainCloudCredentialStore(),
        calendar: Calendar = .current
    ) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.fileURL = fileURL ?? base.appendingPathComponent(Self.fileName)
        self.credentialStore = credentialStore
        self.calendar = calendar
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder
        load()
    }

    // MARK: - 派生状态

    /// 只有「已配对 + 地址端口齐全 + 凭据在 Keychain 里」才允许出现云端入口。
    /// 未配对时全站零云端噪音，就是靠这一条。
    var isReady: Bool {
        enabled && !host.isEmpty && (1...65535).contains(port) && credentials != nil
    }

    /// 配对了但凭据丢了（比如用户清了钥匙串）：界面要提示重新配对，而不是假装能用。
    var isMissingCredentials: Bool { enabled && credentials == nil }

    var endpoint: CloudBridgeEndpoint? {
        guard isReady, let current = credentials else { return nil }
        return CloudBridgeEndpoint(
            host: host,
            port: port,
            bearerToken: current.bearerToken,
            certificateSHA256: current.certificateSHA256
        )
    }

    /// 「1.2.3.4:8443」
    var endpointText: String { host.isEmpty ? "未配对" : "\(host):\(port)" }

    var shortFingerprint: String {
        guard let credentials else { return "" }
        return String(credentials.certificateSHA256.prefix(8)) + "…"
            + String(credentials.certificateSHA256.suffix(8))
    }

    // MARK: - 配对 / 断开

    /// 落一条配对结果。任一环节失败都整体回滚，不留半配对状态。
    @discardableResult
    func apply(_ pairing: CloudPairing) -> Bool {
        guard let normalizedHost = CloudPairingParser.normalizeHost(pairing.host),
              (1...65535).contains(pairing.port),
              pairing.token.count >= CloudPairingParser.minimumTokenLength,
              let fingerprint = CloudPairingParser.normalizeFingerprint(pairing.certificateSHA256) else {
            return false
        }
        let next = CloudBridgeCredentials(bearerToken: pairing.token, certificateSHA256: fingerprint)
        guard saveCredentials(next) else { return false }

        enabled = true
        host = normalizedHost
        port = pairing.port
        save()
        return true
    }

    /// 断开并清除凭据（幂等：重复点不会出错）。
    func disconnect() {
        _ = clearCredentials()
        enabled = false
        host = ""
        port = Self.defaultPort
        lastConnectedAt = nil
        save()
    }

    // MARK: - 凭据（统一出口）

    /// 保存凭据；失败返回 false（界面据此说「存不进去」而不是假装成功）。
    @discardableResult
    func saveCredentials(_ credentials: CloudBridgeCredentials) -> Bool {
        guard credentialStore.save(credentials) else { return false }
        self.credentials = credentialStore.load() ?? credentials
        return true
    }

    func loadCredentials() -> CloudBridgeCredentials? {
        let loaded = credentialStore.load()
        credentials = loaded
        return loaded
    }

    /// 清凭据：本来就空也算成功。
    @discardableResult
    func clearCredentials() -> Bool {
        let result = credentialStore.clear()
        credentials = nil
        return result
    }

    // MARK: - 开关 / 时间戳

    func setPreferCloudForDeepTasks(_ value: Bool) {
        guard preferCloudForDeepTasks != value else { return }
        preferCloudForDeepTasks = value
        save()
    }

    func setPreferCloudForChat(_ value: Bool) {
        guard preferCloudForChat != value else { return }
        preferCloudForChat = value
        save()
    }

    func setAutoSyncBriefings(_ value: Bool) {
        guard autoSyncBriefings != value else { return }
        autoSyncBriefings = value
        save()
    }

    func markConnected(at date: Date = Date()) {
        lastConnectedAt = date
        save()
    }

    func markBackup(at date: Date = Date()) {
        lastBackupAt = date
        save()
    }

    func markBriefingSynced(at date: Date = Date()) {
        lastBriefingSyncedAt = date
        save()
    }

    /// 测试连接成功时顺手把 `lastConnectedAt` 记上，设置页那一行就有内容了
    func noteConnectionSucceeded(at date: Date = Date()) {
        markConnected(at: date)
    }

    // MARK: - 落盘

    /// 文件信封。每个字段都是可选：旧文件缺字段也能读，新版本加了字段旧版本也不炸。
    private struct Snapshot: Codable {
        var version: Int?
        var enabled: Bool?
        var host: String?
        var port: Int?
        var preferCloudForDeepTasks: Bool?
        var preferCloudForChat: Bool?
        var autoSyncBriefings: Bool?
        var lastConnectedAt: Date?
        var lastBackupAt: Date?
        var lastBriefingSyncedAt: Date?

        private enum CodingKeys: String, CodingKey {
            case version, enabled, host, port
            case preferCloudForDeepTasks, preferCloudForChat, autoSyncBriefings
            case lastConnectedAt, lastBackupAt, lastBriefingSyncedAt
        }

        init(
            version: Int?,
            enabled: Bool?,
            host: String?,
            port: Int?,
            preferCloudForDeepTasks: Bool?,
            preferCloudForChat: Bool?,
            autoSyncBriefings: Bool?,
            lastConnectedAt: Date?,
            lastBackupAt: Date?,
            lastBriefingSyncedAt: Date?
        ) {
            self.version = version
            self.enabled = enabled
            self.host = host
            self.port = port
            self.preferCloudForDeepTasks = preferCloudForDeepTasks
            self.preferCloudForChat = preferCloudForChat
            self.autoSyncBriefings = autoSyncBriefings
            self.lastConnectedAt = lastConnectedAt
            self.lastBackupAt = lastBackupAt
            self.lastBriefingSyncedAt = lastBriefingSyncedAt
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = try container.decodeIfPresent(Int.self, forKey: .version)
            enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled)
            host = try container.decodeIfPresent(String.self, forKey: .host)
            port = try container.decodeIfPresent(Int.self, forKey: .port)
            preferCloudForDeepTasks = try container.decodeIfPresent(Bool.self, forKey: .preferCloudForDeepTasks)
            preferCloudForChat = try container.decodeIfPresent(Bool.self, forKey: .preferCloudForChat)
            autoSyncBriefings = try container.decodeIfPresent(Bool.self, forKey: .autoSyncBriefings)
            lastConnectedAt = try container.decodeIfPresent(Date.self, forKey: .lastConnectedAt)
            lastBackupAt = try container.decodeIfPresent(Date.self, forKey: .lastBackupAt)
            lastBriefingSyncedAt = try container.decodeIfPresent(Date.self, forKey: .lastBriefingSyncedAt)
        }
    }

    private func load() {
        // 凭据永远从 Keychain 取真相，不从 JSON 里读（JSON 里根本没有）
        credentials = credentialStore.load()

        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(Snapshot.self, from: data) else {
            AppLog.error("云端引擎配置读取失败，已忽略旧文件")
            return
        }

        enabled = snapshot.enabled ?? false
        let storedHost = CloudPairingParser.normalizeHost(snapshot.host ?? "") ?? ""
        host = storedHost
        let storedPort = snapshot.port ?? Self.defaultPort
        port = (1...65535).contains(storedPort) ? storedPort : Self.defaultPort
        preferCloudForDeepTasks = snapshot.preferCloudForDeepTasks ?? false
        preferCloudForChat = snapshot.preferCloudForChat ?? false
        autoSyncBriefings = snapshot.autoSyncBriefings ?? true
        lastConnectedAt = snapshot.lastConnectedAt
        lastBackupAt = snapshot.lastBackupAt
        lastBriefingSyncedAt = snapshot.lastBriefingSyncedAt

        // 地址不完整时不能让「已启用」这个标记单独成立
        if host.isEmpty { enabled = false }
    }

    private func save() {
        let snapshot = Snapshot(
            version: Self.currentVersion,
            enabled: enabled,
            host: host,
            port: port,
            preferCloudForDeepTasks: preferCloudForDeepTasks,
            preferCloudForChat: preferCloudForChat,
            autoSyncBriefings: autoSyncBriefings,
            lastConnectedAt: lastConnectedAt,
            lastBackupAt: lastBackupAt,
            lastBriefingSyncedAt: lastBriefingSyncedAt
        )
        do {
            let data = try encoder.encode(snapshot)
            try data.write(to: fileURL, options: .atomic)
            // 落盘后收紧权限：这份文件虽然不含凭据，但也不该给别的进程看
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: fileURL.path
            )
        } catch {
            AppLog.error("云端引擎配置保存失败：\(error.localizedDescription)")
        }
    }
}