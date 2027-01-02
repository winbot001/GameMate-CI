import XCTest
@testable import GameMate

/// HelloGitHub 月刊解析、链接解码、检索、缓存降级与接入点的契约测试。
/// 夹具 `Fixtures/HelloGitHub128.sample.md` 取自 521xueweihan/HelloGitHub 真实一期（第 128 期）的节选。
final class HelloGitHubTests: XCTestCase {

    // MARK: - 夹具

    private func fixtureText() throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
        let url = root.appendingPathComponent("Fixtures/HelloGitHub128.sample.md")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func fixtureVolume() throws -> HelloGitHubVolume {
        let text = try fixtureText()
        return HelloGitHubParser.parse(text, volume: 128)
    }

    // MARK: - 真实片段：期数 / 分类 / 项目

    func testParseRealFixtureTitleAndCategories() throws {
        let volume = try fixtureVolume()
        XCTAssertEqual(volume.volume, 128)
        XCTAssertEqual(volume.title, "《HelloGitHub》第 128 期")
        XCTAssertEqual(
            volume.categories.map(\.name),
            ["C 项目", "C# 项目", "C++ 项目", "Go 项目", "Skills", "Swift 项目", "其它"]
        )
        XCTAssertEqual(volume.projectCount, 13)
        XCTAssertEqual(volume.sourceURL?.absoluteString, "https://hellogithub.com/periodical/volume/128")
    }

    func testParseRealFixtureProjectFieldsAndTargetDecoding() throws {
        let volume = try fixtureVolume()
        let first = try XCTUnwrap(volume.categories.first?.projects.first)
        XCTAssertEqual(first.number, 1)
        XCTAssertEqual(first.name, "astroterm")
        XCTAssertEqual(first.category, "C 项目")
        XCTAssertEqual(first.volume, 128)
        XCTAssertEqual(first.repoFullName, "da-luce/astroterm")
        // 点击统计链接里的 target= 被解成真实 GitHub 地址
        XCTAssertEqual(first.url?.absoluteString, "https://github.com/da-luce/astroterm")
        XCTAssertEqual(first.sourceURL?.absoluteString, "https://github.com/da-luce/astroterm")
        XCTAssertTrue(first.summary.hasPrefix("终端里的天文馆。"))
        XCTAssertTrue(first.summary.contains("ASCII"))
        // 图片 HTML 不进简介，只存地址
        XCTAssertFalse(first.summary.contains("<img"))
        XCTAssertFalse(first.summary.contains("<p"))
        XCTAssertEqual(
            first.imageURL?.absoluteString,
            "https://raw.githubusercontent.com/521xueweihan/img5/main/hellogithub/128/654385890.png"
        )
        XCTAssertEqual(first.id, "128-1-da-luce/astroterm")
    }

    func testParseRealFixtureStripsCreditsAndKeepsOtherCategories() throws {
        let volume = try fixtureVolume()
        let projects = volume.projects

        let disc = try XCTUnwrap(projects.first { $0.name == "DiscImageStudio" })
        XCTAssertEqual(disc.category, "C# 项目")
        XCTAssertEqual(disc.repoFullName, "JiaFeiMiao-K-Cat/DiscImageStudio")
        XCTAssertEqual(disc.url?.absoluteString, "https://github.com/JiaFeiMiao-K-Cat/DiscImageStudio")
        XCTAssertFalse(disc.summary.contains("来自"))
        XCTAssertFalse(disc.summary.contains("@卡诺"))
        XCTAssertFalse(disc.summary.contains("](http"))
        XCTAssertFalse(disc.summary.contains("分享"))

        let gameStudios = try XCTUnwrap(projects.first { $0.name == "Claude-Code-Game-Studios" })
        XCTAssertEqual(gameStudios.category, "Skills")
        XCTAssertEqual(gameStudios.number, 24)
        XCTAssertEqual(gameStudios.repoFullName, "Donchitos/Claude-Code-Game-Studios")

        let swift = try XCTUnwrap(projects.first { $0.name == "esp32-iphone-agent" })
        XCTAssertEqual(swift.category, "Swift 项目")
        XCTAssertEqual(swift.repoFullName, "onehumanbeing/esp32-iphone-agent")

        let other = try XCTUnwrap(projects.first { $0.name == "swarm-cursors" })
        XCTAssertEqual(other.category, "其它")
        XCTAssertEqual(other.repoFullName, "DhvanilPatel/swarm-cursors")
    }

