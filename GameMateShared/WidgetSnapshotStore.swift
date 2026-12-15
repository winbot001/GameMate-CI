import Foundation

/// 主 App 与小组件共用的快照读写层。
///
/// 存储顺序：
/// 1. App Group 共享容器（正式签名 / 有 App Group entitlement 时）；
/// 2. 主 App 的 Application Support（免签名 / 自签环境下 App Group 不可用时自动降级）；
/// 3. 都没有就安静失败，绝不抛异常、绝不崩。
///
/// Widget Extension 没有本地兜底：读不到共享快照时展示苔原绿引导态
/// 「点开鲸同步今天」，而不是伪装出一份假数据。
struct WidgetSnapshotStore {
    enum Storage: String {
        case appGroup
        case local
        case unavailable
    }

    static let defaultAppGroupID = "group.com.example.gamemate"
    static let fileName = "widget_snapshot_v1.json"

    let appGroupID: String
    let localDirectory: URL?
    let containerURLProvider: (String) -> URL?

    init(
        appGroupID: String = WidgetSnapshotStore.defaultAppGroupID,
        localDirectory: URL?,
        containerURLProvider: @escaping (String) -> URL? = {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
        }
    ) {
        self.appGroupID = appGroupID
        self.localDirectory = localDirectory
        self.containerURLProvider = containerURLProvider
    }

    /// 主 App：优先 App Group，失败自动落到 Application Support。
    static var app: WidgetSnapshotStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return WidgetSnapshotStore(localDirectory: base)
    }

    /// Widget Extension：只读共享容器，读不到就交给引导态。
    static var widget: WidgetSnapshotStore {
        WidgetSnapshotStore(localDirectory: nil)
    }

    var appGroupContainerURL: URL? {
        containerURLProvider(appGroupID)
    }

    var storage: Storage {
        if appGroupContainerURL != nil { return .appGroup }
        if localDirectory != nil { return .local }
        return .unavailable
    }

    /// 共享容器是否真的可用。小组件进程只认 App Group：
    /// 没有它时 save 会返回 false，调用方必须如实告诉用户「还没同步上」。
    var canWriteSharedSnapshot: Bool {
        appGroupContainerURL != nil
    }

    /// 写入位置：App Group 优先，其次本地兜底。
    var writableDirectory: URL? {
        if let group = appGroupContainerURL {
            ensureDirectory(group)
            return group
        }
        if let localDirectory {
            ensureDirectory(localDirectory)
            return localDirectory
        }
        return nil
    }

    var fileURL: URL? {
        writableDirectory?.appendingPathComponent(Self.fileName)
    }

    /// 读取顺序：App Group → 本地兜底。任何一步失败都继续尝试下一步。
    func load() -> WidgetSnapshot? {
        for url in candidateFileURLs() {
            if let snapshot = read(at: url) { return snapshot }
        }
        return nil
    }

    /// 仅从 App Group 读：小组件侧用这个，避免把主 App 的本地文件误当成共享数据。
    func loadFromAppGroup() -> WidgetSnapshot? {
        guard let group = appGroupContainerURL else { return nil }
        return read(at: group.appendingPathComponent(Self.fileName))
    }

    @discardableResult
    func save(_ snapshot: WidgetSnapshot, now: Date = Date()) -> Bool {
        guard let directory = writableDirectory else { return false }
        ensureDirectory(directory)
        var copy = snapshot.normalized()
        copy.updatedAt = now
        do {
            let data = try JSONEncoder().encode(copy)
            try data.write(to: directory.appendingPathComponent(Self.fileName), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    func clear() {
        for url in candidateFileURLs() {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func candidateFileURLs() -> [URL] {
        var urls: [URL] = []
        if let group = appGroupContainerURL {
            urls.append(group.appendingPathComponent(Self.fileName))
        }
        if let localDirectory {
            urls.append(localDirectory.appendingPathComponent(Self.fileName))
        }
        return urls
    }

    private func read(at url: URL) -> WidgetSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else { return nil }
        return snapshot.normalized()
    }

    private func ensureDirectory(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
}

// MARK: - 小组件动作队列
//
// 小组件里的「轻点完成」发生在 Widget Extension 进程，碰不到主 App 的 TodoStore。
// 有 App Group 时把动作排队，主 App 启动 / 回前台时消费；没有 App Group 时
// 只能更新小组件自己看到的那份共享快照，并在开发日志里如实标注这个边界。
struct WidgetActionQueue {
    struct Pending: Codable, Equatable {
        var completeOneThingAt: Date?
    }

    static let defaultAppGroupID = WidgetSnapshotStore.defaultAppGroupID
    static let fileName = "widget_actions_v1.json"

    let appGroupID: String
    let containerURLProvider: (String) -> URL?

    init(
        appGroupID: String = WidgetActionQueue.defaultAppGroupID,
        containerURLProvider: @escaping (String) -> URL? = {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
        }
    ) {
        self.appGroupID = appGroupID
        self.containerURLProvider = containerURLProvider
    }

    private var fileURL: URL? {
        containerURLProvider(appGroupID)?.appendingPathComponent(Self.fileName)
    }

    /// 返回是否真的写进了共享容器：没写进去就不能假装排队成功。
    @discardableResult
    func enqueueCompleteOneThing(now: Date = Date()) -> Bool {
        guard let url = fileURL else { return false }
        var pending = load() ?? Pending()
        pending.completeOneThingAt = now
        guard let data = try? JSONEncoder().encode(pending) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// 取走并清空：主 App 只消费一次，不会重复勾选。
    func consume() -> Pending? {
        guard let url = fileURL else { return nil }
        guard let pending = load() else { return nil }
        try? FileManager.default.removeItem(at: url)
        return pending
    }

    func load() -> Pending? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Pending.self, from: data)
    }
}
