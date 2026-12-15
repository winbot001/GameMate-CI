import XCTest
@testable import GameMate

/// GitHub 推荐卡片的主点击：自动生成带完整仓库上下文的鲸分析提问。
final class GitHubCardInteractionTests: XCTestCase {
    private let url = URL(string: "https://github.com/octocat/Hello-World")!

    func testQuestionCarriesFullRepositoryContext() {
        let question = GitHubAskQuestion.question(
            fullName: "octocat/Hello-World",
            language: "Swift",
            stars: "12,345",
            todayStars: "+678",
            summary: "一个示例仓库，用来演示 README",
            link: url
        )

        for needle in [
            "octocat/Hello-World",
            "Swift",
            "12,345",
            "678",
            "一个示例仓库",
            "https://github.com/octocat/Hello-World",
            "主要是干嘛的",
            "为什么值得关注",
            "适合什么场景"
        ] {
            XCTAssertTrue(question.contains(needle), "提问缺少：\(needle)\n\(question)")
        }
        XCTAssertFalse(question.contains("++"))
        XCTAssertFalse(question.contains("nil"))
    }

    func testQuestionToleratesMissingOptionalFields() {
        let question = GitHubAskQuestion.question(
            fullName: "acme/tool",
            language: nil,
            stars: "9",
            todayStars: nil,
            summary: nil,
            link: nil
        )
        XCTAssertTrue(question.contains("acme/tool"))
        XCTAssertTrue(question.contains("总星 9"))
        XCTAssertFalse(question.contains("今日"))
        XCTAssertFalse(question.contains("nil"))
        XCTAssertFalse(question.contains("（）"))
    }

    func testTodayStarsNormalization() {
        XCTAssertEqual(GitHubAskQuestion.normalizedTodayStars("+123"), "+123")
        XCTAssertEqual(GitHubAskQuestion.normalizedTodayStars("123"), "+123")
        XCTAssertEqual(GitHubAskQuestion.normalizedTodayStars(" +1,234★ "), "+1,234")
        XCTAssertNil(GitHubAskQuestion.normalizedTodayStars(nil))
        XCTAssertNil(GitHubAskQuestion.normalizedTodayStars("   "))
    }

    func testAskContextCarriesRepositoryIdentity() {
        let context = GitHubAskQuestion.context(
            fullName: "octocat/Hello-World",
            language: "Swift",
            stars: "12,345",
            link: url
        )
        XCTAssertEqual(context.tab, "探索")
        XCTAssertEqual(context.itemTitle, "octocat/Hello-World")
        XCTAssertEqual(context.itemURL, url)
        XCTAssertEqual(context.itemSubtitle, "Swift · ★ 12,345")
        XCTAssertTrue(context.chips.contains { $0.id == "item" })
    }
}