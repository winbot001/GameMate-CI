import Foundation

/// HelloGitHub 月刊 Markdown 解析器（纯逻辑、无网络、无 UI 依赖，便于单测与 Windows harness）。
///
/// 真实格式（`content/HelloGitHub128.md`）：
/// ```
/// # 《HelloGitHub》第 128 期
/// ## 内容
/// ### C 项目
/// 1、[astroterm](https://hellogithub.com/periodical/statistics/click?target=https://github.com/da-luce/astroterm)：中文简介。
/// <p align="center"><img src='https://raw.githubusercontent.com/...png' ...></img></p>
/// ## 赞助
/// ```
/// 只解析 `## 内容` 到下一个 `##` 之间的 `###` 分类与编号条目；
/// 图片 HTML 只提取 src 存起来、不进入简介，也不会被展示层自动加载。
enum HelloGitHubParser {

    // MARK: - 入口

    static func parse(_ markdown: String, volume: Int) -> HelloGitHubVolume {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        let rawTitle = lines.lazy.compactMap { headingText($0, level: 1) }.first
        let cleaned = rawTitle.map(cleanInline) ?? ""
        let titleNumber = parseVolumeNumber(fromTitle: cleaned)
        let resolvedVolume: Int
        if volume > 0 {
            resolvedVolume = volume
        } else if let titleNumber {
            resolvedVolume = titleNumber
        } else {
            resolvedVolume = 0
        }
        let title = cleaned.isEmpty ? "《HelloGitHub》第 \(resolvedVolume) 期" : cleaned

        let hasContentHeading = lines.contains { line in
            guard let heading = headingText(line, level: 2) else { return false }
            return heading.contains("内容")
        }

        var active = !hasContentHeading
        var inFence = false
        var currentCategory: String?
        var drafts: [Draft] = []
        var currentDraftIndex: Int?

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)

            // 旧刊里简介带代码块，代码块里的 # 注释 / 编号不能当标题或条目
            if trimmed.hasPrefix("```") {
                inFence.toggle()
                continue
            }
            if inFence { continue }

            if let heading = headingText(line, level: 2) {
                if hasContentHeading {
                    active = heading.contains("内容")
                } else if heading.contains("赞助") || heading == "声明" {
                    active = false
                }
                if !active { currentDraftIndex = nil }
                continue
            }

            if let heading = headingText(line, level: 3) {
                guard active else { continue }
                let name = cleanInline(heading)
                currentCategory = name.isEmpty ? nil : name
                currentDraftIndex = nil
                continue
            }

            guard active else { continue }
            guard !trimmed.isEmpty else { continue }

            // 图片 HTML：挂到上一条项目上，只存第一个地址
            if trimmed.contains("<img") {
                if let index = currentDraftIndex, drafts[index].imageURL == nil {
                    drafts[index].imageURL = imageURL(in: trimmed)
                }
                continue
            }
            // 其它 HTML 块 / 混排行（居中 p、表格、页脚链接等）不当作正文
            if trimmed.hasPrefix("<") { continue }
            if trimmed.range(of: "<[a-zA-Z/][^>]*>", options: .regularExpression) != nil { continue }
            if trimmed.hasPrefix("---") || trimmed.hasPrefix(">") { continue }
            if trimmed.hasPrefix("|") || trimmed.hasPrefix("![") { continue }

            // 编号条目：1、[name](url)：desc / 1. [name](url): desc
            if let parsed = parseProjectLine(trimmed) {
                let category = currentCategory ?? "未分类"
                var draft = parsed
                draft.category = category
                draft.number = draft.number > 0 ? draft.number : (drafts.last?.number ?? 0) + 1
                drafts.append(draft)
                currentDraftIndex = drafts.count - 1
                continue
            }

            // 带编号但不像项目条目的行（例如异常正文）：不接进上一条的简介
            if isNumberedLine(trimmed) {
                currentDraftIndex = nil
                continue
            }

