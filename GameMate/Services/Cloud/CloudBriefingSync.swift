import Foundation
import Observation

/// 一次云端简报同步的结果。`isDegraded == true` 表示「这次没同步成，本地照常用」。
struct CloudBriefingSyncResult: Equatable {
    var addedCount: Int
    var skippedCount: Int
    var isDegraded: Bool
    var syncedAt: Date?
    var message: String

    static func degraded(_ message: String) -> CloudBriefingSyncResult {
        CloudBriefingSyncResult(
            addedCount: 0,
            skippedCount: 0,
            isDegraded: true,
            syncedAt: nil,
            message: message
        )
    }

    var didAddAnything: Bool { addedCount > 0 }
}

/// 云端简报 → 本地收件箱的合并规则（纯函数，单测直接喂数据）。
///
/// 两条幂等约束：
/// 1. **按 id**：同一个云端简报只会生成同一个本地 `BriefingItem.id`，重复同步不会插第二条；
/// 2. **按主题 + 日期**：沿用 `BriefingInboxStore` 既有的「同主题同一天只留一份」。
enum CloudBriefingMerger {
    static func merge(_ remote: [CloudBriefing], existing: [BriefingItem]) -> [BriefingItem] {
        var knownItemIDs = Set(existing.map(\.id))
        var knownTopicDays = Set(existing.map { topicDayKey(topicId: $0.topicId, dayKey: $0.dayKey) })

        var accepted: [BriefingItem] = []
        // 新的在前，和收件箱的排序口径一致
        for briefing in remote.sorted(by: { $0.generatedAtDate > $1.generatedAtDate }) {
            let item = briefing.asBriefingItem()
            guard !knownItemIDs.contains(item.id) else { continue }
            let key = topicDayKey(topicId: item.topicId, dayKey: item.dayKey)
            guard !knownTopicDays.contains(key) else { continue }
            knownItemIDs.insert(item.id)
            knownTopicDays.insert(key)
            accepted.append(item)
        }
        return accepted
    }

    static func topicDayKey(topicId: UUID, dayKey: String) -> String {
        topicId.uuidString + "|" + dayKey
    }
}

/// 云端简报同步。
///
/// 触发点只有两个：App 回到前台、打开简报收件箱。
/// 拉取用 `lastBriefingSyncedAt` 做增量分界点，合并交给 `CloudBriefingMerger`，
/// 有新内容时走**现有** `BriefingNotifier.deliver`（内部已经过 `ProactiveBus` 闸门，
/// 一天最多一条，绝不逐条刷屏）。
///
/// 云端不可用 / 未配对 / 用户关了自动同步时，这里直接返回降级结果，**不抛错、不打扰**，
/// 本地收件箱与本地简报生成完全不受影响。
@MainActor
@Observable
final class CloudBriefingSync {
    static let shared = CloudBriefingSync()

    private(set) var isSyncing = false
    private(set) var lastResult: CloudBriefingSyncResult?
    /// 最近一次失败的一句人话（成功后被清空）
    private(set) var lastError: String?

    @ObservationIgnored private let config: CloudBridgeConfig
    @ObservationIgnored private let inbox: BriefingInboxStore
    @ObservationIgnored private let clientFactory: (CloudBridgeEndpoint) -> CloudBridgeClient
    @ObservationIgnored private let deliverNotifications: ([BriefingItem]) async -> Void

    init(
        config: CloudBridgeConfig? = nil,
        inbox: BriefingInboxStore? = nil,
        clientFactory: ((CloudBridgeEndpoint) -> CloudBridgeClient)? = nil,
        deliverNotifications: (([BriefingItem]) async -> Void)? = nil
    ) {
        self.config = config ?? CloudBridgeConfig.shared
        self.inbox = inbox ?? BriefingInboxStore.shared
        self.clientFactory = clientFactory ?? { CloudBridgeClient(endpoint: $0) }
        self.deliverNotifications = deliverNotifications ?? { items in
            await BriefingNotifier.deliver(items)
        }
    }

    /// 该不该现在同步：已配对 + 用户开着自动同步。
    var isSyncEnabled: Bool { config.isReady && config.autoSyncBriefings }

    /// 主入口。`force == true` 时忽略「刚同步过」的节流（设置页手动点同步用）。
    @discardableResult
    func syncIfNeeded(force: Bool = false) async -> CloudBriefingSyncResult {
        guard config.isReady else {
            return finish(.degraded("云端还没配对，简报照常在本机生成。"))
        }
        guard config.autoSyncBriefings || force else {
            return finish(.degraded("自动同步已关闭，本地简报照常可用。"))
        }
        guard let endpoint = config.endpoint else {
            return finish(.degraded("云端凭据不在了，重新配对一次就好。"))
        }
        if isSyncing { return .degraded("正在同步，稍等一下。") }

        isSyncing = true
        defer { isSyncing = false }

        let client = clientFactory(endpoint)
        do {
            let remote = try await client.briefings(since: config.lastBriefingSyncedAt)
            let toAdd = CloudBriefingMerger.merge(remote, existing: inbox.items)
            var added: [BriefingItem] = []
            for item in toAdd {
                if let inserted = inbox.add(item) {
                    added.append(inserted)
                }
            }
            let skipped = max(0, remote.count - added.count)
            let now = Date()
            if !added.isEmpty || !remote.isEmpty {
                config.markBriefingSynced(at: now)
            }
            if !added.isEmpty {
                await deliverNotifications(added)
            }
            lastError = nil
            return finish(
                CloudBriefingSyncResult(
                    addedCount: added.count,
                    skippedCount: skipped,
                    isDegraded: false,
                    syncedAt: now,
                    message: added.isEmpty ? "云端没有新简报" : "收到 \(added.count) 份云端简报"
                )
            )
        } catch {
            let cloudError = (error as? CloudBridgeError) ?? .malformedReply
            lastError = cloudError.userFacingMessage.text
            // 云端失败只是「这次没同步」：本地收件箱与本地生成一点不受影响
            return finish(.degraded(cloudError.userFacingMessage.text))
        }
    }

    private func finish(_ result: CloudBriefingSyncResult) -> CloudBriefingSyncResult {
        lastResult = result
        return result
    }
}