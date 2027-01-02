import Foundation

/// HelloGitHub 月刊里的一条项目推荐。
///
/// 数据来自 `521xueweihan/HelloGitHub` 的 `content/HelloGitHubNNN.md`：
/// 每条形如「N、[项目名](点击统计链接?target=GitHub 地址)：中文简介」。
/// `url` 已经解开 `target=` 参数，是真正可以打开的项目地址（通常是 GitHub 仓库）。
struct HelloGitHubProject: Identifiable, Hashable, Codable {
    /// 期内稳定 id：期数 + 编号 + 名称（同一期里不会重复）
    let id: String
    /// 期内的原始序号（1、2、3…）
    let number: Int
    /// 项目名（Markdown 链接文字）
    let name: String
    /// `owner/repo`，仅当最终地址是 GitHub 仓库时才有
    let repoFullName: String?
    /// 解开 `target=` / 相对路径 / HTML 实体后的项目地址
    let url: URL?
    /// 中文简介（已去掉图片 HTML、「来自 @xxx 的分享」等噪音）
    let summary: String
    /// 所属分类：C 项目 / Go 项目 / Python 项目 / Skills / 人工智能 / 其它…
    let category: String
    /// 可选的配图地址，只保存不预加载；展示层不主动拉图
    let imageURL: URL?
    /// 所属期数
    let volume: Int

    /// 方便展示 / 打开来源：优先用解析后的地址，没有就按仓库名拼 GitHub
    var sourceURL: URL? {
        if let url { return url }
        if let repoFullName { return URL(string: "https://github.com/\(repoFullName)") }
        return nil
    }

    /// 给鲸/简报看的一行标题：有 owner/repo 用全名，否则用项目名
    var displayTitle: String {
        if let repoFullName, !repoFullName.isEmpty { return repoFullName }
        return name
    }
}

/// 一期内按板块（分类）聚合后的项目列表。
struct HelloGitHubCategory: Identifiable, Hashable, Codable {
    let name: String
    let projects: [HelloGitHubProject]

    var id: String { name }
}

/// 解析好的一期 HelloGitHub。
struct HelloGitHubVolume: Identifiable, Hashable, Codable {
    let volume: Int
    /// 期标题，例如「《HelloGitHub》第 128 期」
    let title: String
    let categories: [HelloGitHubCategory]
    /// 官网对应期数页面
    let sourceURL: URL?

    var id: Int { volume }

    var projects: [HelloGitHubProject] {
        categories.flatMap(\.projects)
    }

    var projectCount: Int { projects.count }

    var categoryNames: [String] {
        categories.map(\.name)
    }

    /// 关键词 / 分类检索（纯函数，鲸工具与单测共用）。
    ///
    /// - `query`：按空白拆成多个词，每个词都要命中项目名、仓库名、分类或中文简介之一（忽略大小写）。
    /// - `category`：优先按完整分类名匹配；没有完全同名的分类时退化为包含匹配。
    /// - `limit`：最多返回条数；<=0 视为不限制。
    func matching(query: String? = nil, category: String? = nil, limit: Int? = nil) -> [HelloGitHubProject] {
        let terms = (query ?? "")
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .filter { !$0.isEmpty }
        let wantedCategory = (category ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let exactCategory = categories.first {
            $0.name.compare(wantedCategory, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame
        }?.name

        let filtered = projects.filter { project in
            if !wantedCategory.isEmpty {
                if let exactCategory {
                    guard project.category == exactCategory else { return false }
                } else {
                    let matchesCategory = project.category.localizedCaseInsensitiveContains(wantedCategory)
                        || wantedCategory.localizedCaseInsensitiveContains(project.category)
                    guard matchesCategory else { return false }
                }
            }
            if terms.isEmpty { return true }
            let haystack = [
                project.name,
                project.repoFullName ?? "",
                project.category,
                project.summary
            ].joined(separator: " ")
            return terms.allSatisfy { haystack.localizedCaseInsensitiveContains($0) }
        }

        if let limit, limit > 0 {
            return Array(filtered.prefix(limit))
        }
        return filtered
    }

    /// 各分类轮流取一条，避免简报 / 精选里清一色都是同一个语言板块。
    func diverseSelection(limit: Int) -> [HelloGitHubProject] {
        guard limit > 0, !categories.isEmpty else { return [] }
        var result: [HelloGitHubProject] = []
        var cursors = Array(repeating: 0, count: categories.count)
        var progressed = true
        while result.count < limit, progressed {
            progressed = false
            for index in categories.indices {
                guard cursors[index] < categories[index].projects.count else { continue }
                result.append(categories[index].projects[cursors[index]])
                cursors[index] += 1
                progressed = true
                if result.count >= limit { break }
            }
        }
        return result
    }
}
