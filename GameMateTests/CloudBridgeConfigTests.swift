import XCTest
@testable import GameMate

/// 云端配置：Keychain 分离、JSON `decodeIfPresent` 兼容、清除凭据幂等。
///
/// 每个用例都用临时文件 + 内存凭据仓库，绝不碰真实 `Application Support` 与钥匙串。
@MainActor
final class CloudBridgeConfigTests: XCTestCase {

    private let token = "a1b2c3d4e5f60718293a4b5c6d7e8f90" + "00112233445566778899aabbccddeeff"
    private let fingerprint = "4ef7e8a45721b609c7b4a04991e16ed333488e3ddec4772308fa5332e149690d"
    private let host = "203.0.113.10"

    private var temporaryURLs: [URL] = []

    override func tearDown() {
        for url in temporaryURLs {
            try? FileManager.default.removeItem(at: url)
        }
        temporaryURLs.removeAll()
        super.tearDown()
    }

    private func temporaryFile() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("cloud_bridge_\(UUID().uuidString).json")
        temporaryURLs.append(url)
        return url
    }

    private func makePairing(port: Int = 8443, token: String? = nil) -> CloudPairing {
        CloudPairing(
            host: host,
            port: port,
            token: token ?? self.token,
            certificateSHA256: fingerprint
        )
    }

    private func makeConfig(
        fileURL: URL? = nil,
        store: InMemoryCloudCredentialStore = InMemoryCloudCredentialStore()
    ) -> (CloudBridgeConfig, URL, InMemoryCloudCredentialStore) {
        let url = fileURL ?? temporaryFile()
        return (CloudBridgeConfig(fileURL: url, credentialStore: store), url, store)
    }

    // MARK: - 默认状态

    func testFreshConfigIsNotReady() {
        let (config, _, _) = makeConfig()
        XCTAssertFalse(config.isReady)
        XCTAssertFalse(config.enabled)
        XCTAssertEqual(config.host, "")
        XCTAssertEqual(config.port, CloudBridgeConfig.defaultPort)
        XCTAssertEqual(config.endpointText, "未配对")
        XCTAssertNil(config.endpoint)
        XCTAssertFalse(config.isMissingCredentials)
    }

    func testDefaultsMatchProductDecisions() {
        let (config, _, _) = makeConfig()
        XCTAssertFalse(config.preferCloudForDeepTasks)
        XCTAssertFalse(config.preferCloudForChat)
        XCTAssertTrue(config.autoSyncBriefings, "简报同步默认开着，但没配对时不会发任何请求")
        XCTAssertEqual(CloudBridgeConfig.defaultPort, 8443)
    }

    // MARK: - 配对

    func testApplyPairingMakesConfigReady() {
        let (config, _, store) = makeConfig()
        XCTAssertTrue(config.apply(makePairing()))
        XCTAssertTrue(config.isReady)
        XCTAssertTrue(config.enabled)
        XCTAssertEqual(config.host, host)
        XCTAssertEqual(config.port, 8443)
        XCTAssertEqual(store.credentials?.bearerToken, token)
        XCTAssertEqual(store.credentials?.certificateSHA256, fingerprint)
        XCTAssertEqual(config.shortFingerprint, "4ef7e8a4…e149690d")
    }

    func testApplyPairingBuildsEndpoint() {
        let (config, _, _) = makeConfig()
        XCTAssertTrue(config.apply(makePairing(port: 9443)))
        XCTAssertEqual(config.endpoint?.baseURL?.absoluteString, "https://\(host):9443")
        XCTAssertEqual(config.endpoint?.displayText, "\(host):9443")
    }

    func testApplyRejectsInvalidPort() {
        let (config, _, store) = makeConfig()
        XCTAssertFalse(config.apply(makePairing(port: 0)))
        XCTAssertFalse(config.isReady)
        XCTAssertEqual(store.saveCount, 0)
    }

    func testApplyRejectsShortToken() {
        let (config, _, store) = makeConfig()
        XCTAssertFalse(config.apply(makePairing(token: "too-short")))
        XCTAssertFalse(config.isReady)
        XCTAssertEqual(store.saveCount, 0)
    }

    func testApplyRejectsMalformedFingerprint() {
        let (config, _, _) = makeConfig()
        let pairing = CloudPairing(host: host, port: 8443, token: token, certificateSHA256: "zzz")
        XCTAssertFalse(config.apply(pairing))
        XCTAssertFalse(config.isReady)
    }

    func testApplyIsIdempotent() {
        let (config, _, store) = makeConfig()
        XCTAssertTrue(config.apply(makePairing()))
        XCTAssertTrue(config.apply(makePairing()))
        XCTAssertTrue(config.isReady)
        XCTAssertEqual(store.saveCount, 2)
    }

    // MARK: - Keychain 分离

    func testCredentialsLiveOnlyInCredentialStore() throws {
        let (config, url, _) = makeConfig()
        XCTAssertTrue(config.apply(makePairing()))

        let raw = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(raw.contains(token), "Bearer Token 绝不能出现在明文 JSON 里")
        XCTAssertFalse(raw.contains(fingerprint), "证书指纹也只进钥匙串")
        XCTAssertTrue(raw.contains(host))
    }

    func testCredentialsReloadFromStore() {
        let url = temporaryFile()
        let store = InMemoryCloudCredentialStore()
        let (first, _, _) = makeConfig(fileURL: url, store: store)
        XCTAssertTrue(first.apply(makePairing()))

        let (second, _, _) = makeConfig(fileURL: url, store: store)
        XCTAssertTrue(second.isReady, "配置文件和钥匙串都在，重开 App 应当还是已配对")
        XCTAssertEqual(second.credentials?.bearerToken, token)
    }

    func testMissingCredentialsIsReportedNotHidden() {
        let url = temporaryFile()
        let store = InMemoryCloudCredentialStore()
        let (first, _, _) = makeConfig(fileURL: url, store: store)
        XCTAssertTrue(first.apply(makePairing()))

        // 模拟用户在系统设置里清了钥匙串
        let wiped = InMemoryCloudCredentialStore()
        let (second, _, _) = makeConfig(fileURL: url, store: wiped)
        XCTAssertFalse(second.isReady)
        XCTAssertTrue(second.isMissingCredentials)
        XCTAssertNil(second.endpoint)
    }

    func testSaveCredentialsRejectsBadFingerprint() {
        let (config, _, _) = makeConfig()
        let bad = CloudBridgeCredentials(bearerToken: token, certificateSHA256: "nope")
        XCTAssertFalse(config.saveCredentials(bad))
        XCTAssertNil(config.credentials)
    }

    func testClearCredentialsIsIdempotent() {
        let (config, _, store) = makeConfig()
        XCTAssertTrue(config.apply(makePairing()))
        XCTAssertTrue(config.clearCredentials())
        XCTAssertTrue(config.clearCredentials(), "第二次清空也必须算成功")
        XCTAssertNil(config.credentials)
        XCTAssertNil(store.credentials)
        XCTAssertEqual(store.clearCount, 2)
    }

    func testLoadCredentialsRefreshesFromStore() {
        let url = temporaryFile()
        let store = InMemoryCloudCredentialStore()
        store.save(CloudBridgeCredentials(bearerToken: token, certificateSHA256: fingerprint))
        let (config, _, _) = makeConfig(fileURL: url, store: store)
        // 只有凭据、没有地址，不算可用
        XCTAssertFalse(config.isReady)
        XCTAssertEqual(config.loadCredentials()?.bearerToken, token)

        // 仓库里的凭据被清掉之后，再 load 一次就该是 nil
        store.clear()
        XCTAssertNil(config.loadCredentials())
    }

    func testDisconnectClearsEverythingButKeepsLocalData() {
        let (config, url, store) = makeConfig()
        XCTAssertTrue(config.apply(makePairing()))
        config.markConnected(at: Date(timeIntervalSince1970: 1_700_000_000))

        config.disconnect()

        XCTAssertFalse(config.enabled)
        XCTAssertFalse(config.isReady)
        XCTAssertEqual(config.host, "")
        XCTAssertEqual(config.port, CloudBridgeConfig.defaultPort)
        XCTAssertNil(config.lastConnectedAt)
        XCTAssertNil(store.credentials)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    // MARK: - JSON 兼容

    func testPartialJSONUsesDefaultsForMissingFields() throws {
        let url = temporaryFile()
        let store = InMemoryCloudCredentialStore()
        store.save(CloudBridgeCredentials(bearerToken: token, certificateSHA256: fingerprint))
        try Data("{\"enabled\":true,\"host\":\"\(host)\"}".utf8).write(to: url)

        let (config, _, _) = makeConfig(fileURL: url, store: store)
        XCTAssertTrue(config.isReady)
        XCTAssertEqual(config.host, host)
        XCTAssertEqual(config.port, CloudBridgeConfig.defaultPort)
        XCTAssertFalse(config.preferCloudForDeepTasks)
        XCTAssertFalse(config.preferCloudForChat)
        XCTAssertTrue(config.autoSyncBriefings)
        XCTAssertNil(config.lastBackupAt)
    }

    func testUnknownJSONFieldsAreTolerated() throws {
        let url = temporaryFile()
        let json = """
        {"version":99,"enabled":true,"host":"\(host)","port":8443,"future":"whatever","nested":{"a":1}}
        """
        try Data(json.utf8).write(to: url)
        let (config, _, _) = makeConfig(fileURL: url)
        XCTAssertEqual(config.host, host)
        XCTAssertEqual(config.port, 8443)
    }

    func testCorruptJSONFallsBackToDefaults() throws {
        let url = temporaryFile()
        try Data("这不是 JSON".utf8).write(to: url)
        let (config, _, _) = makeConfig(fileURL: url)
        XCTAssertFalse(config.enabled)
        XCTAssertFalse(config.isReady)
    }

    func testEnabledWithoutHostIsDowngraded() throws {
        let url = temporaryFile()
        try Data("{\"enabled\":true}".utf8).write(to: url)
        let (config, _, _) = makeConfig(fileURL: url)
        XCTAssertFalse(config.enabled, "没有地址的「已启用」是脏状态，读的时候就该纠正")
    }

    func testOutOfRangePortFallsBackToDefault() throws {
        let url = temporaryFile()
        try Data("{\"enabled\":true,\"host\":\"\(host)\",\"port\":99999}".utf8).write(to: url)
        let (config, _, _) = makeConfig(fileURL: url)
        XCTAssertEqual(config.port, CloudBridgeConfig.defaultPort)
    }

    // MARK: - 持久化往返

    func testTogglesAndTimestampsSurviveReload() {
        let url = temporaryFile()
        let store = InMemoryCloudCredentialStore()
        let (first, _, _) = makeConfig(fileURL: url, store: store)
        XCTAssertTrue(first.apply(makePairing()))
        first.setPreferCloudForDeepTasks(true)
        first.setPreferCloudForChat(true)
        first.setAutoSyncBriefings(false)
        let connected = Date(timeIntervalSince1970: 1_700_000_000)
        let backedUp = Date(timeIntervalSince1970: 1_700_000_100)
        let synced = Date(timeIntervalSince1970: 1_700_000_200)
        first.markConnected(at: connected)
        first.markBackup(at: backedUp)
        first.markBriefingSynced(at: synced)

        let (second, _, _) = makeConfig(fileURL: url, store: store)
        XCTAssertTrue(second.preferCloudForDeepTasks)
        XCTAssertTrue(second.preferCloudForChat)
        XCTAssertFalse(second.autoSyncBriefings)
        XCTAssertEqual(second.lastConnectedAt, connected)
        XCTAssertEqual(second.lastBackupAt, backedUp)
        XCTAssertEqual(second.lastBriefingSyncedAt, synced)
    }

    func testSettingSameToggleValueDoesNotRewriteFile() {
        let (config, url, _) = makeConfig()
        XCTAssertTrue(config.apply(makePairing()))
        let before = try? Data(contentsOf: url)
        config.setPreferCloudForDeepTasks(false)
        let after = try? Data(contentsOf: url)
        XCTAssertEqual(before, after)
    }

    func testNoteConnectionSucceededUpdatesTimestamp() {
        let (config, _, _) = makeConfig()
        XCTAssertNil(config.lastConnectedAt)
        config.noteConnectionSucceeded()
        XCTAssertNotNil(config.lastConnectedAt)
    }
}