    /// `## 赞助`、页脚链接、README 声明都不算项目
    func testParseRealFixtureIgnoresSponsorAndFooter() throws {
        let volume = try fixtureVolume()
        let names = volume.projects.map(\.name)
        for banned in ["UCloud", "OpenIM-Server", "ucloud", "serpapi", "rustfs"] {
            XCTAssertFalse(names.contains { $0.localizedCaseInsensitiveContains(banned) }, "赞助区不该进项目：\(banned)")
        }
        XCTAssertFalse(volume.projects.contains { $0.summary.contains("来！推荐开源项目") })
        XCTAssertFalse(volume.projects.contains { $0.summary.contains("『上一期』") })
        XCTAssertFalse(volume.projects.contains { $0.summary.contains("反馈和建议") })
    }

    // MARK: - 链接解码与相对 / 绝对链接

    func testResolveURLDecodesEncodedTargetParameter() {
        let raw = "https://hellogithub.com/periodical/statistics/click?target=https%3A%2F%2Fgithub.com%2Fowner%2Frepo"
        let url = HelloGitHubParser.resolveURL(raw)
        XCTAssertEqual(url?.absoluteString, "https://github.com/owner/repo")
        XCTAssertEqual(HelloGitHubParser.repoFullName(from: url), "owner/repo")
    }

    func testResolveURLDecodesTargetWithQueryAndEntities() {
        let raw = "https://hellogithub.com/periodical/statistics/click?target=https%3A%2F%2Fgithub.com%2Fowner%2Frepo%3Ftab%3Dreadme&amp;utm=1"
        let url = HelloGitHubParser.resolveURL(raw)
        XCTAssertEqual(url?.absoluteString, "https://github.com/owner/repo?tab=readme")
        XCTAssertEqual(HelloGitHubParser.repoFullName(from: url), "owner/repo")
    }

    func testResolveURLAcceptsDirectGitHubLinkWithoutTarget() {
        XCTAssertEqual(
            HelloGitHubParser.resolveURL("https://github.com/apple/swift")?.absoluteString,
            "https://github.com/apple/swift"
        )
        XCTAssertEqual(
            HelloGitHubParser.repoFullName(from: URL(string: "https://github.com/apple/swift.git")),
            "apple/swift"
        )
    }

    func testResolveURLHandlesRelativeProtocolAndBareLinks() {
        // 相对路径：有 base 走 base，没有 base 落到 github.com
        XCTAssertEqual(
            HelloGitHubParser.resolveURL("/owner/repo", base: URL(string: "https://hellogithub.com/periodical/volume/128"))?.absoluteString,
            "https://hellogithub.com/owner/repo"
        )
        XCTAssertEqual(
            HelloGitHubParser.resolveURL("/owner/repo")?.absoluteString,
            "https://github.com/owner/repo"
        )
        // 协议相对
        XCTAssertEqual(
            HelloGitHubParser.resolveURL("//github.com/owner/repo")?.absoluteString,
            "https://github.com/owner/repo"
        )
        // 无 scheme 域名
        XCTAssertEqual(
            HelloGitHubParser.resolveURL("github.com/owner/repo")?.absoluteString,
            "https://github.com/owner/repo"
        )
        // 裸 owner/repo
        XCTAssertEqual(
            HelloGitHubParser.resolveURL("owner/repo")?.absoluteString,
            "https://github.com/owner/repo"
        )
        // 非 http 协议拒绝
        XCTAssertNil(HelloGitHubParser.resolveURL("javascript:alert(1)"))
        XCTAssertNil(HelloGitHubParser.resolveURL("mailto:someone@example.com"))
        XCTAssertNil(HelloGitHubParser.resolveURL(""))
        XCTAssertNil(HelloGitHubParser.resolveURL("   "))
        XCTAssertNil(HelloGitHubParser.resolveURL(nil))
    }

    func testRepoFullNameRejectsNonRepoURLs() {
        XCTAssertNil(HelloGitHubParser.repoFullName(from: URL(string: "https://hellogithub.com/periodical/volume/128")))
        XCTAssertNil(HelloGitHubParser.repoFullName(from: URL(string: "https://github.com/owner")))
        XCTAssertNil(HelloGitHubParser.repoFullName(from: URL(string: "https://github.com/sponsors/foo")))
        XCTAssertNil(HelloGitHubParser.repoFullName(from: URL(string: "https://github.com/topics/swift")))
        XCTAssertNil(HelloGitHubParser.repoFullName(from: nil))
    }

