import XCTest
@testable import GameMate

/// 已下线的日榜不再提供入口，普通仓库搜索仍可用。
final class GitHubDailyTop10Tests: XCTestCase {
    func testRemovedSourceCannotBeRescheduled() throws {
        let data = Data(#"{"kind":"githubTrending","isEnabled":true}"#.utf8)
        var topic = try JSONDecoder().decode(BriefingTopic.self, from: data)
        XCTAssertFalse(topic.isEnabled)
        XCTAssertFalse(BriefingTopicKind.allCases.contains(topic.kind))
        topic.isEnabled = true // 模拟旧版备份尝试重新启用
        XCTAssertNil(BriefingRules.nextRunDate(topics: [topic], now: Date(), generatedToday: []))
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
