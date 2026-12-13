import Foundation
import Observation
import UIKit

/// 输入框上方的「刚复制的链接」轻胶囊。
///
/// 关键约束：**探测阶段绝不读粘贴板内容**。
/// 先走 iOS 16+ 的 `UIPasteboard.detectPatterns(for: [.probableWebURL])`——
/// 它只回答「里面大概有个网页链接」，不会弹系统粘贴横幅；
/// 只有用户真的点了胶囊，才去读 `UIPasteboard.general.url`，
/// 用「用户主动确认」换掉「一进页面就弹横幅」的骚扰。
///
/// 去重靠 `changeCount`：每次复制都会 +1，所以「同一份粘贴板」不需要读内容就能判断，
/// 用户点过「×」的那一份再也不会反复弹出来。
@MainActor
@Observable
final class ClipboardLinkDetector {
    /// 用户点了胶囊之后才拿得到的解读对象
    struct Suggestion: Identifiable, Equatable {
        let url: URL
        let isGitHubRepo: Bool

        var id: String { url.absoluteString }

        /// 胶囊 / 引导上的那句话
        var title: String { ClipboardLinkDetector.capsuleTitle(isGitHubRepo: isGitHubRepo) }

        /// 点下去之后填进输入框的正文
        var prompt: String { ClipboardLinkDetector.prompt(for: url, isGitHubRepo: isGitHubRepo) }
    }

    /// 上一颗已经读完、给界面做过提示的胶囊（点完之后用于文案与 toast）
    private(set) var suggestion: Suggestion?

    /// 是否要浮出那颗胶囊。**这一阶段完全不知道链接是什么。**
    private(set) var isCapsuleVisible = false

    /// 探测到的那份粘贴板版本号（不读内容、不弹横幅）
    private(set) var detectedChangeCount: Int = 0

    private let defaults: UserDefaults
    /// 本会话里已忽略的链接字符串（读到过的那几条）
    @ObservationIgnored private var ignoredURLs: Set<String> = []
    /// 已忽略的粘贴板版本号：连内容都没读就能去重
    @ObservationIgnored private var ignoredChangeCounts: Set<Int> = []

    private static let ignoredCountsKey = "gm.clipboardLink.ignoredCounts"
    private static let lastHandledCountKey = "gm.clipboardLink.handledCount"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        ignoredChangeCounts = Set(defaults.array(forKey: Self.ignoredCountsKey) as? [Int] ?? [])
    }

    // MARK: - 探测（不读内容）

    /// 回到全屏对话页 / 回到前台时调一次。
    /// 任何一步失败都只是「这次没有胶囊」，绝不弹错误、绝不阻塞界面。
    func refresh() async {
        let pasteboard = UIPasteboard.general

        let changeCount = pasteboard.changeCount
        guard changeCount > 0 else { return }
        // 这份粘贴板已经处理过（点过「×」/ 点过胶囊）：绝不再打扰
        guard changeCount != defaults.integer(forKey: Self.lastHandledCountKey) else { return }
        guard !ignoredChangeCounts.contains(changeCount) else { return }

        // 先问系统「这里像不像一个网页链接」，不读内容
        guard await Self.looksLikeWebLink(pasteboard) else { return }

        detectedChangeCount = changeCount
        isCapsuleVisible = true
    }

    // MARK: - 读取（用户点一下才走这里）

    /// 用户点了胶囊：此刻才真的读粘贴板，顺手把这一份标成已处理
    func readLink() -> Suggestion? {
        isCapsuleVisible = false
        let pasteboard = UIPasteboard.general
        let changeCount = pasteboard.changeCount

        let candidates = Self.possibleLinks(in: pasteboard)
        guard let url = candidates.first(where: { !ignoredURLs.contains($0.absoluteString) }) else {
            markHandled(changeCount: changeCount, url: nil)
            return nil
        }

        markHandled(changeCount: changeCount, url: url)
        let resolved = Suggestion(
            url: url,
            isGitHubRepo: ShareLinkHeuristics.isGitHubRepoLink(url.absoluteString)
        )
        suggestion = resolved
        return resolved
    }

    /// 用户点「×」：这一份再也不会被提起
    func dismiss() {
        isCapsuleVisible = false
        markHandled(changeCount: detectedChangeCount > 0 ? detectedChangeCount : UIPasteboard.general.changeCount, url: nil)
    }

    /// 会话切换 / 清空对话时清掉界面状态（忽略记录保留，避免重复打扰）
    func reset() {
        isCapsuleVisible = false
        suggestion = nil
        detectedChangeCount = 0
    }

    // MARK: - 状态

    private func markHandled(changeCount: Int, url: URL?) {
        if changeCount > 0 {
            ignoredChangeCounts.insert(changeCount)
            // 只留最近 40 条，别让 UserDefaults 无限长
            let recent = Array(ignoredChangeCounts.sorted().suffix(40))
            ignoredChangeCounts = Set(recent)
            defaults.set(recent, forKey: Self.ignoredCountsKey)
            defaults.set(changeCount, forKey: Self.lastHandledCountKey)
        }
        if let url {
            ignoredURLs.insert(url.absoluteString)
        }
    }

    // MARK: - 纯逻辑（可单测）

    /// 胶囊上那句话：GitHub 仓库给更具体的入口
    nonisolated static func capsuleTitle(isGitHubRepo: Bool) -> String {
        isGitHubRepo ? "深读这个 GitHub 仓库？" : "解读刚复制的链接？"
    }

    /// 点胶囊后交给模型的正文：给清任务，不写语气
    nonisolated static func prompt(for url: URL, isGitHubRepo: Bool) -> String {
        let link = url.absoluteString
        if isGitHubRepo {
            let repo = ShareLinkHeuristics.githubRepoName(link) ?? link
            return """
            深读这个 GitHub 仓库（\(repo)）：先用 github_repo_brief 拿到仓库信息与 README 再回答，说清它是做什么的、核心架构、怎么装怎么跑、适合什么场景。
            \(link)
            """
        }
        return """
        解读下面这个链接：先 fetch_url 把正文抓回来再回答，说清它讲的核心结论、支撑事实，以及需要留意的限制。
        \(link)
        """
    }

    /// 这份粘贴板里能当链接用的候选（按可信度排序）
    static func possibleLinks(in pasteboard: UIPasteboard) -> [URL] {
        var result: [URL] = []
        if let url = pasteboard.url, ShareLinkHeuristics.isWebLink(url.absoluteString) {
            result.append(url)
        }
        if let text = pasteboard.string, let url = ShareLinkHeuristics.firstLink(in: text) {
            if !result.contains(where: { $0.absoluteString == url.absoluteString }) {
                result.append(url)
            }
        }
        return result
    }

    /// 用 `detectPatterns` 问系统「这里有没有网页链接」。
    /// 这个 API 不读内容、不弹系统粘贴横幅；拿不到结论就退回 `hasURLs`（同样不弹横幅）。
    private static func looksLikeWebLink(_ pasteboard: UIPasteboard) async -> Bool {
        await withCheckedContinuation { continuation in
            pasteboard.detectPatterns(for: [\UIPasteboard.DetectedValues.probableWebURL]) { result in
                switch result {
                case .success(let patterns):
                    continuation.resume(returning: !patterns.isEmpty)
                case .failure:
                    continuation.resume(returning: pasteboard.hasURLs)
                }
            }
        }
    }
}