    // MARK: - Markdown 变体

    func testParseProjectLineWithoutTargetUsesDirectGitHubLink() {
        let markdown = """
        # 《HelloGitHub》第 99 期
        ## 内容
        ### Go 项目
        1、[direct-link](https://github.com/acme/tool)：直接给 GitHub 链接的项目。
        """
        let volume = HelloGitHubParser.parse(markdown, volume: 99)
        let project = volume.projects.first
        XCTAssertEqual(project?.name, "direct-link")
        XCTAssertEqual(project?.url?.absoluteString, "https://github.com/acme/tool")
        XCTAssertEqual(project?.repoFullName, "acme/tool")
        XCTAssertEqual(project?.summary, "直接给 GitHub 链接的项目。")
        XCTAssertEqual(project?.category, "Go 项目")
    }

    func testParseProjectLineWithRelativeAndBareLinks() {
        let markdown = """
        # 《HelloGitHub》第 100 期
        ## 内容
        ### Python 项目
        1、[relative](//github.com/acme/one)：协议相对链接。
        2、[bare](acme/two)：裸 owner/repo。
        3、[domain](github.com/acme/three)：无 scheme 的域名链接。
        """
        let volume = HelloGitHubParser.parse(markdown, volume: 100)
        XCTAssertEqual(volume.projects.map(\.url?.absoluteString), [
            "https://github.com/acme/one",
            "https://github.com/acme/two",
            "https://github.com/acme/three"
        ])
        XCTAssertEqual(volume.projects.map(\.repoFullName), ["acme/one", "acme/two", "acme/three"])
    }

    func testParseProjectLineWithoutColonOrLinkIsIgnored() {
        let markdown = """
        # 《HelloGitHub》第 101 期
        ## 内容
        ### Rust 项目
        1、[ok](https://github.com/acme/ok): 半角冒号也认。
        2、这不是一条项目，只是普通正文
        3、[English](https://github.com/acme/en): Colon with 中文 desc.
        """
        let volume = HelloGitHubParser.parse(markdown, volume: 101)
        XCTAssertEqual(volume.projects.map(\.name), ["ok", "English"])
        XCTAssertEqual(volume.projects.first?.summary, "半角冒号也认。")
        XCTAssertEqual(volume.projects.last?.summary, "Colon with 中文 desc.")
    }

    func testParseProjectLineWithoutAnyLinkStillKeepsNameAndSummary() {
        let markdown = """
        # 《HelloGitHub》第 102 期
        ## 内容
        ### 其它
        1、[无地址项目]：只在正文里提了一句，没有链接。
        """
        let volume = HelloGitHubParser.parse(markdown, volume: 102)
        let project = volume.projects.first
        XCTAssertEqual(project?.name, "无地址项目")
        XCTAssertNil(project?.url)
        XCTAssertNil(project?.repoFullName)
        XCTAssertEqual(project?.summary, "只在正文里提了一句，没有链接。")
    }

    func testParseSkipsCodeFencesAndWrappedSummaries() {
        let markdown = """
        # 《HelloGitHub》第 90 期
        ## 内容
        ### C++ 项目
        5、[duckdb](https://hellogithub.com/periodical/statistics/click?target=https://github.com/duckdb/duckdb)：一款类似 SQLite 的分析型数据库。
        ```
        # 不是标题
        1、[fake](https://github.com/fake/fake)：代码块里的内容不算
        ```
        6、[wrapped](https://github.com/acme/wrapped)：第一行简介
        第二行接着写。
        ### 其它
        7、[last](https://github.com/acme/last)：最后一条。
        """
        let volume = HelloGitHubParser.parse(markdown, volume: 90)
        XCTAssertEqual(volume.projects.map(\.name), ["duckdb", "wrapped", "last"])
        XCTAssertEqual(volume.categories.map(\.name), ["C++ 项目", "其它"])
        XCTAssertEqual(volume.projects[1].summary, "第一行简介 第二行接着写。")
        XCTAssertEqual(volume.projects[2].number, 7)
    }

    func testParseHandlesCRLFAndTrailingSpaces() {
        let markdown = "# 《HelloGitHub》第 88 期\r\n## 内容\r\n### Go 项目\r\n1、[crlf](https://github.com/acme/crlf)：带 CRLF 的简介。  \r\n\r\n<p align=\"center\"><img src='https://example.com/a.png'></p>\r\n"
        let volume = HelloGitHubParser.parse(markdown, volume: 88)
        XCTAssertEqual(volume.volume, 88)
        XCTAssertEqual(volume.projects.count, 1)
        XCTAssertEqual(volume.projects.first?.summary, "带 CRLF 的简介。")
        XCTAssertEqual(volume.projects.first?.imageURL?.absoluteString, "https://example.com/a.png")
    }

