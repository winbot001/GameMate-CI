import Foundation
import Observation

/// 未闭环话题的本地存储。字段全部向前兼容，老数据缺失时按默认值读入。
/// JSON 落盘，沿用 AssistantMemory / ConversationStore 的做法。
@MainActor
@Observable
final class OpenLoopStore {
    static let shared = OpenLoopStore()

    private static let storageLimit = 80

    /// 供界面观察「未闭环变了」：每次落盘递增，小组件快照据此刷新。
    private(set) var revision = 0

    private let fileURL: URL
    private var cached: [OpenLoop]?
    /// 免费模型很忙：弱候选确认 3 分钟最多一次，被否掉的同话题不再重复问
    private var lastConfirmAt: Date = .distantPast
    private var rejectedTopicKeys: Set<String> = []
    private static let confirmInterval: TimeInterval = 3 * 60

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL
    }

    static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("open_loops_v1.json")
    }

    // MARK: - 读取

    func allLoops() -> [OpenLoop] {
        load()
    }

    func openLoops() -> [OpenLoop] {
        load().filter(\.isOpen)
    }

    func openCount() -> Int {
        openLoops().count
    }

    // MARK: - 抽取入库

    @discardableResult
    func ingestDeterministic(
        _ text: String,
        source: OpenLoop.Source,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [OpenLoop] {
        let candidates = OpenLoopExtractor.candidates(from: text, source: source, now: now, calendar: calendar)
        return candidates.compactMap { add($0, source: source, now: now) }
    }

    /// 强信号直接建条；弱信号（「想 / 希望」）交给轻量模型确认。
    /// 没有 Key 或模型失败时只保留规则强信号，静默跳过。
    func ingest(
        _ text: String,
        source: OpenLoop.Source,
        config: AIChatConfig?,
        apiKey: String?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) async {
        let candidateList = OpenLoopExtractor.candidates(from: text, source: source, now: now, calendar: calendar)
        let strong = candidateList.filter { $0.strength == .strong }
        let existing = load()
        let weak = candidateList.filter {
            $0.strength == .weak
                && !OpenLoopExtractor.isDuplicate($0, existing: existing, now: now)
                && !rejectedTopicKeys.contains($0.topicKey)
        }

        for candidate in strong {
            add(candidate, source: source, now: now)
        }

        guard !weak.isEmpty, let config, let apiKey, !apiKey.isEmpty else { return }
        guard now.timeIntervalSince(lastConfirmAt) >= Self.confirmInterval else { return }
        lastConfirmAt = now

        let confirmed = await OpenLoopExtractor.confirm(weak, config: config, apiKey: apiKey)
        guard let confirmed else { return }
        let confirmedKeys = Set(confirmed.map(\.topicKey))
        rejectedTopicKeys.formUnion(weak.map(\.topicKey).filter { !confirmedKeys.contains($0) })
        for candidate in confirmed {
            add(candidate, source: source, now: now)
        }
    }

    @discardableResult
    func add(
        _ candidate: OpenLoopCandidate,
        source: OpenLoop.Source,
        now: Date = Date()
    ) -> OpenLoop? {
        var loops = load()
        guard !candidate.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !OpenLoopExtractor.isDuplicate(candidate, existing: loops, now: now) else {
            return nil
        }

        let loop = OpenLoop(
            content: String(candidate.content.prefix(120)),
            evidence: String(candidate.evidence.prefix(200)),
            createdAt: now,
            source: source,
            dueAt: candidate.dueAt,
            topicKey: candidate.topicKey,
            updatedAt: now
        )
        loops.append(loop)
        trim(&loops)
        save(loops)
        return loop
    }

    // MARK: - 回访

    /// 每天最多回访 1 条；只在有数据佐证或到期时返回。
    func nextRevisit(
        now: Date = Date(),
        evidence: LoopEvidence,
        calendar: Calendar = .current
    ) -> OpenLoop? {
        let loops = load()
        guard !hasRevisitedToday(loops: loops, now: now, calendar: calendar) else { return nil }

        return loops
            .filter { OpenLoopExtractor.isEligible($0, at: now, evidence: evidence, calendar: calendar) }
            .sorted { lhs, rhs in
                let left = lhs.dueAt ?? lhs.createdAt
                let right = rhs.dueAt ?? rhs.createdAt
                if left != right { return left < right }
                return lhs.createdAt < rhs.createdAt
            }
            .first
    }

    func hasRevisitedToday(
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Bool {
        hasRevisitedToday(loops: load(), now: now, calendar: calendar)
    }

    func markRevisited(id: UUID, at date: Date = Date()) {
        var loops = load()
        guard let index = loops.firstIndex(where: { $0.id == id }) else { return }
        loops[index].revisitCount += 1
        loops[index].lastOfferedAt = date
        loops[index].updatedAt = date
        save(loops)
    }

    /// 被忽略一次。连续 2 次自动归档，不再打扰。
    func markIgnored(id: UUID, at date: Date = Date()) {
        var loops = load()
        guard let index = loops.firstIndex(where: { $0.id == id }), loops[index].isOpen else { return }
        loops[index].ignoredCount += 1
        loops[index].updatedAt = date
        if loops[index].ignoredCount >= 2 {
            loops[index].status = .dismissed
        }
        save(loops)
    }

    /// 预算层判定「上一次主动消息被无视」时，同步归档对应的 open loop。
    @discardableResult
    func markLastOfferedIgnored(at date: Date = Date()) -> UUID? {
        var loops = load()
        guard let index = lastOfferedIndex(in: loops) else { return nil }
        loops[index].ignoredCount += 1
        loops[index].updatedAt = date
        if loops[index].ignoredCount >= 2 {
            loops[index].status = .dismissed
        }
        let id = loops[index].id
        save(loops)
        return id
    }

    /// 用户回复了：清掉忽略计数，话题继续保持 open，等真正完成再关。
    func markLastOfferedResponded(at date: Date = Date()) {
        var loops = load()
        guard let index = lastOfferedIndex(in: loops) else { return }
        loops[index].ignoredCount = 0
        loops[index].updatedAt = date
        save(loops)
    }

    func markDone(id: UUID, at date: Date = Date()) {
        updateStatus(id: id, status: .done, at: date)
    }

    func dismiss(id: UUID, at date: Date = Date()) {
        updateStatus(id: id, status: .dismissed, at: date)
    }

    func reset() {
        cached = []
        try? FileManager.default.removeItem(at: fileURL)
    }

    // MARK: - 内部

    private func updateStatus(id: UUID, status: OpenLoop.Status, at date: Date) {
        var loops = load()
        guard let index = loops.firstIndex(where: { $0.id == id }) else { return }
        loops[index].status = status
        loops[index].updatedAt = date
        save(loops)
    }

    private func lastOfferedIndex(in loops: [OpenLoop]) -> Int? {
        loops.indices
            .filter { loops[$0].lastOfferedAt != nil }
            .max { lhs, rhs in
                (loops[lhs].lastOfferedAt ?? .distantPast) < (loops[rhs].lastOfferedAt ?? .distantPast)
            }
    }

    private func hasRevisitedToday(loops: [OpenLoop], now: Date, calendar: Calendar) -> Bool {
        loops.contains { loop in
            guard let offered = loop.lastOfferedAt else { return false }
            return calendar.isDate(offered, inSameDayAs: now)
        }
    }

    private func trim(_ loops: inout [OpenLoop]) {
        guard loops.count > Self.storageLimit else { return }
        // 先扔已结束/已归档的旧条，再扔最老的 open，别把正在跟的事挤掉
        loops.sort { lhs, rhs in
            if lhs.isOpen != rhs.isOpen { return !lhs.isOpen }
            return lhs.createdAt < rhs.createdAt
        }
        if loops.count > Self.storageLimit {
            loops.removeFirst(loops.count - Self.storageLimit)
        }
    }

    private func load() -> [OpenLoop] {
        if let cached { return cached }
        guard let data = try? Data(contentsOf: fileURL),
              let loops = try? JSONDecoder().decode([OpenLoop].self, from: data) else {
            cached = []
            return []
        }
        cached = loops
        return loops
    }

    private func save(_ loops: [OpenLoop]) {
        cached = loops
        revision &+= 1
        do {
            let data = try JSONEncoder().encode(loops)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            AppLog.error("未闭环话题保存失败：\(error.localizedDescription)")
        }
    }
}