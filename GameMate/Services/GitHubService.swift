import Foundation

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
        let repos = Array(try parseSearchRepos(data).prefix(safeLimit))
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
}