    // MARK: - 空 / 异常输入

    func testParseEmptyAndMalformedInputsDoNotCrash() {
        XCTAssertEqual(HelloGitHubParser.parse("", volume: 128).projects.count, 0)
        XCTAssertEqual(HelloGitHubParser.parse("   \n\n  ", volume: 0).volume, 0)
        XCTAssertEqual(HelloGitHubParser.parse("just plain text", volume: 12).projects.count, 0)
        XCTAssertEqual(HelloGitHubParser.parse("### 只有分类\n没有标题", volume: 5).projects.count, 0)
        XCTAssertEqual(HelloGitHubParser.parse("1、[no heading](https://github.com/a/b)：没有标题也应能解析", volume: 7).projects.first?.category, "未分类")
        XCTAssertEqual(HelloGitHubParser.parse("# 没有期数标题\n## 内容\n### 其它\n1、[a](https://github.com/a/b)：说明", volume: 0).volume, 0)
    }

    func testParseVolumeNumberSources() {
        XCTAssertEqual(HelloGitHubParser.parseVolumeNumber(fromTitle: "《HelloGitHub》第 128 期"), 128)
        XCTAssertEqual(HelloGitHubParser.parseVolumeNumber(fromTitle: "HelloGitHub 第 9 期"), 9)
        XCTAssertEqual(HelloGitHubParser.parseVolumeNumber(fromTitle: "vol.128"), 128)
        XCTAssertNil(HelloGitHubParser.parseVolumeNumber(fromTitle: "HelloGitHub"))
        XCTAssertEqual(
            HelloGitHubParser.parseVolumeNumber(fromReleaseURL: URL(string: "https://github.com/521xueweihan/HelloGitHub/releases/tag/vol.128")!),
            128
        )
        XCTAssertEqual(
            HelloGitHubParser.parseVolumeNumber(fromReleaseURL: URL(string: "https://hellogithub.com/periodical/volume/128")!),
            128
        )
        XCTAssertNil(HelloGitHubParser.parseVolumeNumber(fromReleaseURL: URL(string: "https://github.com/521xueweihan/HelloGitHub/releases/latest")!))
    }

    func testParseLatestVolumeFromREADME() {
        let readme = """
        | [第 128 期](/content/HelloGitHub128.md) | [第 127 期](/content/HelloGitHub127.md) | [第 126 期](/content/HelloGitHub126.md) |
        | [第 9 期](/content/HelloGitHub9.md) |
        """
        XCTAssertEqual(HelloGitHubParser.parseLatestVolume(fromREADME: readme), 128)
        XCTAssertNil(HelloGitHubParser.parseLatestVolume(fromREADME: "no links here"))
        XCTAssertNil(HelloGitHubParser.parseLatestVolume(fromREADME: ""))
    }

    // MARK: - 简介清洗

    func testCleanSummaryStripsCreditsLinksHTMLAndMarkdown() {
        XCTAssertEqual(
            HelloGitHubParser.cleanSummary("一款工具。来自 [@卡诺](https://hellogithub.com/user/abc) 的分享"),
            "一款工具。"
        )
        XCTAssertEqual(
            HelloGitHubParser.cleanSummary("支持 **Markdown** 与 `code`，见 [文档](https://example.com)。"),
            "支持 Markdown 与 code，见 文档。"
        )
        XCTAssertEqual(
            HelloGitHubParser.cleanSummary("A &amp; B<br>第二行"),
            "A & B 第二行"
        )
        XCTAssertEqual(HelloGitHubParser.cleanSummary("   "), "")
    }

    // MARK: - 期数检索 / 分类筛选 / 均衡挑选

    func testMatchingByQueryNameRepoCategoryAndSummary() throws {
        let volume = try fixtureVolume()
        XCTAssertEqual(volume.matching(query: "wireshark").map(\.name), ["wireshark"])
        XCTAssertEqual(volume.matching(query: "Ciao1019/ArcMD").map(\.name), ["ArcMD"])
        XCTAssertEqual(volume.matching(query: "astr").map(\.name), ["astroterm"])
        XCTAssertEqual(volume.matching(query: "AI").map(\.name).contains("BrimDeck"), true)
        XCTAssertEqual(volume.matching(query: "astroterm 终端").map(\.name), ["astroterm"])
        XCTAssertTrue(volume.matching(query: "不存在的关键词xyz").isEmpty)
    }

