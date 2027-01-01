import Foundation
import Observation

/// 双引擎的两种模式。顶栏胶囊、深度任务面板共用这一个枚举。
enum CloudEngineMode: String, CaseIterable, Identifiable, Hashable {
    case local
    case cloud

    var id: String { rawValue }

    var title: String {
        switch self {
        case .local: return "本地"
        case .cloud: return "云端"
        }
    }

    var symbol: String {
        switch self {
        case .local: return "iphone"
        case .cloud: return "cloud"
        }
    }

    /// 云端这一档的补充说明（设置页、胶囊的无障碍文案用）
    var explainer: String {
        switch self {
        case .local: return "全部在本机跑，断网也能用"
        case .cloud: return "交给腾讯云 Hermes，关掉 App 也继续跑"
        }
    }

    var other: CloudEngineMode { self == .local ? .cloud : .local }
}

/// 云端重任务的本地轨迹：只记 id / 目标 / 状态，不存正文。
/// App 被杀掉再回来，靠它把「还没跑完的」重新接上。
struct CloudTaskTrack: Identifiable, Codable, Equatable {
    var id: String
    var goal: String
    /// `CloudTaskStatus.rawValue`
    var status: String
    var createdAt: Date
    var updatedAt: Date
    /// 成品报告是否已经落进本地 `DeepTaskStore`（幂等标记）
    var recordSaved: Bool

    var cloudStatus: CloudTaskStatus { CloudTaskStatus(rawValue: status) ?? .failed }
    var isTerminal: Bool { cloudStatus.isTerminal }

    init(
        id: String,
        goal: String,
        status: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        recordSaved: Bool = false
    ) {
        self.id = id
        self.goal = goal
        self.status = status
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.recordSaved = recordSaved
    }

    private enum CodingKeys: String, CodingKey {
        case id, goal, status, createdAt, updatedAt, recordSaved
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decodeIfPresent(String.self, forKey: .id)) ?? ""
        goal = (try? container.decodeIfPresent(String.self, forKey: .goal)) ?? ""
        status = (try? container.decodeIfPresent(String.self, forKey: .status)) ?? CloudTaskStatus.failed.rawValue
        createdAt = (try? container.decodeIfPresent(Date.self, forKey: .createdAt)) ?? Date()
        updatedAt = (try? container.decodeIfPresent(Date.self, forKey: .updatedAt)) ?? createdAt
        recordSaved = (try? container.decodeIfPresent(Bool.self, forKey: .recordSaved)) ?? false
        if id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            id = UUID().uuidString
        }
    }
}

/// 云端深度任务的门面。
///
/// 与本地 `DeepTaskCenter` 的边界很清楚：
/// * 本地引擎负责拆计划、多步并发调研、自检 —— 一行没动；
/// * 云端引擎只负责「提交 → 轮询 → 取成品」，成品落成一份标准 `DeepTaskRecord`，
///   于是报告卡 `DeepTaskReportCardView`、网页阅读器 `DeepTaskReportWebView`、
///   历史列表、导出全部原样复用。
///
/// 失败（超时 / 断网 / 证书不对）不会吞掉，而是把 `CloudBridgeError` 留给界面，
/// 由界面给一个「一键回退本地执行」。
@MainActor
@Observable
final class CloudDeepTaskCenter {
    static let shared = CloudDeepTaskCenter()

    static let fileName = "cloud_tasks.json"
    static let currentVersion = 1
    static let maxTracks = 40

    /// 当前正在看的云端任务
    private(set) var active: CloudTaskSnapshot?
    /// 所有提交过的云端任务轨迹（新的在前）
    private(set) var tracks: [CloudTaskTrack] = []
    /// 正在提交 / 拉取
    private(set) var isBusy = false
    /// 最近一次失败的一句人话
    private(set) var lastError: String?
    /// 最近一次失败的类型；界面据此决定要不要给「回退本地」
    private(set) var lastFailure: CloudBridgeError?
    /// 最近一次成功落盘的本地记录 id（界面可以据此直接打开报告）
    private(set) var lastCompletedRecordID: String?

    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private let store: DeepTaskStore
    @ObservationIgnored private let config: CloudBridgeConfig
    @ObservationIgnored private let clientFactory: (CloudBridgeEndpoint) -> CloudBridgeClient
    @ObservationIgnored private let encoder: JSONEncoder
    @ObservationIgnored private var pollTask: Task<Void, Never>?

