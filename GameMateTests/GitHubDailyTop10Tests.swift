import XCTest
@testable import GameMate

/// GitHub 每日涨星 Top 10：今日星数解析、排序、截断与 HTML 解析。
final class GitHubDailyTop10Tests: XCTestCase {
    private func repo(_ name: String, today: String?) -> TrendingRepo {
        TrendingRepo(
            owner: "octo",
            name: name,
            description: "desc-\(name)",
            language: "Swift",
            stars: "1,000",
            todayStars: today,
            url: URL(string: "https://github.com/octo/\(name)"),
            todayCount: GitHubService.todayStarCount(from: today)
        )
    }

    func testTodayStarCountParsing() {
        XCTAssertEqual(GitHubService.todayStarCount(from: "812 stars today"), 812)
        XCTAssertEqual(GitHubService.todayStarCount(from: "1,234"), 1234)
        XCTAssertEqual(GitHubService.todayStarCount(from: "+56 ★"), 56)
        XCTAssertNil(GitHubService.todayStarCount(from: nil))
        XCTAssertNil(GitHubService.todayStarCount(from: ""))
        XCTAssertNil(GitHubService.todayStarCount(from: "no numbers here"))
    }

    /// 按今日新增星数降序；缺今日星数的排最后；同分保持原顺序
    func testTopDailySortsAndKeepsMissingLast() {
        let repos = [
            repo("a", today: "12"),
            repo("b", today: "999"),
            repo("c", today: nil),
            repo("d", today: "350"),
            repo("e", today: "12")
        ]
        let top = GitHubService.topDaily(repos, limit: 10)
        XCTAssertEqual(top.map(\.name), ["b", "d", "a", "e", "c"])
    }

    /// 固定截断到 10 条，且取涨星最多的 10 个
    func testTopDailyLimitsToTen() {
        let repos = (1...15).map { repo("r\($0)", today: "\($0)") }
        let top = GitHubService.topDaily(repos, limit: 10)
        XCTAssertEqual(top.count, 10)
        XCTAssertEqual(top.first?.name, "r15")
        XCTAssertEqual(top.last?.name, "r6")
    }

    func testTopDailyHandlesEmptyAndZeroLimit() {
        XCTAssertTrue(GitHubService.topDaily([]).isEmpty)
        let repos = [repo("a", today: "1")]
        XCTAssertTrue(GitHubService.topDaily(repos, limit: 0).isEmpty)
    }

    /// 解析真实 Trending HTML 结构：仓库名 / 描述 / 语言 / 星数 / 今日涨星
    func testParseTrendingExtractsDailyGrowth() {
        let html = """
        <article class="Box-row">
          <h2><a href="/octo/hello">hello</a></h2>
          <p class="col-9">A tiny demo</p>
          <span itemprop="programmingLanguage">Swift</span>
          <a href="/octo/hello/stargazers">1,234</a>
          <span class="float-sm-right">812 stars today</span>
        </article>
        """
        let repos = GitHubService.parseTrending(html)
        XCTAssertEqual(repos.count, 1)
        guard let first = repos.first else { return XCTFail("解析失败") }
        XCTAssertEqual(first.fullName, "octo/hello")
        XCTAssertEqual(first.description, "A tiny demo")
        XCTAssertEqual(first.language, "Swift")
        XCTAssertEqual(first.stars, "1,234")
        XCTAssertEqual(first.todayStars, "812")
        XCTAssertEqual(first.todayCount, 812)
    }

    /// HTML 里没有今日涨星时也要能解析，排到后面而不是丢弃
    func testParseTrendingWithoutGrowthStillKeepsRepo() {
        let html = """
        <article class="Box-row">
          <h2><a href="/octo/nostar">nostar</a></h2>
        </article>
        """
        let repos = GitHubService.parseTrending(html)
        XCTAssertEqual(repos.count, 1)
        XCTAssertNil(repos.first?.todayCount)
        XCTAssertEqual(GitHubService.topDaily(repos).count, 1)
    }

    /// Search API 的 description 可能自带 HTML 标签：解析后必须是干净的纯文本
    func testParseSearchReposStripsRawHTMLDescription() throws {
        let json = """
        {"items":[{"full_name":"octo/skills","html_url":"https://github.com/octo/skills","description":"<p>Practical skills &amp; workflows for AI coding agents</p><picture><source media='(prefers-color-scheme: dark)' srcset='https://example.com/dark.png'><img alt='Skills' src='https://example.com/light.png'></picture><p><a href='https://www.aihero.dev/s/skills-newsletter'>Skills Newsletter</a></p>","language":"TypeScript","stargazers_count":42}]}
        """
        let repos = try GitHubService.parseSearchRepos(Data(json.utf8))
        XCTAssertEqual(repos.count, 1)
        let description = try XCTUnwrap(repos.first?.description)

        for token in ["<p", "<a ", "<picture", "<source", "<img", "srcset=", "src=", "&amp;"] {
            XCTAssertFalse(description.contains(token), "仓库描述里不应出现 \(token)：\(description)")
        }
        XCTAssertTrue(description.contains("Practical skills & workflows for AI coding agents"))
        XCTAssertTrue(description.contains("Skills Newsletter"))
    }
}