    func testMatchingByCategoryExactAndFallback() throws {
        let volume = try fixtureVolume()
        XCTAssertEqual(volume.matching(category: "Go 项目").map(\.name), ["ArcMD"])
        XCTAssertEqual(volume.matching(category: "go 项目").map(\.name), ["ArcMD"], "分类匹配忽略大小写")
        XCTAssertEqual(
            volume.matching(category: "项目").count,
            volume.projects.filter { $0.category.contains("项目") }.count
        )
        XCTAssertEqual(volume.matching(category: "Skills").map(\.name), ["Claude-Code-Game-Studios", "geo-sleuth"])
        XCTAssertTrue(volume.matching(category: "不存在的分类").isEmpty)
        XCTAssertEqual(volume.matching(query: "wireshark", category: "C 项目").map(\.name), ["wireshark"])
        XCTAssertTrue(volume.matching(query: "wireshark", category: "Go 项目").isEmpty)
    }

    func testMatchingLimitAndEmptyQuery() throws {
        let volume = try fixtureVolume()
        XCTAssertEqual(volume.matching(limit: 3).count, 3)
        XCTAssertEqual(volume.matching(limit: 0).count, volume.projectCount)
        XCTAssertEqual(volume.matching(limit: nil).count, volume.projectCount)
        XCTAssertEqual(volume.matching(query: "   ").count, volume.projectCount)
    }

    func testDiverseSelectionPicksAcrossCategories() throws {
        let volume = try fixtureVolume()
        let picked = volume.diverseSelection(limit: 7)
        XCTAssertEqual(picked.count, 7)
        // 每个分类第一条都排在最前面一批：覆盖全部 7 个分类
        XCTAssertEqual(Set(picked.map(\.category)).count, 7)
        XCTAssertEqual(picked.first?.name, "astroterm")
        XCTAssertTrue(volume.diverseSelection(limit: 0).isEmpty)
        XCTAssertEqual(volume.diverseSelection(limit: 999).count, volume.projectCount)
    }

    // MARK: - 缓存与离线降级（不联网）

    private func sampleVolume(_ number: Int) -> HelloGitHubVolume {
        HelloGitHubVolume(
            volume: number,
            title: "《HelloGitHub》第 \(number) 期",
            categories: [
                HelloGitHubCategory(name: "Go 项目", projects: [
                    HelloGitHubProject(
                        id: "\(number)-1-acme/demo",
                        number: 1,
                        name: "demo",
                        repoFullName: "acme/demo",
                        url: URL(string: "https://github.com/acme/demo"),
                        summary: "示例项目。",
                        category: "Go 项目",
                        imageURL: nil,
                        volume: number
                    )
                ])
            ],
            sourceURL: URL(string: "https://hellogithub.com/periodical/volume/\(number)")
        )
    }

    /// 本地有新鲜缓存时，`load` 直接返回缓存、不发起任何网络请求
    func testLoadUsesFreshCacheWithoutNetwork() async throws {
        let keys = [HelloGitHubService.latestCacheKey, HelloGitHubService.volumeCacheKey(128)]
        defer { keys.forEach { FeedCache.remove(key: $0) } }
        let cached = sampleVolume(128)
        FeedCache.save(cached, key: HelloGitHubService.latestCacheKey)
        FeedCache.save(cached, key: HelloGitHubService.volumeCacheKey(128))

        let outcome = try await HelloGitHubService.load(requestedVolume: nil, force: false)
        XCTAssertEqual(outcome.volume.volume, 128)
        XCTAssertFalse(outcome.isOffline)

        let byVolume = try await HelloGitHubService.load(requestedVolume: 128, force: false)
        XCTAssertEqual(byVolume.volume.volume, 128)
        XCTAssertFalse(byVolume.isOffline)
        XCTAssertEqual(HelloGitHubService.cachedLatest()?.volume.volume, 128)
    }

    /// 网络请求失败（这里用无效期数直接触发错误，不发请求）时回退本机缓存并标记离线
    func testLoadFallsBackToCacheWhenNetworkFails() async throws {
        let key = HelloGitHubService.volumeCacheKey(0)
        defer { FeedCache.remove(key: key) }
        FeedCache.save(sampleVolume(0), key: key)

        let outcome = try await HelloGitHubService.load(requestedVolume: 0, force: true)
        XCTAssertEqual(outcome.volume.volume, 0)
        XCTAssertTrue(outcome.isOffline)
    }

