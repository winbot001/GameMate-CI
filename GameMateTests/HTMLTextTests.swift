import XCTest
@testable import GameMate

/// 简报正文的 HTML 清洗：GitHub 仓库描述里夹带的 `<p>`、`<a>`、`<picture>`、`<source>`、`<img>`
/// 不能原样出现在素材 / 正文里；实体要解码，链接文字要保留，图片与 srcset 噪音要丢掉。
final class HTMLTextTests: XCTestCase {
    private let githubDescription = """
    <p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="https://example.com/dark.png 1x, https://example.com/dark@2x.png 2x"><img alt="Skills" src="https://example.com/light.png" width="120"></picture></p>
    <p>Practical skills &amp; workflows for AI coding agents &mdash; updated &#39;daily&#39; &amp; &#x27;now&#x27;.</p>
    <p><a href="https://www.aihero.dev/s/skills-newsletter">Skills Newsletter</a></p>
    """

    private let noiseTokens = ["<p", "</p>", "<a ", "</a>", "<picture", "</picture>", "<source", "<img", "srcset=", "src="]

    func testPlainStripsGitHubDescriptionHTMLAndDecodesEntities() {
        let text = HTMLText.plain(githubDescription)

        for token in noiseTokens {
            XCTAssertFalse(text.contains(token), "纯文本里不应出现 \(token)：\(text)")
        }
        XCTAssertFalse(text.contains("<"))
        XCTAssertFalse(text.contains(">"))
        XCTAssertFalse(text.contains("&amp;"))
        XCTAssertFalse(text.contains("&mdash;"))
        XCTAssertFalse(text.contains("&#39;"))
        XCTAssertFalse(text.contains("example.com/dark.png"), "图片地址 / srcset 属于噪音")
        XCTAssertTrue(text.contains("Practical skills & workflows for AI coding agents — updated 'daily' & 'now'."))
        XCTAssertTrue(text.contains("Skills Newsletter"), "链接文字要保留")
    }

    func testSanitizedMarkdownTurnsAnchorsIntoClickableLinks() {
        let markdown = HTMLText.sanitizedMarkdown(githubDescription)

        for token in noiseTokens {
            XCTAssertFalse(markdown.contains(token), "Markdown 正文里不应出现 \(token)：\(markdown)")
        }
        XCTAssertTrue(markdown.contains("Practical skills & workflows for AI coding agents — updated 'daily' & 'now'."))
        XCTAssertTrue(markdown.contains("[Skills Newsletter](https://www.aihero.dev/s/skills-newsletter)"))
    }

    func testSelfLinkTextIsNotDuplicated() {
        let html = "See <a href=\"https://example.com\">https://example.com</a>."

        XCTAssertEqual(HTMLText.plain(html), "See https://example.com.")
        XCTAssertEqual(HTMLText.sanitizedMarkdown(html), "See https://example.com.")
    }

    func testImageOnlyAnchorIsDropped() {
        let html = "Before <a href=\"https://example.com\"><img alt=\"badge\" src=\"https://example.com/badge.svg\"></a> after"

        XCTAssertEqual(HTMLText.plain(html), "Before after")
        XCTAssertEqual(HTMLText.sanitizedMarkdown(html), "Before after")
    }

    func testSanitizedMarkdownPreservesCodeFenceAndExistingMarkdown() {
        let source = """
        ## 标题

        <p>Intro &amp; setup</p>
        ```html
        <div class="keep">code &amp; untouched</div>
        ```
        [打开原文](https://github.com/owner/repo)
        """
        let cleaned = HTMLText.sanitizedMarkdown(source)

        XCTAssertTrue(cleaned.contains("## 标题"))
        XCTAssertTrue(cleaned.contains("Intro & setup"))
        XCTAssertTrue(cleaned.contains("<div class=\"keep\">code &amp; untouched</div>"), "代码块里的标签不能误删")
        XCTAssertTrue(cleaned.contains("[打开原文](https://github.com/owner/repo)"))
        XCTAssertFalse(cleaned.contains("<p>"))
    }