    init(
        fileURL: URL? = nil,
        store: DeepTaskStore = .shared,
        config: CloudBridgeConfig? = nil,
        clientFactory: ((CloudBridgeEndpoint) -> CloudBridgeClient)? = nil
    ) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.fileURL = fileURL ?? base.appendingPathComponent(Self.fileName)
        self.store = store
        self.config = config ?? CloudBridgeConfig.shared
        self.clientFactory = clientFactory ?? { CloudBridgeClient(endpoint: $0) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder
        load()
    }

    // MARK: - 派生状态

    /// 云端能不能用：配对完成 + 凭据在
    var isAvailable: Bool { config.isReady }

    /// 还没跑完的云端任务（回前台要接着轮询的就是这些）
    var pendingTracks: [CloudTaskTrack] { tracks.filter { !$0.isTerminal } }

    var activeProgressText: String { active?.progressText ?? "" }

    var hasActiveTask: Bool { active != nil && (active?.status.isActive ?? false) }

    // MARK: - 提交 / 轮询 / 取消

    /// 提交一个云端重任务。成功后立即把轨迹落盘，App 随时可以关。
    @discardableResult
    func submit(goal: String) async -> Bool {
        let trimmed = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            lastError = "先写一句要调研什么"
            lastFailure = nil
            return false
        }
        guard let client = makeClient() else {
            lastError = CloudBridgeError.notConfigured.userFacingMessage.text
            lastFailure = .notConfigured
            return false
        }

        isBusy = true
        lastError = nil
        lastFailure = nil
        defer { isBusy = false }

