import Foundation
import Observation

enum GitHubError: LocalizedError {
    case badResponse(Int)
    case empty

    var errorDescription: String? {
        switch self {
        case .badResponse(let code): return "GitHub 返回 \(code)"
        case .empty: return "暂时没有拿到热门仓库"
        }
    }
}

enum GitHubService {
    /// 「每日涨星 Top 10」的固定条数
    static let dailyTopLimit = 10

    private static let reservedOwners: Set<String> = [
        "sponsors", "orgs", "topics", "settings", "login", "features",
        "about", "explore", "apps", "site", "collections", "trending"
    ]

    /// 每日涨星 Top 10 的结果：isFallback 表示 HTML 解析失败、用的是近似榜单
    struct DailyTopResult {
        let repos: [TrendingRepo]
        let isFallback: Bool
        let note: String?
    }

    /// 探索 › GitHub 与 AI 工具 `get_rankings(kind: github)` 统一走这里：
    /// 固定 `since=daily`，按今日新增星数降序取前 10。
    static func fetchDailyTop10(limit: Int = dailyTopLimit) async throws -> DailyTopResult {
        do {
            let repos = try await fetchTrending(since: "daily")
            guard !repos.isEmpty else { throw GitHubError.empty }
            let ranked = topDaily(repos, limit: limit)
            guard !ranked.isEmpty else { throw GitHubError.empty }
            let hasToday = ranked.contains { $0.todayCount != nil }
            return DailyTopResult(
                repos: ranked,
                isFallback: false,
                note: hasToday ? nil : "GitHub 暂未返回今日星数，先按 Trending 原始排名展示"
            )
        } catch {
            // GitHub Trending 的 HTML 结构随时可能变：解析失败时退回 Search API，
            // 取「近 30 天新建 + 总星数最高」作为近似榜，并在 UI 上明确标注。
            let repos = try await fetchSearchFallback()
            let ranked = topDaily(repos, limit: limit)
            guard !ranked.isEmpty else { throw error }
            return DailyTopResult(
                repos: ranked,
                isFallback: true,
                note: "GitHub Trending 解析失败，改用近 30 天新建的高星仓库（按总星数，非今日涨星）"
            )
        }
    }

    static func fetchTrending(since: String = "daily") async throws -> [TrendingRepo] {
        var components = URLComponents(string: "https://github.com/trending")
        components?.queryItems = [URLQueryItem(name: "since", value: since)]
        guard let url = components?.url else { throw GitHubError.empty }

        let data = try await HTTP.get(url, accept: "text/html", timeout: 25)

        guard let html = String(data: data, encoding: .utf8) else {
            throw GitHubError.empty
        }

        let repos = parseTrending(html)
        guard !repos.isEmpty else { throw GitHubError.empty }
        return repos
    }

    /// 解析失败时的兜底：近 30 天新建、总星数最高的仓库（不是真实的今日涨星）
    static func fetchSearchFallback() async throws -> [TrendingRepo] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let monthAgo = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
        let stamp = formatter.string(from: monthAgo)

        var components = URLComponents(string: "https://api.github.com/search/repositories")
        components?.queryItems = [
            URLQueryItem(name: "q", value: "created:>\(stamp) stars:>50"),
            URLQueryItem(name: "sort", value: "stars"),
            URLQueryItem(name: "order", value: "desc"),
            URLQueryItem(name: "per_page", value: "30")
        ]
        guard let url = components?.url else { throw GitHubError.empty }

