import Foundation
import Observation

enum HelloGitHubError: LocalizedError {
    case badResponse(Int)
    case empty
    case volumeNotFound(Int)
    case latestUnknown

    var errorDescription: String? {
        switch self {
        case .badResponse(let code):
            return "HelloGitHub 返回 \(code)"
        case .empty:
            return "这一期没解析出项目"
        case .volumeNotFound(let volume):
            return "没找到 HelloGitHub 第 \(volume) 期"
        case .latestUnknown:
            return "暂时判断不出 HelloGitHub 最新一期"
        }
    }
}

/// 一次读取 HelloGitHub 的结果：`isOffline == true` 表示网络失败，用的是本机缓存。
struct HelloGitHubLoadOutcome {
    let volume: HelloGitHubVolume
    let isOffline: Bool
    let savedAt: Date
}

/// HelloGitHub 数据服务：GitHub raw 免 Key 抓取 + 本地缓存 + 最新期探测。
///
/// - 最新期判定：先读仓库 README 里 `content/HelloGitHubNNN.md` 的最大编号（raw，不受 API 限流），
///   失败再看 `releases/latest` 的重定向（`vol.N`），最后用本机缓存期数往后探测 `N+1、N+2…`。
/// - 缓存：最新期存 `hellogithub.latest.v1`，按期存 `hellogithub.volume.N.v1`，默认 6 小时内直接用缓存。
/// - 离线：拉取失败时回退到本机缓存并标记 `isOffline`，没有任何缓存才抛错。
enum HelloGitHubService {
    static let owner = "521xueweihan"
    static let repo = "HelloGitHub"
    static let branch = "master"
    static let latestCacheKey = "hellogithub.latest.v1"
    /// 缓存新鲜期：6 小时内重复打开探索页不再请求
    static let freshInterval: TimeInterval = 6 * 60 * 60

    static func volumeCacheKey(_ volume: Int) -> String {
        "hellogithub.volume.\(volume).v1"
    }

    static func rawURL(volume: Int) -> URL? {
        // 期数必须为正：0 / 负数不是合法期数，不能拼出 content/HelloGitHub0.md 这种地址
        guard volume > 0 else { return nil }
        return URL(string: "https://raw.githubusercontent.com/\(owner)/\(repo)/\(branch)/content/HelloGitHub\(volume).md")
    }

    static func readmeURL() -> URL? {
        URL(string: "https://raw.githubusercontent.com/\(owner)/\(repo)/\(branch)/README.md")
    }

    static func releaseLatestURL() -> URL {
        URL(string: "https://github.com/\(owner)/\(repo)/releases/latest")!
    }

    static func pageURL(volume: Int) -> URL {
        URL(string: "https://hellogithub.com/periodical/volume/\(volume)")!
    }

    // MARK: - 抓取

    /// 拉取指定期数并解析（纯网络，不读写缓存）
    static func fetchVolume(_ volume: Int, timeout: TimeInterval = 20) async throws -> HelloGitHubVolume {
        guard volume > 0, let url = rawURL(volume: volume) else {
            throw HelloGitHubError.volumeNotFound(volume)
        }
        let data: Data
        do {
            data = try await HTTP.get(url, accept: "text/plain, text/markdown, */*", timeout: timeout)
        } catch let error as HTTPError {
            if case .badStatus(let code, _) = error, code == 404 {
                throw HelloGitHubError.volumeNotFound(volume)
            }
            throw error
        }
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        let parsed = HelloGitHubParser.parse(text, volume: volume)
        guard !parsed.projects.isEmpty else {
            // 404 页面也会是字符串：没有项目就视为这一期不存在 / 格式变了
            throw HelloGitHubError.empty
        }
        return parsed
    }

    /// 从 README 的链接里取最大期数
    static func latestVolumeFromREADME(timeout: TimeInterval = 12) async throws -> Int {
        guard let url = readmeURL() else { throw HelloGitHubError.latestUnknown }
        let data = try await HTTP.get(url, accept: "text/plain, */*", timeout: timeout)
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        guard let number = HelloGitHubParser.parseLatestVolume(fromREADME: text) else {
            throw HelloGitHubError.latestUnknown
        }
        return number
    }

    /// 跟随 `releases/latest` 的 302，从最终地址 `.../tag/vol.128` 取期数
    static func latestVolumeFromReleaseRedirect(timeout: TimeInterval = 12) async throws -> Int {
        var request = URLRequest(url: releaseLatestURL())
        request.timeoutInterval = timeout
        request.setValue(HTTP.browserUserAgent, forHTTPHeaderField: "User-Agent")
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let finalURL = (response as? HTTPURLResponse)?.url ?? response.url,
              let number = HelloGitHubParser.parseVolumeNumber(fromReleaseURL: finalURL) else {
            throw HelloGitHubError.latestUnknown
        }
        return number
    }