    func testPlainKeepsComparisonsAndAutolinks() {
        XCTAssertEqual(
            HTMLText.plain("1 < 2 and 3 > 2, see <https://example.com>"),
            "1 < 2 and 3 > 2, see <https://example.com>"
        )
    }

    func testPlainStripsScriptsAndDecodesCommonEntities() {
        let html = "<html><head><SCRIPT>var a = 1;</SCRIPT></head><body><p>Hello&nbsp;world &lt;3 &amp;&amp; ok</p></body></html>"
        let text = HTMLText.plain(html)

        XCTAssertFalse(text.contains("var a"))
        XCTAssertEqual(text, "Hello world <3 && ok")
    }

    /// GitHub Trending 页面会把描述里的 HTML 转义成 `&lt;p&gt;`：解码后再剥一次标签
    func testEscapedHTMLTagsAreStrippedAfterEntityDecoding() {
        let escaped = "&lt;p&gt;Hello &amp;amp; &lt;a href=&quot;https://example.com&quot;&gt;Docs&lt;/a&gt;&lt;/p&gt;"

        XCTAssertEqual(HTMLText.plain(escaped), "Hello &amp; Docs")
        XCTAssertEqual(HTMLText.sanitizedMarkdown(escaped), "Hello &amp; [Docs](https://example.com)")
        XCTAssertEqual(
            HTMLText.plain("&amp;lt;p&amp;gt;literal&amp;lt;/p&amp;gt;"),
            "&lt;p&gt;literal&lt;/p&gt;",
            "只解码一层，不能把本来就该显示的实体再解一次"
        )
    }

    /// 简报素材在构造时就洗掉 HTML：本地汇总正文不能出现裸标签
    func testLocalMarkdownFromRawHTMLFactIsClean() {
        let fact = BriefingFact(
            id: "owner/repo",
            title: "owner/repo",
            detail: githubDescription,
            url: "https://github.com/owner/repo",
            tags: ["今天 +1,234 星", "TypeScript"]
        )
        let body = BriefingComposer.localMarkdown(
            topic: BriefingTopic(kind: .githubTrending),
            facts: [fact],
            generatedAt: Date(timeIntervalSince1970: 0)
        )

        for token in noiseTokens {
            XCTAssertFalse(body.contains(token), "本地汇总里不应出现 \(token)")
        }
        XCTAssertFalse(body.contains("&amp;"))
        XCTAssertTrue(body.contains("Practical skills & workflows for AI coding agents — updated 'daily' & 'now'."))
        XCTAssertTrue(body.contains("Skills Newsletter"))
        XCTAssertTrue(body.contains("[打开原文](https://github.com/owner/repo)"))
    }

    /// 旧版本已落盘的正文（Markdown 里夹着裸 HTML）在展示 / 导出前同样会被清洗
    func testLegacyBriefingBodyIsCleanedOnRead() {
        let item = BriefingItem(
            topicId: UUID(),
            topicTitle: "每日 GitHub 涨星 Top 3 深度拆解",
            summaryLine: "owner/repo",
            markdownBody: "## 每日 GitHub 涨星 Top 3 深度拆解\n\n" + githubDescription + "\n\n[打开原文](https://github.com/owner/repo)"
        )

        let body = item.cleanedMarkdownBody
        for token in noiseTokens {
            XCTAssertFalse(body.contains(token), "旧简报正文里不应再出现 \(token)")
        }
        XCTAssertTrue(body.contains("## 每日 GitHub 涨星 Top 3 深度拆解"))
        XCTAssertTrue(body.contains("Practical skills & workflows for AI coding agents — updated 'daily' & 'now'."))
        XCTAssertTrue(body.contains("[Skills Newsletter](https://www.aihero.dev/s/skills-newsletter)"))
    }
}
