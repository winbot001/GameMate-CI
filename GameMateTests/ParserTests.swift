import XCTest
@testable import GameMate

final class ParserTests: XCTestCase {

    // MARK: - RSS

    func testRSSParsesItemsLinksAndImages() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0"><channel>
        <item>
          <title>GTA 6 delayed</title>
          <link>https://example.com/a</link>
          <description><![CDATA[<p>Rockstar said &amp; confirmed.</p><img src="https://example.com/i.jpg">]]></description>
          <pubDate>Wed, 26 Nov 2026 08:00:00 +0000</pubDate>
        </item>
        <item>
          <title>Second</title>
          <link>https://example.com/b</link>
          <description>plain text</description>
        </item>
        </channel></rss>
        """

        let entries = RSSParser().parse(data: Data(xml.utf8))

        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].title, "GTA 6 delayed")
        XCTAssertEqual(entries[0].link, "https://example.com/a")
        XCTAssertTrue(entries[0].summary.contains("Rockstar said & confirmed."))
        XCTAssertEqual(entries[0].image, "https://example.com/i.jpg")
        XCTAssertNotNil(entries[0].date)
        XCTAssertEqual(entries[1].title, "Second")
    }

    func testRSSParsesAtomLinkAttribute() throws {
        let xml = """
        <feed xmlns="http://www.w3.org/2005/Atom">
          <entry>
            <title>Atom post</title>
            <link rel="alternate" href="https://example.com/atom"/>
            <updated>2026-11-26T08:00:00Z</updated>
          </entry>
        </feed>
        """

        let entries = RSSParser().parse(data: Data(xml.utf8))

        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].title, "Atom post")
        XCTAssertEqual(entries[0].link, "https://example.com/atom")
        XCTAssertNotNil(entries[0].date)
    }

    // MARK: - GitHub trending 页面

    func testTrendingParsesRepoCard() throws {
        let html = """
        <article class="Box-row">
          <h2 class="h3 lh-condensed">
            <a href="/octo/hello" data-view-component="true">
              <span class="text-normal">octo /</span>
              hello
            </a>
          </h2>
          <p class="col-9 color-fg-muted my-1 pr-4">A tiny demo repo</p>
          <div class="f6 color-fg-muted mt-2">
            <span class="d-inline-block ml-0 mr-3">
              <span itemprop="programmingLanguage">Swift</span>
            </span>
            <a href="/octo/hello/stargazers" class="Link--muted"><svg></svg>1,234</a>
            <a href="/octo/hello/forks"><svg></svg>56</a>
            <span class="d-inline-block float-sm-right"><svg></svg>321 stars today</span>
          </div>
        </article>
        """

        let repos = GitHubService.parseTrending(html)

        XCTAssertEqual(repos.count, 1)
        XCTAssertEqual(repos[0].owner, "octo")
        XCTAssertEqual(repos[0].name, "hello")
        XCTAssertEqual(repos[0].description, "A tiny demo repo")
        XCTAssertEqual(repos[0].language, "Swift")
        XCTAssertEqual(repos[0].stars, "1,234")
        XCTAssertEqual(repos[0].todayStars, "321")
    }

    func testTrendingSkipsSponsorLinks() throws {
        let html = """
        <article class="Box-row">
          <a href="/sponsors/someone" class="btn">Sponsor</a>
          <h2 class="h3 lh-condensed"><a href="/octo/hello">hello</a></h2>
          <p class="col-9 color-fg-muted my-1 pr-4">desc</p>
        </article>
        """

        let repos = GitHubService.parseTrending(html)

        XCTAssertEqual(repos.count, 1)
        XCTAssertEqual(repos[0].fullName, "octo/hello")
    }

    // MARK: - App Store 老接口

    func testAppStoreLegacyFeedEntryShape() throws {
        let json = """
        {"feed":{"entry":[
          {"im:name":{"label":"测试游戏"},
           "im:artist":{"label":"Example Studio"},
           "im:image":[{"label":"https://example.com/53.png"},{"label":"https://example.com/100.png"}],
           "id":{"label":"https://apps.apple.com/x","attributes":{"im:id":"123456"}}}
        ]}}
        """

        let items = try AppStoreRankingService.parseLegacy(Data(json.utf8), chart: .free, region: "cn")

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].rank, 1)
        XCTAssertEqual(items[0].name, "测试游戏")
        XCTAssertEqual(items[0].developer, "Example Studio")
        XCTAssertEqual(items[0].artworkURL?.absoluteString, "https://example.com/100.png")
        XCTAssertEqual(items[0].link?.absoluteString.contains("id123456"), true)
    }

    func testAppStoreLegacyFeedResultsShape() throws {
        let json = """
        {"feed":{"results":[
          {"im:name":{"label":"A"},"im:artist":{"label":"B"},"im:image":[],"id":{"attributes":{"im:id":"1"}}}
        ]}}
        """

        let items = try AppStoreRankingService.parseLegacy(Data(json.utf8), chart: .grossing, region: "us")

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].name, "A")
    }

    func testAppStoreLegacyFeedThrowsOnEmptyFeed() {
        let json = """
        {"feed":{}}
        """

        XCTAssertThrowsError(try AppStoreRankingService.parseLegacy(Data(json.utf8), chart: .free, region: "cn"))
    }

    // MARK: - Steam

    func testSteamParsesTopSellers() throws {
        let json = """
        {"top_sellers":{"items":[
          {"id":730,"name":"Counter-Strike 2","header_image":"https://cdn.example.com/730.jpg",
           "final_price":0,"original_price":0,"discount_percent":0,"currency":"CNY"}
        ]}}
        """

        let sections = try SteamService.parse(Data(json.utf8))
        let sellers = try XCTUnwrap(sections[.topSellers])

        XCTAssertEqual(sellers.count, 1)
        XCTAssertEqual(sellers[0].id, 730)
        XCTAssertEqual(sellers[0].name, "Counter-Strike 2")
        XCTAssertEqual(sellers[0].rank, 1)
        XCTAssertEqual(sellers[0].currency, "CNY")
    }

    func testSteamThrowsWhenNoKnownCategory() {
        XCTAssertThrowsError(try SteamService.parse(Data("{}".utf8)))
    }

    // MARK: - HTML 转纯文本

    func testHTMLTextStripsScriptsCaseInsensitively() {
        let html = "<html><head><SCRIPT>var a = 1;</SCRIPT></head><body><p>Hello&nbsp;world</p></body></html>"
        let text = HTMLText.plain(html)

        XCTAssertFalse(text.contains("var a"))
        XCTAssertTrue(text.contains("Hello world"))
    }
}