    /// 仅有旧缓存时，顺着 content 目录往后探测 N+1、N+2… 直到失败（最多 3 期）
    static func probeNewerVolume(after cached: Int, timeout: TimeInterval = 8) async -> Int? {
        guard cached > 0 else { return nil }
        var latest: Int?
        for step in 1...3 {
            let candidate = cached + step
            guard let volume = try? await fetchVolume(candidate, timeout: timeout) else { break }
            latest = volume.volume
        }
        return latest
    }

    /// 探测最新期：README → releases 重定向 → 基于缓存往后探测
    static func detectLatestVolume(timeout: TimeInterval = 12) async throws -> Int {
        if let number = try? await latestVolumeFromREADME(timeout: timeout) {
            return number
        }
        if let number = try? await latestVolumeFromReleaseRedirect(timeout: timeout) {
            return number
        }
        if let cached = FeedCache.load(HelloGitHubVolume.self, key: latestCacheKey)?.value.volume,
           let newer = await probeNewerVolume(after: cached, timeout: min(timeout, 8)) {
            return newer
        }
        throw HelloGitHubError.latestUnknown
    }

    // MARK: - 缓存 + 离线降级

    /// 读一期：`requestedVolume == nil` 表示最新一期（会先探测期数）。
    ///
    /// - `force == false` 且缓存未过期：直接返回缓存，不发请求。
    /// - `force == true`（下拉 / 手动刷新）：重新探测并联网拉取；失败仍回退到缓存并标记离线。
    static func load(
        requestedVolume: Int?,
        force: Bool = false,
        timeout: TimeInterval = 20,
        now: Date = Date()
    ) async throws -> HelloGitHubLoadOutcome {
        if let requested = requestedVolume {
            return try await loadExplicitVolume(requested, force: force, timeout: timeout, now: now)
        }
        return try await loadLatest(force: force, timeout: timeout, now: now)
    }

    private static func loadExplicitVolume(
        _ volume: Int,
        force: Bool,
        timeout: TimeInterval,
        now: Date
    ) async throws -> HelloGitHubLoadOutcome {
        let key = volumeCacheKey(volume)
        let cached = FeedCache.load(HelloGitHubVolume.self, key: key)
        if !force, let cached, now.timeIntervalSince(cached.savedAt) < freshInterval, cached.savedAt <= now {
            return HelloGitHubLoadOutcome(volume: cached.value, isOffline: false, savedAt: cached.savedAt)
        }
        do {
            let fetched = try await fetchVolume(volume, timeout: timeout)
            FeedCache.save(fetched, key: key)
            if let latestCached = FeedCache.load(HelloGitHubVolume.self, key: latestCacheKey),
               latestCached.value.volume == volume {
                FeedCache.save(fetched, key: latestCacheKey)
            }
            return HelloGitHubLoadOutcome(volume: fetched, isOffline: false, savedAt: now)
        } catch {
            if let cached {
                return HelloGitHubLoadOutcome(volume: cached.value, isOffline: true, savedAt: cached.savedAt)
            }
            if let latest = FeedCache.load(HelloGitHubVolume.self, key: latestCacheKey),
               latest.value.volume == volume {
                return HelloGitHubLoadOutcome(volume: latest.value, isOffline: true, savedAt: latest.savedAt)
            }
            throw error
        }
    }

    private static func loadLatest(
        force: Bool,
        timeout: TimeInterval,
        now: Date
    ) async throws -> HelloGitHubLoadOutcome {
        let cachedLatest = FeedCache.load(HelloGitHubVolume.self, key: latestCacheKey)
        if !force, let cachedLatest, now.timeIntervalSince(cachedLatest.savedAt) < freshInterval, cachedLatest.savedAt <= now {
            return HelloGitHubLoadOutcome(volume: cachedLatest.value, isOffline: false, savedAt: cachedLatest.savedAt)
        }
        do {
            let number = try await detectLatestVolume(timeout: min(timeout, 12))
            // 如果探测到的最新一期本地已有且未过期（例如缓存是按期的），仍按 force 语义处理
            let fetched = try await fetchVolume(number, timeout: timeout)
            FeedCache.save(fetched, key: latestCacheKey)
            FeedCache.save(fetched, key: volumeCacheKey(number))
            return HelloGitHubLoadOutcome(volume: fetched, isOffline: false, savedAt: now)
        } catch {
            if let cachedLatest {
                return HelloGitHubLoadOutcome(volume: cachedLatest.value, isOffline: true, savedAt: cachedLatest.savedAt)
            }
            throw error
        }
    }