        let data = try await HTTP.get(url, accept: "application/vnd.github+json", timeout: 25)
        return try parseSearchRepos(data)
    }

    /// Search API 的 JSON → 仓库列表。
    /// `description` 是仓库作者自由填写的文本，可能夹带 `<p>`、`<picture>`、`<a href>` 等 HTML；
    /// 入库前统一洗成纯文本，卡片、工具结果和简报素材都拿干净的文字。
    static func parseSearchRepos(_ data: Data) throws -> [TrendingRepo] {
        struct SearchResponse: Decodable {
            struct Repo: Decodable {
                let full_name: String
                let html_url: String?
                let description: String?
                let language: String?
                let stargazers_count: Int
            }
            let items: [Repo]
        }

        let decoded = try JSONDecoder().decode(SearchResponse.self, from: data)
        return decoded.items.map { repo in
            let parts = repo.full_name.split(separator: "/")
            let owner = parts.count > 0 ? String(parts[0]) : ""
            let name = parts.count > 1 ? String(parts[1]) : repo.full_name
            return TrendingRepo(
                owner: owner,
                name: name,
                description: HTMLText.plain(repo.description ?? ""),
                language: repo.language,
                stars: "\(repo.stargazers_count)",
                todayStars: nil,
                url: repo.html_url.flatMap { URL(string: $0) }
            )
        }
    }

    /// 按关键词搜 GitHub 仓库（按星数降序）：给自定义订阅的「GitHub 项目」基础类型用。
    /// 搜不到就抛 `GitHubError.empty`，由上层如实降级，不编造仓库。
    static func searchRepositories(query: String, limit: Int = 5, timeout: TimeInterval = 20) async throws -> [TrendingRepo] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw GitHubError.empty }
        let safeLimit = min(max(limit, 1), 10)

        var components = URLComponents(string: "https://api.github.com/search/repositories")
        components?.queryItems = [
            URLQueryItem(name: "q", value: trimmed),
            URLQueryItem(name: "sort", value: "stars"),
            URLQueryItem(name: "order", value: "desc"),
            URLQueryItem(name: "per_page", value: "\(safeLimit)")
        ]
        guard let url = components?.url else { throw GitHubError.empty }

        let data = try await HTTP.get(url, accept: "application/vnd.github+json", timeout: min(timeout, 25))

        struct SearchResponse: Decodable {
            struct Repo: Decodable {
                let full_name: String
                let html_url: String?
                let description: String?
                let language: String?
                let stargazers_count: Int
            }
            let items: [Repo]
        }

        let decoded = try JSONDecoder().decode(SearchResponse.self, from: data)
        let repos: [TrendingRepo] = decoded.items.prefix(safeLimit).map { repo in
            let parts = repo.full_name.split(separator: "/")
            let owner = parts.count > 0 ? String(parts[0]) : ""
            let name = parts.count > 1 ? String(parts[1]) : repo.full_name
            return TrendingRepo(
                owner: owner,
                name: name,
                description: repo.description ?? "",
                language: repo.language,
                stars: "\(repo.stargazers_count)",
                todayStars: nil,
                url: repo.html_url.flatMap { URL(string: $0) }
            )
        }
        guard !repos.isEmpty else { throw GitHubError.empty }
        return repos
    }

    /// 「具体项目名 / 仓库名」的实据：按名字搜仓库，取最像的一个，
    /// 再补一段 README 开头。首轮主动查证用它，避免模型空手回「我没核实过」。
    /// 搜不到返回 nil，调用方照常回答，不拦。
    static func repoBrief(matching term: String) async -> String? {
        guard let detail = await repoDetail(matching: term) else { return nil }
        return briefText(detail)
    }

    /// 结构化版本的仓库实据：工具过程卡要拿仓库地址、简介和星数做来源与摘要，
    /// 只返回一段拼好的文字就没法落成可点击的来源链接。
    struct RepoBriefDetail {
        let fullName: String
        let url: String?
        let description: String
        let language: String
        let stars: String
        let topics: [String]
        let pushedAt: String?
        let archived: Bool
        let readme: String?
    }

    static func repoDetail(matching term: String, timeout: TimeInterval = 25) async -> RepoBriefDetail? {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let facts = try? await searchRepo(trimmed, timeout: timeout) else { return nil }
        return RepoBriefDetail(
            fullName: facts.fullName,
            url: facts.url,
            description: HTMLText.plain(facts.description ?? ""),
            language: facts.language ?? "",
            stars: facts.stars,
            topics: facts.topics,
            pushedAt: facts.pushedAt,
            archived: facts.archived,
            readme: await readmeExcerpt(fullName: facts.fullName, timeout: timeout)
        )
    }

    /// 和 2.0 时代的 `repoBrief` 输出保持一致的纯文本拼装（首轮预取直接喂模型）
    static func briefText(_ detail: RepoBriefDetail) -> String {
        var lines: [String] = []
        lines.append("仓库：\(detail.fullName)")
        if let url = detail.url { lines.append("地址：\(url)") }
        if !detail.description.isEmpty { lines.append("简介：\(detail.description)") }
        if !detail.language.isEmpty { lines.append("主要语言：\(detail.language)") }
        lines.append("总星数：\(detail.stars)")
        if !detail.topics.isEmpty {
            lines.append("标签：\(detail.topics.joined(separator: "、"))")
        }
        if let pushed = detail.pushedAt, !pushed.isEmpty {
            lines.append("最近推送：\(pushed)")
        }
        if detail.archived {
            lines.append("注意：仓库已归档（不再维护）")
        }
        if let readme = detail.readme {
            lines.append("README 开头：\n" + readme)
        }
        return lines.joined(separator: "\n")
    }

    private struct RepoFacts {
        let fullName: String
        let url: String?
        let description: String?
        let language: String?
        let stars: String
        let topics: [String]
        let pushedAt: String?
        let archived: Bool
    }

    private static func searchRepo(_ term: String, timeout: TimeInterval = 12) async throws -> RepoFacts? {
        var components = URLComponents(string: "https://api.github.com/search/repositories")
        components?.queryItems = [
            URLQueryItem(name: "q", value: "\(term) in:name"),
            URLQueryItem(name: "sort", value: "stars"),
            URLQueryItem(name: "order", value: "desc"),
            URLQueryItem(name: "per_page", value: "3")
        ]
        guard let url = components?.url else { return nil }

        let data = try await HTTP.get(url, accept: "application/vnd.github+json", timeout: min(timeout, 25))

        struct Response: Decodable {
            struct Repo: Decodable {
                let full_name: String
                let html_url: String?
                let description: String?
                let language: String?
                let stargazers_count: Int
                let topics: [String]?
                let pushed_at: String?
                let archived: Bool?
            }
            let items: [Repo]
        }

        let decoded = try JSONDecoder().decode(Response.self, from: data)
        guard let first = decoded.items.first else { return nil }
        return RepoFacts(
            fullName: first.full_name,
            url: first.html_url,
            description: first.description,
            language: first.language,
            stars: "\(first.stargazers_count)",
            topics: first.topics ?? [],
            pushedAt: first.pushed_at,
            archived: first.archived ?? false
        )
    }

    /// README 开头 1800 字：够模型说清「它是干嘛的、怎么装、怎么用」
    private static func readmeExcerpt(
        fullName: String,
        limit: Int = 1800,
        timeout: TimeInterval = 10
    ) async -> String? {
        for name in ["README.md", "readme.md"] {
            guard let url = URL(string: "https://raw.githubusercontent.com/\(fullName)/HEAD/\(name)") else {
                continue
            }
            guard let data = try? await HTTP.get(url, accept: "text/plain", timeout: min(timeout, 10)),
                  let text = String(data: data, encoding: .utf8) else {
                continue
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 40 else { continue }
            return String(trimmed.prefix(limit))
        }
        return nil
    }

    static func parseTrending(_ html: String) -> [TrendingRepo] {
        let articlePattern = "<article[^>]*class=\"[^\"]*Box-row[^\"]*\"[^>]*>([\\s\\S]*?)</article>"
        let chunks = allMatches(html, pattern: articlePattern)

        var repos: [TrendingRepo] = []
        var seen = Set<String>()

        for chunk in chunks {
            // 仓库名只从 <h2> 里取，否则会抓到卡片上的「赞助」等链接
            let headingHTML = firstMatch(chunk, pattern: "<h2[^>]*>([\\s\\S]*?)</h2>") ?? chunk
            guard let full = firstMatch(headingHTML, pattern: "href=\"/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)\"") else {
                continue
            }
            let ownerKey = String(full.split(separator: "/").first ?? "").lowercased()
            if Self.reservedOwners.contains(ownerKey) { continue }
            if seen.contains(full) { continue }
            seen.insert(full)

            let parts = full.split(separator: "/")
            let owner = parts.count > 0 ? String(parts[0]) : ""
            let name = parts.count > 1 ? String(parts[1]) : full

            let descriptionHTML = firstMatch(chunk, pattern: "<p[^>]*class=\"[^\"]*col-9[^\"]*\"[^>]*>([\\s\\S]*?)</p>") ?? ""
            let description = HTMLText.plain(descriptionHTML)

            let language = firstMatch(chunk, pattern: "itemprop=\"programmingLanguage\"[^>]*>([^<]+)<")

            let stars = firstMatch(chunk, pattern: "href=\"/[^\"]+/stargazers\"[^>]*>([\\s\\S]*?)</a>") ?? ""
            let starText = HTMLText.plain(stars)

            let today = firstMatch(chunk, pattern: "float-sm-right[^>]*>([\\s\\S]*?)</span>")
            var todayText: String? = nil
            if let today {
                let cleaned = HTMLText.plain(today)
                    .replacingOccurrences(of: "stars today", with: "")
                    .replacingOccurrences(of: "stars this week", with: "")
                    .replacingOccurrences(of: "stars this month", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty { todayText = cleaned }
            }

            repos.append(
                TrendingRepo(
                    owner: owner,
                    name: name,
                    description: description,
                    language: language,
                    stars: starText,
                    todayStars: todayText,
                    url: URL(string: "https://github.com/\(full)"),
                    todayCount: todayStarCount(from: todayText)
                )
            )
        }

        return repos
    }

    /// 「1,234 stars today」→ 1234；纯数字文本也认
    static func todayStarCount(from text: String?) -> Int? {
        guard let text else { return nil }
        let digits = text.filter { $0.isNumber }
        guard !digits.isEmpty, let value = Int(digits) else { return nil }
        return value
    }

    /// 按今日新增星数降序取前 N；缺今日星数的排最后，同分保持原顺序（稳定排序）。
    static func topDaily(_ repos: [TrendingRepo], limit: Int = dailyTopLimit) -> [TrendingRepo] {
        guard limit > 0 else { return [] }
        let annotated = repos.map { repo -> TrendingRepo in
            var copy = repo
            if copy.todayCount == nil {
                copy.todayCount = todayStarCount(from: copy.todayStars)
            }
            return copy
        }
        let sorted = annotated.enumerated().sorted { lhs, rhs in
            let left = lhs.element.todayCount ?? -1
            let right = rhs.element.todayCount ?? -1
            if left == right { return lhs.offset < rhs.offset }
            return left > right
        }
        return sorted.prefix(limit).map { $0.element }
    }

    private static func allMatches(_ text: String, pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, options: [], range: range)
        return matches.compactMap { match in
            guard match.numberOfRanges > 1, let sub = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[sub])
        }
    }

    private static func firstMatch(_ text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges > 1,
              let sub = Range(match.range(at: 1), in: text) else {
            return nil
        }
        let value = String(text[sub]).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

@MainActor
@Observable
final class GitHubViewModel {
    var repos: [TrendingRepo] = []
    var isLoading = false
    var errorMessage: String?
    /// 榜单元数据：是否走了近似 fallback、给用户看的说明
    var isFallback = false
    var note: String?
    var lastUpdated: Date?
    /// 当前展示的是磁盘上的上一份（离线 / 弱网兜底），界面上要如实标记
    var isOffline = false

    /// 离线缓存：和 News / AppRank / Hot / Steam / Weather 用同一套 FeedCache。
    static let cacheKey = "github.dailyTop10.v1"

    private struct CachedBoard: Codable, Equatable {
        var repos: [TrendingRepo]
        var isFallback: Bool
    }

    /// 固定拉「每日涨星 Top 10」（since=daily）
    func load(force: Bool = false) async {
        if isLoading { return }
        if !repos.isEmpty && !force { return }

        // 冷启动 / 无网：先把磁盘上的上一份顶上来，再安静去刷新。
        if repos.isEmpty, let cached = FeedCache.load(CachedBoard.self, key: Self.cacheKey),
           !cached.value.repos.isEmpty {
            repos = cached.value.repos
            isFallback = cached.value.isFallback
            isOffline = true
            lastUpdated = cached.savedAt
            note = "现在看的是上次同步的榜，还没连上 GitHub。"
        }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let result = try await GitHubService.fetchDailyTop10()
            repos = result.repos
            isFallback = result.isFallback
            note = result.note
            isOffline = false
            lastUpdated = Date()
            if repos.isEmpty { errorMessage = "暂时没有拿到热门仓库" }
            FeedCache.save(
                CachedBoard(repos: repos, isFallback: isFallback),
                key: Self.cacheKey
            )
        } catch {
            // 有旧内容就保留旧内容并标记离线；完全没内容才露错误卡。
            if repos.isEmpty {
                errorMessage = "加载失败：\(FriendlyError.text(error))"
            } else {
                note = "现在看的是上次同步的榜，还没连上 GitHub。"
                isOffline = true
            }
        }
    }
}