        do {
            let snapshot = try await client.submitTask(goal: trimmed)
            adopt(snapshot)
            return true
        } catch {
            applyFailure(error)
            return false
        }
    }

    /// 拉一次当前任务的最新状态；成功则落成本地记录。
    func refreshActive() async {
        guard let id = active?.id, let client = makeClient() else { return }
        await refresh(id: id, client: client)
    }

    func refresh(id: String) async {
        guard let client = makeClient() else {
            lastFailure = .notConfigured
            lastError = CloudBridgeError.notConfigured.userFacingMessage.text
            return
        }
        await refresh(id: id, client: client)
    }

    /// 取消当前云端任务。取消是「请求服务器停」，不保证立刻停；
    /// 但本地状态会即时收回，界面不会卡在「执行中」。
    func cancelActive() async {
        guard let id = active?.id, let client = makeClient() else { return }
        do {
            let snapshot = try await client.cancelTask(id: id)
            adopt(snapshot)
        } catch {
            applyFailure(error)
        }
    }

    /// 回前台 / 启动时把没跑完的云端任务拉一遍。失败不打扰用户（静默降级）。
    func resumePending() async {
        let pending = pendingTracks
        guard !pending.isEmpty, let client = makeClient() else { return }
        for track in pending.prefix(6) {
            await refresh(id: track.id, client: client, silent: true)
        }
    }

    /// 每 3 秒拉一次，直到任务结束。视图 `.task` 里起、`.onDisappear` 里停。
    func startPolling(intervalSeconds: UInt64 = 3) {
        guard active?.status.isActive ?? false else { return }
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: intervalSeconds * 1_000_000_000)
                guard let self else { return }
                guard !Task.isCancelled else { return }
                if !(self.active?.status.isActive ?? false) { return }
                await self.refreshActive()
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    /// 用一份快照更新界面与轨迹（不落盘成品，落盘由 `materialize` 负责）
    func adopt(_ snapshot: CloudTaskSnapshot) {
        active = snapshot
        lastError = snapshot.errorNote
        lastFailure = snapshot.status == .failed ? CloudBridgeError.serverUnavailable : nil
        upsertTrack(snapshot)
        if snapshot.status == .succeeded {
            materialize(snapshot)
        }
    }

    /// 清掉当前面板（不删历史，也不删云端任务）
    func dismissActive() {
        stopPolling()
        active = nil
    }

    /// 云端成品落盘后对应的标准本地记录。
    /// 报告卡 `DeepTaskReportCardView` / 阅读器 / 导出全部直接吃它，不需要任何云端特判。
    func completedRecord() -> DeepTaskRecord? {
        guard let id = lastCompletedRecordID else { return nil }
        return store.loadRecord(taskID: id)
    }

    /// 还没落盘时（比如刚成功但 store 写失败）用快照现场拼一份，保证报告永远看得见
    func record(for snapshot: CloudTaskSnapshot) -> DeepTaskRecord? {
        if let stored = completedRecord(), stored.id == CloudTaskSnapshot.localRecordID(for: snapshot.id) {
            return stored
        }
        return snapshot.report == nil ? nil : snapshot.makeDeepTaskRecord()
    }

    /// 记一条本地回退提示：云端不可用时调用方把错误交回来，界面显示「已回退本地」
    func applyFailure(_ error: Error) {
        let cloudError = (error as? CloudBridgeError) ?? .malformedReply
        lastFailure = cloudError
        lastError = cloudError.userFacingMessage.text
        isBusy = false
    }

    // MARK: - 轨迹持久化

    func upsertTrack(_ snapshot: CloudTaskSnapshot) {
        let now = Date()
        if let index = tracks.firstIndex(where: { $0.id == snapshot.id }) {
            tracks[index].status = snapshot.status.rawValue
            tracks[index].updatedAt = now
            tracks[index].goal = snapshot.goal.isEmpty ? tracks[index].goal : snapshot.goal
        } else {
            tracks.insert(
                CloudTaskTrack(
                    id: snapshot.id,
                    goal: snapshot.goal,
                    status: snapshot.status.rawValue,
                    createdAt: snapshot.createdAtDate ?? now,
                    updatedAt: now
                ),
                at: 0
            )
        }
        if tracks.count > Self.maxTracks {
            tracks = Array(tracks.prefix(Self.maxTracks))
        }
        save()
    }

    func track(id: String) -> CloudTaskTrack? {
        tracks.first { $0.id == id }
    }

    // MARK: - 内部

    private func makeClient() -> CloudBridgeClient? {
        guard let endpoint = config.endpoint else { return nil }
        return clientFactory(endpoint)
    }

    private func refresh(id: String, client: CloudBridgeClient, silent: Bool = false) async {
        do {
            let snapshot = try await client.task(id: id)
            adopt(snapshot)
        } catch {
            guard !silent else { return }
            applyFailure(error)
        }
    }

    /// 把云端成品落成一份标准本地记录（幂等：已经落过就直接跳过）。
    private func materialize(_ snapshot: CloudTaskSnapshot) {
        let localID = CloudTaskSnapshot.localRecordID(for: snapshot.id)
        guard store.loadRecord(taskID: localID) == nil else {
            lastCompletedRecordID = localID
            markRecordSaved(cloudID: snapshot.id)
            return
        }
        var htmlPath: String?
        if let html = snapshot.html, !html.isEmpty {
            htmlPath = store.writeHTML(html, taskID: localID)
        }
        let record = snapshot.makeDeepTaskRecord(htmlRelativePath: htmlPath)
        if store.save(record) {
            lastCompletedRecordID = localID
            markRecordSaved(cloudID: snapshot.id)
        }
    }

    private func markRecordSaved(cloudID: String) {
        guard let index = tracks.firstIndex(where: { $0.id == cloudID }) else { return }
        guard !tracks[index].recordSaved else { return }
        tracks[index].recordSaved = true
        save()
    }

    private struct SnapshotFile: Codable {
        var version: Int?
        var tracks: [CloudTaskTrack]?

        private enum CodingKeys: String, CodingKey { case version, tracks }

        init(version: Int?, tracks: [CloudTaskTrack]?) {
            self.version = version
            self.tracks = tracks
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = try container.decodeIfPresent(Int.self, forKey: .version)
            tracks = try container.decodeIfPresent([CloudTaskTrack].self, forKey: .tracks)
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let file = try? decoder.decode(SnapshotFile.self, from: data) else {
            AppLog.error("云端任务轨迹读取失败，已忽略旧文件")
            return
        }
        tracks = Array((file.tracks ?? []).sorted { $0.updatedAt > $1.updatedAt }.prefix(Self.maxTracks))
    }

    private func save() {
        let file = SnapshotFile(version: Self.currentVersion, tracks: tracks)
        do {
            let data = try encoder.encode(file)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            AppLog.error("云端任务轨迹保存失败：\(error.localizedDescription)")
        }
    }
}