            // 折行续写的简介：只有当前有项目、且不是列表/导航等结构行时才接上
            if let index = currentDraftIndex, let continuation = continuationText(trimmed) {
                if drafts[index].summary.isEmpty {
                    drafts[index].summary = continuation
                } else {
                    drafts[index].summary += " " + continuation
                }
            }
        }

        let projects: [HelloGitHubProject] = drafts.compactMap { draft in
            let name = cleanInline(draft.name)
            guard !name.isEmpty else { return nil }
            let resolvedURL = resolveURL(draft.rawURL)
            let repo = repoFullName(from: resolvedURL)
            let summary = cleanSummary(draft.summary)
            let category = draft.category.isEmpty ? "未分类" : draft.category
            let id = "\(resolvedVolume)-\(draft.number)-\(repo ?? name)"
            return HelloGitHubProject(
                id: id,
                number: draft.number,
                name: name,
                repoFullName: repo,
                url: resolvedURL,
                summary: summary,
                category: category,
                imageURL: draft.imageURL,
                volume: resolvedVolume
            )
        }

        // 按分类首次出现顺序聚合
        var order: [String] = []
        var buckets: [String: [HelloGitHubProject]] = [:]
        for project in projects {
            if buckets[project.category] == nil {
                order.append(project.category)
                buckets[project.category] = []
            }
            buckets[project.category]?.append(project)
        }
        let categories = order.map { name in
            HelloGitHubCategory(name: name, projects: buckets[name] ?? [])
        }

        let sourceURL: URL? = resolvedVolume > 0
            ? URL(string: "https://hellogithub.com/periodical/volume/\(resolvedVolume)")
            : nil

        return HelloGitHubVolume(
            volume: resolvedVolume,
            title: title,
            categories: categories,
            sourceURL: sourceURL
        )
    }

    // MARK: - 纯函数（单测直接用）

    /// 解析期数：`第 128 期` / `vol.128` / `volume/128`
    static func parseVolumeNumber(fromTitle text: String) -> Int? {
        firstInt(in: text, patterns: [
            "第\\s*(\\d+)\\s*期",
            "vol\\.?\\s*(\\d+)",
            "volume[/=](\\d+)"
        ])
    }

    /// 从仓库 README 里找期数最大的 `content/HelloGitHubNNN.md` 链接（README 顶部通常就是最新一期）
    static func parseLatestVolume(fromREADME text: String) -> Int? {
        let pattern = "content/HelloGitHub(\\d+)\\.md"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let numbers = regex.matches(in: text, options: [], range: range).compactMap { match -> Int? in
            guard match.numberOfRanges > 1, let sub = Range(match.range(at: 1), in: text) else { return nil }
            return Int(text[sub])
        }
        return numbers.max()
    }

    /// 从 `releases/latest` 跳转后的地址（`.../releases/tag/vol.128`）里取期数
    static func parseVolumeNumber(fromReleaseURL url: URL) -> Int? {
        let text = url.absoluteString
        return firstInt(in: text, patterns: [
            "vol\\.?(\\d+)",
            "volume/(\\d+)",
            "第\\s*(\\d+)\\s*期"
        ])
    }

    /// 解开 `target=` 参数并规范化链接：
    /// - 绝对链接直接使用（http/https）
    /// - `https://hellogithub.com/.../click?target=<urlencoded github url>` → 解出 target
    /// - `//github.com/a/b` → `https://github.com/a/b`
    /// - `/a/b` → 相对 base 解析；没有 base 时落到 `https://github.com/a/b`
    /// - `github.com/a/b` → 补 `https://`
    /// - `owner/repo` → `https://github.com/owner/repo`
    static func resolveURL(_ raw: String?, base: URL? = nil) -> URL? {
        resolveURL(raw, base: base, depth: 0)
    }

    /// 从 GitHub 仓库地址提取 `owner/repo`（非 github.com 或保留路径返回 nil）
    static func repoFullName(from url: URL?) -> String? {
        guard let url, let host = url.host?.lowercased(),
              host == "github.com" || host == "www.github.com" else {
            return nil
        }
        let parts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        guard parts.count >= 2 else { return nil }
        let owner = parts[0]
        var repo = parts[1]
        if repo.lowercased().hasSuffix(".git") { repo.removeLast(4) }
        let reserved: Set<String> = [
            "sponsors", "orgs", "topics", "settings", "login", "features",
            "about", "explore", "apps", "site", "collections", "trending",
            "periodical", "user", "marketplace", "notifications", "pulls", "issues"
        ]
        guard !owner.isEmpty, !repo.isEmpty, !reserved.contains(owner.lowercased()) else { return nil }
        return "\(owner)/\(repo)"
    }

    /// 清洗一段中文简介：去「来自 [@xxx](…) 的分享」、去 Markdown 链接/强调、去 HTML、解实体
    static func cleanSummary(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // 去掉尾部致谢（可能重复出现）
        let creditPatterns = [
            "\\s*来自\\s*\\[@[^\\]]+\\]\\([^)]*\\)\\s*的分享\\s*$",
            "\\s*来自\\s*@[^\\s，。；;,]+\\s*的分享\\s*$"
        ]
        for pattern in creditPatterns {
            text = replacing(pattern: pattern, in: text, with: "", caseInsensitive: true)
        }
        // Markdown 链接只留文字
        text = replacing(pattern: "\\[([^\\]]+)\\]\\([^)]*\\)", in: text, with: "$1", caseInsensitive: false)
        // 行内强调 / 行内代码标记
        text = text
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
        text = HTMLText.plain(text)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 内部结构

    private struct Draft {
        var number: Int
        var name: String
        var rawURL: String?
        var summary: String
        var category: String = ""
        var imageURL: URL?
    }

    // MARK: - 内部解析

    private static func headingText(_ line: String, level: Int) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let hashes = String(repeating: "#", count: level)
        guard trimmed.hasPrefix(hashes) else { return nil }
        let after = trimmed.dropFirst(level)
        guard let first = after.first, first == " " || first == "\t" else { return nil }
        // 恰好这么多个 #，不能把 ### 当成 ##
        let text = after.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !text.hasPrefix("#") else { return nil }
        return text
    }

    private static func isNumberedLine(_ line: String) -> Bool {
        line.range(of: "^\\s*(?:[-*]\\s*)?\\d+\\s*[、.．)）]", options: .regularExpression) != nil
    }

    private static func parseProjectLine(_ line: String) -> Draft? {
        // 编号前缀：1、 1. 1． 1) ，可带 - / * 列表符
        let prefixPattern = "^\\s*(?:[-*]\\s*)?(\\d+)\\s*[、.．)）]\\s*(.+)$"
        guard let regex = try? NSRegularExpression(pattern: prefixPattern),
              let match = regex.firstMatch(in: line, options: [], range: NSRange(line.startIndex..<line.endIndex, in: line)),
              let numberRange = Range(match.range(at: 1), in: line),
              let restRange = Range(match.range(at: 2), in: line),
              let number = Int(line[numberRange]) else {
            return nil
        }
        let rest = String(line[restRange]).trimmingCharacters(in: .whitespaces)
        guard !rest.isEmpty else { return nil }

        // 至少得像一条推荐：Markdown 链接、裸链接，或带冒号说明
        let linkPattern = "\\[([^\\]]+)\\]\\(\\s*<?([^)\\s>]+)>?(?:\\s+\"[^\"]*\")?\\s*\\)"
        if let linkRegex = try? NSRegularExpression(pattern: linkPattern),
           let link = linkRegex.firstMatch(in: rest, options: [], range: NSRange(rest.startIndex..<rest.endIndex, in: rest)),
           let nameRange = Range(link.range(at: 1), in: rest),
           let urlRange = Range(link.range(at: 2), in: rest),
           let restEnd = Range(link.range, in: rest)?.upperBound {
            let name = String(rest[nameRange])
            let rawURL = String(rest[urlRange])
            let tail = String(rest[restEnd...])
            return Draft(
                number: number,
                name: name,
                rawURL: rawURL,
                summary: stripLeadingSeparator(tail),
                category: "",
                imageURL: nil
            )
        }

        // 没写成 Markdown 链接：直接给 GitHub 链接或其它 URL
        let urlPattern = "https?://[^\\s)）]+"
        if let urlRegex = try? NSRegularExpression(pattern: urlPattern),
           let urlMatch = urlRegex.firstMatch(in: rest, options: [], range: NSRange(rest.startIndex..<rest.endIndex, in: rest)),
           let urlRange = Range(urlMatch.range, in: rest) {
            let rawURL = String(rest[urlRange])
            let tail = String(rest[..<urlRange.lowerBound])
            let after = String(rest[urlRange.upperBound...])
            // 形如「[name]：desc https://…」或「name：desc」
            let colonParts = splitAtFirstColon(tail)
            var name = colonParts?.head ?? tail
            var summary = colonParts?.tail ?? ""
            if name.trimmingCharacters(in: .whitespaces).isEmpty, !after.isEmpty {
                summary = stripLeadingSeparator(after)
            } else if !summary.isEmpty {
                let extra = stripLeadingSeparator(after)
                if !extra.isEmpty { summary += " " + extra }
            }
            if name.trimmingCharacters(in: .whitespaces).isEmpty {
                name = rawURL
            }
            return Draft(
                number: number,
                name: name,
                rawURL: rawURL,
                summary: summary,
                category: "",
                imageURL: nil
            )
        }

        // 完全没链接但带冒号：可能是异常/相对引用；保留为无链接条目
        guard let colon = splitAtFirstColon(rest), !colon.head.trimmingCharacters(in: .whitespaces).isEmpty else {
            return nil
        }
        return Draft(
            number: number,
            name: colon.head,
            rawURL: nil,
            summary: colon.tail,
            category: "",
            imageURL: nil
        )
    }

    private static func splitAtFirstColon(_ text: String) -> (head: String, tail: String)? {
        let pattern = "^([^：:]+)[：:]\\s*(.*)$"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, options: [], range: NSRange(text.startIndex..<text.endIndex, in: text)),
              let headRange = Range(match.range(at: 1), in: text),
              let tailRange = Range(match.range(at: 2), in: text) else {
            return nil
        }
        return (String(text[headRange]), String(text[tailRange]))
    }

    private static func stripLeadingSeparator(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let first = result.first, first == "：" || first == ":" || first == "-" || first == "—" || first == "–" || first == " " || first == "\t" {
            result.removeFirst()
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func continuationText(_ line: String) -> String? {
        // 页脚 / 导航 / 列表项不接进简介
        if line.hasPrefix("-") || line.hasPrefix("*") || line.hasPrefix("+") { return nil }
        if line.contains("『上一期』") || line.contains("『下一期』") || line.contains("反馈和建议") { return nil }
        if line.contains("](") { return nil }
        if line.hasPrefix("!") || line.hasPrefix("#") || line.hasPrefix("`") { return nil }
        let cleaned = cleanSummary(line)
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func imageURL(in line: String) -> URL? {
        let pattern = "<img[^>]*\\bsrc\\s*=\\s*[\"']([^\"']+)[\"']"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        guard let match = regex.firstMatch(in: line, options: [], range: range),
              match.numberOfRanges > 1,
              let sub = Range(match.range(at: 1), in: line) else {
            return nil
        }
        let raw = cleanInline(String(line[sub]))
        guard let url = resolveURL(raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        return url
    }

    private static func cleanInline(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Markdown 链接只留文字
        text = replacing(pattern: "\\[([^\\]]+)\\]\\([^)]*\\)", in: text, with: "$1", caseInsensitive: false)
        // 只剩方括号的名称（例如「[项目名]：简介」里的项目名）去掉方括号
        text = replacing(pattern: "^\\[([^\\]]+)\\]$", in: text, with: "$1", caseInsensitive: false)
        text = text
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "*", with: "")
        text = HTMLText.plain(text)
        // 去掉包裹的《》外的空白与多余的 #
        return text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "#")))
    }

    private static func resolveURL(_ raw: String?, base: URL?, depth: Int) -> URL? {
        guard depth < 4, let raw else { return nil }
        var text = HTMLText.decodeEntities(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !text.isEmpty else { return nil }
        // 点击统计 / 跳转链接：优先取 target=
        if let target = targetParameter(in: text) {
            if let resolved = resolveURL(target, base: base, depth: depth + 1) {
                return resolved
            }
        }
        if text.hasPrefix("//") {
            text = "https:" + text
        }
        if let url = URL(string: text),
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            return url
        }
        // 其它协议（mailto: / javascript: 等）一律拒绝：不能落到下面的「裸域名」分支
        // 被拼成 https://mailto:someone@example.com 这种可解析的地址。
        if let colon = text.firstIndex(of: ":") {
            let prefix = String(text[..<colon])
            let rest = text[text.index(after: colon)...]
            let looksLikeScheme = prefix.range(
                of: "^[A-Za-z][A-Za-z0-9+.-]*$",
                options: .regularExpression
            ) != nil
            let looksLikeHostPort = rest.first?.isNumber == true
            if looksLikeScheme && !looksLikeHostPort { return nil }
        }
        if text.hasPrefix("/") {
            if let base, let resolved = URL(string: text, relativeTo: base)?.absoluteURL,
               let scheme = resolved.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                return resolved
            }
            return URL(string: "https://github.com" + text)
        }
        // 无 scheme 的域名，例如 github.com/owner/repo
        if text.contains("."), !text.contains(" ") {
            if let url = URL(string: "https://" + text),
               let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                return url
            }
        }
        // 裸 owner/repo
        if text.range(of: "^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", options: .regularExpression) != nil {
            return URL(string: "https://github.com/" + text)
        }
        if let base, let resolved = URL(string: text, relativeTo: base)?.absoluteURL {
            return resolved
        }
        return nil
    }

    private static func targetParameter(in raw: String) -> String? {
        if let components = URLComponents(string: raw),
           let item = components.queryItems?.first(where: { $0.name.lowercased() == "target" }),
           let value = item.value, !value.isEmpty {
            return value
        }
        // URLComponents 解析失败时退回正则
        let pattern = "[?&]target=([^&#]+)"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: raw, options: [], range: NSRange(raw.startIndex..<raw.endIndex, in: raw)),
              match.numberOfRanges > 1,
              let sub = Range(match.range(at: 1), in: raw) else {
            return nil
        }
        let encoded = String(raw[sub]).replacingOccurrences(of: "+", with: " ")
        return encoded.removingPercentEncoding ?? encoded
    }

    private static func firstInt(in text: String, patterns: [String]) -> Int? {
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            if let match = regex.firstMatch(in: text, options: [], range: range),
               match.numberOfRanges > 1,
               let sub = Range(match.range(at: 1), in: text),
               let value = Int(text[sub]) {
                return value
            }
        }
        return nil
    }

    private static func replacing(pattern: String, in text: String, with template: String, caseInsensitive: Bool) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : []) else {
            return text
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }
}
