import Foundation

/// 链接判定的唯一来源：分享扩展、剪贴板胶囊、主 App 三处共用同一套规则。
///
/// 全部是纯函数，输入字符串输出布尔 / 解析结果，方便单测直接覆盖，
/// 也保证「分享面板认为这是 GitHub 仓库」和「剪贴板胶囊认为是同一个仓库」口径一致。
enum ShareLinkHeuristics {
    /// GitHub 上不是仓库的一级路径：`/explore`、`/settings` 这些不能当仓库深读
    static let reservedGitHubRoots: Set<String> = [
        "explore", "topics", "trending", "settings", "notifications",
        "marketplace", "sponsors", "features", "about", "login", "signup",
        "pulls", "issues", "orgs", "users", "search", "collections",
        "new", "codespaces", "dashboard", "account", "apps", "pricing"
    ]

    /// GitHub 仓库地址：`https://github.com/owner/repo`（允许 github.com / www.github.com）
    static func isGitHubRepoLink(_ raw: String) -> Bool {
        githubRepoName(raw) != nil
    }

    /// `owner/repo`；带 `.git` 后缀或多余路径段（`/tree/main/x`）也能取到仓库名
    static func githubRepoName(_ raw: String) -> String? {
        guard let components = components(of: raw),
              let host = components.host?.lowercased(),
              host == "github.com" || host == "www.github.com" else {
            return nil
        }
        let segments = components.path
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
        guard segments.count >= 2 else { return nil }

        let owner = segments[0]
        guard !reservedGitHubRoots.contains(owner.lowercased()) else { return nil }

        var repo = segments[1]
        if repo.hasSuffix(".git") { repo = String(repo.dropLast(4)) }
        guard !owner.isEmpty, !repo.isEmpty else { return nil }
        return owner + "/" + repo
    }

    /// http / https 且带 host 的绝对链接
    static func isWebLink(_ raw: String) -> Bool {
        guard let components = components(of: raw) else { return false }
        guard let host = components.host, !host.isEmpty else { return false }
        return true
    }

    /// 去掉首尾空白；缺协议头时补 `https://` 再试一次。解析不出就是 nil。
    static func normalizedLink(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" "), !trimmed.contains("\n") else { return nil }
        if isWebLink(trimmed), let url = URL(string: trimmed) { return url }
        let prefixed = "https://" + trimmed
        if isWebLink(prefixed), let url = URL(string: prefixed) { return url }
        return nil
    }

    /// 从一大段文字里挑出第一个链接（系统粘贴板经常给「标题 + 链接」两行）
    static func firstLink(in text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let direct = normalizedLink(trimmed) { return direct }

        let pieces = trimmed.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        for piece in pieces {
            if let url = normalizedLink(String(piece)) { return url }
        }
        return nil
    }

    private static func components(of raw: String) -> URLComponents? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // 链接识别只接受 ASCII：避免把「今晚早点睡」这类中文句子补成 https:// 后当成 punycode 主机
        guard trimmed.unicodeScalars.allSatisfy({ $0.isASCII }) else { return nil }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)
    }
}