    /// 同步读取本机缓存的最新一期（界面冷启动预填 / 离线兜底用）
    static func cachedLatest() -> (volume: HelloGitHubVolume, savedAt: Date)? {
        guard let cached = FeedCache.load(HelloGitHubVolume.self, key: latestCacheKey) else { return nil }
        return (cached.value, cached.savedAt)
    }

    /// 同步读取本机缓存的指定一期
    static func cachedVolume(_ volume: Int) -> (volume: HelloGitHubVolume, savedAt: Date)? {
        guard let cached = FeedCache.load(HelloGitHubVolume.self, key: volumeCacheKey(volume)) else { return nil }
        return (cached.value, cached.savedAt)
    }
}

// MARK: - 探索页 ViewModel

@MainActor
@Observable
final class HelloGitHubViewModel {
    /// 当前展示的一期
    var volume: HelloGitHubVolume?
    /// 当前选中的分类（nil = 全部）
    var selectedCategory: String?
    var isLoading = false
    var errorMessage: String?
    /// 当前展示的是本机缓存的上一份（离线 / 弱网兜底）
    var isOffline = false
    var note: String?
    var lastUpdated: Date?
    /// 当前是否跟随最新一期（切到往期后为 false，刷新只刷当前期）
    var isFollowingLatest = true
    /// 已知的最新期数（用于判断能否「下一期」）
    var latestKnownVolume: Int?

    /// 当前分类筛选后的项目；nil 分类返回全部
    var filteredProjects: [HelloGitHubProject] {
        guard let volume else { return [] }
        return volume.matching(category: selectedCategory)
    }

    var categories: [String] {
        volume?.categoryNames ?? []
    }

    /// 冷启动先用缓存顶上（不联网），再由 load 安静刷新
    func preloadFromCache() {
        guard volume == nil else { return }
        if let cached = HelloGitHubService.cachedLatest() {
            volume = cached.volume
            latestKnownVolume = cached.volume.volume
            lastUpdated = cached.savedAt
            isFollowingLatest = true
        }
    }

    /// 页面进入 / 首次加载：默认最新一期；6 小时内有缓存就直接用，不重复请求
    func load(force: Bool = false) async {
        preloadFromCache()
        await run(requestedVolume: isFollowingLatest ? nil : volume?.volume, force: force)
    }

    /// 手动 / 下拉刷新：跟随最新时重新探测期数，看往期时刷新当前期
    func refresh() async {
        await run(requestedVolume: isFollowingLatest ? nil : volume?.volume, force: true)
    }

    /// 切到指定期数（nil 表示回到最新）
    func openVolume(_ target: Int?) async {
        guard let target else {
            isFollowingLatest = true
            selectedCategory = nil
            await run(requestedVolume: nil, force: false)
            return
        }
        guard target > 0 else { return }
        isFollowingLatest = (latestKnownVolume == target)
        selectedCategory = nil
        await run(requestedVolume: target, force: false)
    }

    func returnToLatest() async {
        await openVolume(nil)
    }

    func selectCategory(_ category: String?) {
        selectedCategory = category
    }

    private func run(requestedVolume: Int?, force: Bool) async {
        if isLoading { return }
        // 切期时先把本地缓存的那期顶上来，避免空白
        if let requestedVolume, requestedVolume != volume?.volume,
           let cached = HelloGitHubService.cachedVolume(requestedVolume) {
            volume = cached.volume
            lastUpdated = cached.savedAt
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let outcome = try await HelloGitHubService.load(requestedVolume: requestedVolume, force: force)
            volume = outcome.volume
            isOffline = outcome.isOffline
            lastUpdated = outcome.savedAt
            if requestedVolume == nil {
                latestKnownVolume = outcome.volume.volume
                isFollowingLatest = true
            } else if let known = latestKnownVolume {
                isFollowingLatest = (known == outcome.volume.volume)
            }
            if outcome.isOffline {
                note = "现在看的是上次同步的第 \(outcome.volume.volume) 期，还没连上 HelloGitHub。"
            } else {
                note = nil
            }
            if let category = selectedCategory, !outcome.volume.categoryNames.contains(category) {
                selectedCategory = nil
            }
        } catch {
            if volume == nil {
                errorMessage = "加载失败：\(FriendlyError.text(error))"
            } else {
                isOffline = true
                note = "现在看的是上次同步的内容，还没连上 HelloGitHub。"
            }
        }
    }
}