    func testLoadWithoutCacheSurfacesError() async {
        let key = HelloGitHubService.volumeCacheKey(0)
        FeedCache.remove(key: key)
        defer { FeedCache.remove(key: key) }
        do {
            _ = try await HelloGitHubService.load(requestedVolume: 0, force: true)
            XCTFail("没有缓存时应当抛错")
        } catch {
            XCTAssertTrue(error is HelloGitHubError)
        }
    }

    func testCacheKeysAndURLs() {
        XCTAssertEqual(HelloGitHubService.volumeCacheKey(128), "hellogithub.volume.128.v1")
        XCTAssertEqual(
            HelloGitHubService.rawURL(volume: 128)?.absoluteString,
            "https://raw.githubusercontent.com/521xueweihan/HelloGitHub/master/content/HelloGitHub128.md"
        )
        XCTAssertNil(HelloGitHubService.rawURL(volume: 0))
        XCTAssertEqual(
            HelloGitHubService.pageURL(volume: 128).absoluteString,
            "https://hellogithub.com/periodical/volume/128"
        )
        XCTAssertEqual(HelloGitHubService.freshInterval, 6 * 60 * 60)
    }

    // MARK: - 接入点契约（源码）

    private func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
    }

    func testDiscoverGitHubFeedShowsHelloGitHubPeriodical() throws {
        let discover = try source("GameMate/Views/DiscoverView.swift")
        XCTAssertTrue(discover.contains("HelloGitHubViewModel"))
        XCTAssertTrue(discover.contains("helloGitHubFeed"))
        XCTAssertTrue(discover.contains("MistHelloGitHubCard"))
        XCTAssertTrue(discover.contains("HelloGitHub 第 \\(volume.volume) 期"))
        XCTAssertTrue(discover.contains("openHelloGitHub"))
        // 探索页 GitHub 分段仍保留原有涨星榜
        XCTAssertTrue(discover.contains("MistGitHubCard"))
        // 卡片展示项目名 / 分类 / 中文简介 / 源码链接
        let card = try XCTUnwrap(discover.range(of: "private struct MistHelloGitHubCard"))
        let tail = String(discover[card.lowerBound...])
        for token in ["project.name", "project.category", "project.summary", "project.sourceURL", "MistCardAction(title: \"源码\""] {
            XCTAssertTrue(tail.contains(token), "HelloGitHub 卡片缺少 \(token)")
        }
    }

    func testWhaleToolRegistryExposesHelloGitHubPeriodical() throws {
        let registry = try source("GameMate/Services/WhaleToolRegistry.swift")
        XCTAssertTrue(registry.contains("name: \"hellogithub_periodical\""))
        XCTAssertTrue(registry.contains("helloGitHubPeriodical"))
        XCTAssertTrue(registry.contains("case \"hellogithub\""))
        XCTAssertTrue(registry.contains("HelloGitHubService.load"))
    }

    func testBriefingHelloGitHubIsOptionalSourceNotDefault() {
        // 新增的可选订阅来源：出现在 allCases 里，但默认三主题不变
        XCTAssertTrue(BriefingTopicKind.allCases.contains(.helloGitHub))
        // #61 合入后多了 .custom（全部 5 个：三个预设 + custom + helloGitHub）
        XCTAssertEqual(BriefingTopicKind.allCases.count, 5)
        XCTAssertFalse(BriefingTopicKind.presets.contains(.helloGitHub))
        let defaults = BriefingTopic.defaults().map(\.kind)
        XCTAssertEqual(defaults, [.githubTrending, .stockWatch, .keywordDigest])
        XCTAssertEqual(BriefingTopicKind.helloGitHub.title, "HelloGitHub 本期精选")
        XCTAssertFalse(BriefingTopicKind.helloGitHub.needsKeywords)
        XCTAssertFalse(BriefingTopicKind.helloGitHub.explainer.isEmpty)
        // Codable 往返
        let topic = BriefingTopic(kind: .helloGitHub)
        let data = try? JSONEncoder().encode(topic)
        let decoded = data.flatMap { try? JSONDecoder().decode(BriefingTopic.self, from: $0) }
        XCTAssertEqual(decoded?.kind, .helloGitHub)
    }
}
