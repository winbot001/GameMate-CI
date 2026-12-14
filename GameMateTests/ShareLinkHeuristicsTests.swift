import XCTest
@testable import GameMate

/// 链接判定与剪贴板胶囊的纯逻辑：分享扩展、主 App、单测读的是同一套规则。
final class ShareLinkHeuristicsTests: XCTestCase {

    func testGitHubRepoLinkDetection() {
        XCTAssertTrue(ShareLinkHeuristics.isGitHubRepoLink("https://github.com/apple/swift"))
        XCTAssertTrue(ShareLinkHeuristics.isGitHubRepoLink("https://www.github.com/owner/repo"))
        XCTAssertTrue(ShareLinkHeuristics.isGitHubRepoLink("http://github.com/owner/repo.git"))
        XCTAssertTrue(ShareLinkHeuristics.isGitHubRepoLink("https://github.com/owner/repo/tree/main/Sources"))
    }

    func testGitHubNonRepoPagesAreNotRepos() {
        XCTAssertFalse(ShareLinkHeuristics.isGitHubRepoLink("https://github.com/explore"))
        XCTAssertFalse(ShareLinkHeuristics.isGitHubRepoLink("https://github.com/topics/swift"))
        XCTAssertFalse(ShareLinkHeuristics.isGitHubRepoLink("https://github.com/settings/profile"))
        XCTAssertFalse(ShareLinkHeuristics.isGitHubRepoLink("https://github.com/owner"))
    }

    func testNonGitHubHostsAreRejected() {
        XCTAssertFalse(ShareLinkHeuristics.isGitHubRepoLink("https://gitlab.com/owner/repo"))
        XCTAssertFalse(ShareLinkHeuristics.isGitHubRepoLink("https://example.com/owner/repo"))
        XCTAssertFalse(ShareLinkHeuristics.isGitHubRepoLink("not a link"))
    }

    func testRepoNameExtraction() {
        XCTAssertEqual(ShareLinkHeuristics.githubRepoName("https://github.com/apple/swift"), "apple/swift")
        XCTAssertEqual(ShareLinkHeuristics.githubRepoName("https://github.com/apple/swift.git"), "apple/swift")
        XCTAssertEqual(
            ShareLinkHeuristics.githubRepoName("https://github.com/apple/swift/tree/main/Sources"),
            "apple/swift"
        )
        XCTAssertNil(ShareLinkHeuristics.githubRepoName("https://github.com/explore"))
        XCTAssertNil(ShareLinkHeuristics.githubRepoName("https://example.com/a/b"))
    }

    func testNormalizedLinkAddsSchemeWhenMissing() {
        XCTAssertEqual(
            ShareLinkHeuristics.normalizedLink("www.apple.com/x")?.absoluteString,
            "https://www.apple.com/x"
        )
        XCTAssertNil(ShareLinkHeuristics.normalizedLink("   "))
        XCTAssertNil(ShareLinkHeuristics.normalizedLink("not a url at all"))
    }

    func testFirstLinkPicksURLOutOfSurroundingText() {
        let text = """
        鲸推荐的这篇文章
        https://example.com/post?id=7
        有空看看
        """
        XCTAssertEqual(
            ShareLinkHeuristics.firstLink(in: text)?.absoluteString,
            "https://example.com/post?id=7"
        )
    }

    func testFirstLinkReturnsNilWhenNoLink() {
        XCTAssertNil(ShareLinkHeuristics.firstLink(in: "今天没有复制任何东西"))
    }
}

/// 剪贴板胶囊的文案与提示词（真正读粘贴板的那一步不进单测，避免弹系统横幅）。
final class ClipboardLinkDetectorTests: XCTestCase {

    func testCapsuleTitleForGitHubRepo() {
        XCTAssertEqual(
            ClipboardLinkDetector.capsuleTitle(isGitHubRepo: true),
            "深读这个 GitHub 仓库？"
        )
        XCTAssertEqual(
            ClipboardLinkDetector.capsuleTitle(isGitHubRepo: false),
            "解读刚复制的链接？"
        )
    }

    func testGitHubPromptCarriesRepoAndToolHint() throws {
        let url = try XCTUnwrap(URL(string: "https://github.com/apple/swift"))
        let prompt = ClipboardLinkDetector.prompt(for: url, isGitHubRepo: true)

        XCTAssertTrue(prompt.contains("apple/swift"))
        XCTAssertTrue(prompt.contains("github_repo_brief"))
        XCTAssertTrue(prompt.contains("https://github.com/apple/swift"))
    }

    func testPlainLinkPromptUsesFetchURL() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/post"))
        let prompt = ClipboardLinkDetector.prompt(for: url, isGitHubRepo: false)

        XCTAssertTrue(prompt.contains("fetch_url"))
        XCTAssertTrue(prompt.contains("https://example.com/post"))
        XCTAssertFalse(prompt.contains("github_repo_brief"))
    }

    @MainActor
    func testDismissWithoutSuggestionIsSafe() {
        let defaults = UserDefaults(suiteName: "clipboard.tests." + UUID().uuidString)!
        let detector = ClipboardLinkDetector(defaults: defaults)
        detector.dismiss()
        XCTAssertFalse(detector.isCapsuleVisible)
        XCTAssertNil(detector.suggestion)
    }
}