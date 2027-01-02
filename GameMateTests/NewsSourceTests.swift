import XCTest
@testable import GameMate

/// 国内新闻源与热榜解析：纯数据解析，不联网、不依赖 Key。
@MainActor
final class NewsSourceTests: XCTestCase {

    // MARK: - HotSource

    func testHotSourceKindsAndAliases() {
        XCTAssertEqual(HotSource.from(kind: "weibo"), .weibo)
        XCTAssertNil(HotSource.from(kind: "zhihu"))
        XCTAssertEqual(HotSource.from(kind: "baidu"), .baidu)
        XCTAssertEqual(HotSource.from(kind: "toutiao"), .toutiao)
        XCTAssertEqual(HotSource.from(kind: "tencent"), .tencent)
        XCTAssertEqual(HotSource.from(kind: "thepaper"), .thepaper)
        // 兼容模型偶尔给出的别名 / 大小写
        XCTAssertEqual(HotSource.from(kind: "Baidu_Hot"), .baidu)
        XCTAssertEqual(HotSource.from(kind: "toutiao_hot"), .toutiao)
        XCTAssertEqual(HotSource.from(kind: "qqnews"), .tencent)
        XCTAssertEqual(HotSource.from(kind: "pengpai"), .thepaper)
        XCTAssertNil(HotSource.from(kind: "unknown"))

        let kinds = HotSource.allCases.map(\.kind)
        XCTAssertEqual(Set(kinds).count, kinds.count, "kind 不能重复")
        XCTAssertEqual(HotSource.baidu.rawValue, "百度热搜")
        XCTAssertEqual(HotSource.thepaper.rawValue, "澎湃热榜")
    }

    // MARK: - 百度热搜

    func testBaiduHotParserReadsPcRankList() throws {
        let json = """
        {"success":true,"data":{"cards":[{"component":"rankList","content":[
          {"word":"中央出手！整治外包用工乱象","hotScore":"7808721","url":"https://www.baidu.com/s?wd=abc","desc":"说明"},
          {"word":"28分钟 他拦下20多辆车救下近百人","hotScore":"7713994","newHotName":"热","url":"https://www.baidu.com/s?wd=def"},
          {"word":"","hotScore":"123"},
          {"word":"带标签条目","hotScore":"12000","labelTagName":"辟谣","rawUrl":"https://www.baidu.com/s?wd=ghi"}
        ]}]}}
        """
        let topics = HotSearchService.parseBaidu(Data(json.utf8))

        XCTAssertEqual(topics.count, 3)
        XCTAssertEqual(topics[0].rank, 1)
        XCTAssertEqual(topics[0].title, "中央出手！整治外包用工乱象")
        XCTAssertEqual(topics[0].detail, "780.9万 热度")
        XCTAssertNil(topics[0].badge)
        XCTAssertEqual(topics[0].link?.absoluteString, "https://www.baidu.com/s?wd=abc")
        XCTAssertEqual(topics[1].rank, 2)
        XCTAssertEqual(topics[1].badge, "热")
        XCTAssertEqual(topics[2].badge, "辟谣")
        XCTAssertEqual(topics[2].detail, "1.2万 热度")
        XCTAssertEqual(topics[2].link?.absoluteString, "https://www.baidu.com/s?wd=ghi")
    }

    func testBaiduHotParserReadsWiseNestedCard() {
        let json = """
        {"success":true,"data":{"cards":[{"component":"tabTextList","content":[
          {"content":[
            {"word":"移动端条目一","url":"https://m.baidu.com/s?word=1"},
            {"word":"移动端条目二","index":1,"url":"https://m.baidu.com/s?word=2"}
          ]}
        ]}]}}
        """
        let topics = HotSearchService.parseBaidu(Data(json.utf8))

        XCTAssertEqual(topics.map(\.title), ["移动端条目一", "移动端条目二"])
        XCTAssertEqual(topics.map(\.rank), [1, 2])
    }

    // MARK: - 今日头条热榜

    func testToutiaoHotParserShortensTrendingLinkAndMapsBadges() throws {
        let json = """
        {"data":[
          {"Title":"养老金上调到底谁涨钱","HotValue":"11044964","Label":"hot","ClusterIdStr":"7720838005795422250",
           "Url":"https://www.toutiao.com/trending/7720838005795422250/?category_name=topic_innerflow&log_pb=huge"},
          {"Title":"把基础筑牢 向农业强国迈进","HotValue":"9042851","Label":"","ClusterIdStr":"7719895802076479542",
           "Url":"https://www.toutiao.com/article/7720823440239903242"},
          {"Title":"谣言条目","HotValue":"100","Label":"refuteRumors","ClusterIdStr":"1","Url":"https://www.toutiao.com/trending/1/?x=1"},
          {"Title":"","HotValue":"1"}
        ]}
        """
        let topics = HotSearchService.parseToutiao(Data(json.utf8))

        XCTAssertEqual(topics.count, 3)
        XCTAssertEqual(topics[0].title, "养老金上调到底谁涨钱")
        XCTAssertEqual(topics[0].detail, "1104.5万 热度")
        XCTAssertEqual(topics[0].badge, "热")
        XCTAssertEqual(topics[0].link?.absoluteString, "https://www.toutiao.com/trending/7720838005795422250/")
        XCTAssertNil(topics[1].badge)
        XCTAssertEqual(topics[1].link?.absoluteString, "https://www.toutiao.com/article/7720823440239903242")
        XCTAssertEqual(topics[2].badge, "辟谣")
    }

    // MARK: - 腾讯新闻热榜

    func testTencentHotParserSkipsTipAndBuildsLinks() throws {
        let json = """
        {"ret":0,"idlist":[{"newslist":[
          {"id":"TIP2022042216544300","articletype":"560","title":"腾讯新闻用户最关注的热点，每10分钟更新一次"},
          {"id":"20261219A0BQPP00","articletype":"0","title":"最高检：持续做实“检护民生”",
           "url":"https://view.inews.qq.com/a/20261219A0BQPP00","time":"2026-12-19 15:32:18","chlname":"央视新闻",
           "abstract":"摘要"},
          {"id":"20261219A0AISX00","articletype":"0","title":"只有 id 的条目","time":"2026-12-19 14:14:33"}
        ]}]}
        """
        let topics = HotSearchService.parseTencent(Data(json.utf8))

        XCTAssertEqual(topics.count, 2)
        XCTAssertEqual(topics[0].title, "最高检：持续做实“检护民生”")
        XCTAssertEqual(topics[0].detail, "央视新闻 · 12-19 15:32")
        XCTAssertEqual(topics[0].link?.absoluteString, "https://view.inews.qq.com/a/20261219A0BQPP00")
        XCTAssertEqual(topics[1].rank, 2)
        XCTAssertEqual(topics[1].detail, "12-19 14:14")
        XCTAssertEqual(topics[1].link?.absoluteString, "https://view.inews.qq.com/a/20261219A0AISX00")
    }

    // MARK: - RSS 日期与 36 氪 / 中新网 / IT之家

    func testRSSParserToleratesDoubleSpaceAndTimezone() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0"><channel>
        <item>
          <title><![CDATA[36氪首发丨航天级硅光企业获融资]]></title>
          <link><![CDATA[https://36kr.com/p/4118479633371398?f=rss]]></link>
          <pubDate>2026-12-19 09:34:25  +0800</pubDate>
          <description><![CDATA[<p>硬氪获悉，<strong>卫星激光通信</strong>企业完成融资。</p>]]></description>
        </item>
        </channel></rss>
        """
        let entries = RSSParser().parse(data: Data(xml.utf8))

        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].title, "36氪首发丨航天级硅光企业获融资")
        XCTAssertEqual(entries[0].link, "https://36kr.com/p/4118479633371398?f=rss")
        let expected = try XCTUnwrap(RSSParser.parseDate("2026-12-19T09:34:25+08:00"))
        let actual = try XCTUnwrap(entries[0].date)
        XCTAssertEqual(actual.timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 0.5)
        XCTAssertTrue(entries[0].summary.contains("卫星激光通信"))

        // 已有的 RFC 822 与北京时间格式仍要正常
        XCTAssertNotNil(RSSParser.parseDate("Sat, 19 Dec 2026 15:49:21 +0800"))
        XCTAssertNotNil(RSSParser.parseDate("2026-12-19 15:49:21"))
    }

    func testRSSParserReadsChinaNewsScroll() throws {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0"><channel>
        <item>
          <title>专访科幻作家宝树：当机器也会写小说</title>
          <link>https://www.chinanews.com.cn/cul/2026/12-19/10751608.shtml</link>
          <description>中新网杭州12月19日电</description>
          <pubDate>Sat, 19 Dec 2026 16:16:19 +0800</pubDate>
        </item>
        </channel></rss>
        """
        let entries = RSSParser().parse(data: Data(xml.utf8))

        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].title, "专访科幻作家宝树：当机器也会写小说")
        XCTAssertEqual(entries[0].link, "https://www.chinanews.com.cn/cul/2026/12-19/10751608.shtml")
        XCTAssertNotNil(entries[0].date)
    }

    func testRSSUsesOnlyImagesFromTheCurrentItem() {
        let xml = """
        <rss version="2.0" xmlns:media="http://search.yahoo.com/mrss/"><channel>
          <media:thumbnail url="https://cdn.example/channel.jpg" />
          <item><title>首图</title>
            <description><![CDATA[<img src="https://cdn.example/inline.jpg">]]></description>
            <media:thumbnail url="https://cdn.example/thumb.jpg" />
            <media:content medium="image" url="//cdn.example/cover.jpg" />
            <enclosure type="audio/mpeg" url="https://cdn.example/radio.mp3" />
          </item>
          <item><title>无图</title>
            <enclosure url="https://cdn.example/radio.mp3" />
            <media:content medium="video" url="https://cdn.example/watch" />
            <media:thumbnail url="https://cdn.example/t.gif" width="1" height="1" />
          </item>
          <item><title>缩略图</title>
            <media:content type="video/mp4" url="https://cdn.example/video.mp4" />
            <media:thumbnail url="/article/3.jpg" />
            <link>https://news.example/post/3</link>
          </item>
          <item><title>附件</title><enclosure type="image/jpeg" url="https://cdn.example/asset?id=4" /></item>
          <item><title>空白</title></item>
        </channel></rss>
        """
        let entries = RSSParser().parse(data: Data(xml.utf8))
        XCTAssertEqual(entries.map(\.image), [
            "https://cdn.example/cover.jpg", nil, "https://news.example/article/3.jpg",
            "https://cdn.example/asset?id=4", nil
        ])
    }

    func testRSSSearchesEncodedBodyAfterPlainSummaryAndSkipsTrackers() throws {
        let xml = """
        <rss xmlns:content="http://purl.org/rss/1.0/modules/content/"><channel>
          <item>
            <title>延迟加载</title><description>概要</description>
            <content:encoded><![CDATA[
              <!-- <img src="https://bad.example/comment.png"> -->
              <img src="https://bad.example/t.gif" width="1" height="1">
              <img src="https://bad.example/placeholder.png">
              <img src="data:image/gif;base64,invalid">
              <img src="https://bad.example/loading.jpg" data-src="../images/post.webp?w=640&amp;h=480">
            ]]></content:encoded>
            <link>https://news.example/archive/1</link>
          </item>
        </channel></rss>
        """
        let entry = try XCTUnwrap(RSSParser().parse(data: Data(xml.utf8)).first)
        XCTAssertEqual(entry.summary, "概要")
        XCTAssertEqual(entry.image, "https://news.example/images/post.webp?w=640&h=480")
    }

    func testAtomEnclosureDoesNotReplaceArticleLink() throws {
        let xml = """
        <feed xmlns="http://www.w3.org/2005/Atom"><entry>
          <title>文章</title>
          <link rel="enclosure" type="image/webp" href="https://cdn.example/photo.webp"/>
          <link rel="alternate" href="https://news.example/article"/>
        </entry></feed>
        """
        let entry = try XCTUnwrap(RSSParser().parse(data: Data(xml.utf8)).first)
        XCTAssertEqual(entry.link, "https://news.example/article")
        XCTAssertEqual(entry.image, "https://cdn.example/photo.webp")
    }

    // MARK: - 网易 / 澎湃

    func testDomesticSourcesUseOnlyTheirOwnRowsValidPhoto() throws {
        let netEase = """
        artiList({"BBM54PGAwangning":[
          {"title":"甲","imgsrc":"https://cdn.example/pixel.gif","imgextra":[{"imgsrc":"//cdn.example/one.jpeg"}]},
          {"title":"乙","imgsrc":"file:///tmp/irrelevant.png"}
        ]})
        """
        XCTAssertEqual(NewsService.parseNetEase(Data(netEase.utf8)).map { $0.imageURL?.absoluteString },
                       ["https://cdn.example/one.jpeg", nil])
        let paper = """
        {"data":{"hotNews":[
          {"contId":1,"name":"甲","pic":"https://cdn.example/blank.gif","smallPic":"//cdn.example/two.webp"},
          {"contId":2,"name":"乙","pic":"https://user:pass@cdn.example/confused.png"}
        ]}}
        """
        XCTAssertEqual(NewsService.parseThePaper(Data(paper.utf8)).map { $0.imageURL?.absoluteString },
                       ["https://cdn.example/two.webp", nil])
        let sina = """
        {"result":{"data":[
          {"title":"甲","intime":"2","img":["https://cdn.example/1x1.gif","//cdn.example/three.jpg"]},
          {"title":"乙","intime":"1","img":[{"url":"https://cdn.example/four.jpg"}]}
        ]}}
        """
        let items = try NewsService.parseSinaRoll(Data(sina.utf8), fallbackSource: "新浪")
        XCTAssertEqual(items.map { $0.imageURL?.absoluteString },
                       ["https://cdn.example/three.jpg", "https://cdn.example/four.jpg"])
    }

    func testNetEaseParserStripsJSONPAndFallsBackToDocidLink() throws {
        let raw = """
        artiList({"BBM54PGAwangning":[
          {"docid":"LEGTCT760541B1OQ","title":"中纪委51天打掉9虎","source":"红船融媒",
           "ptime":"2026-12-19 15:59:18","url":"","digest":"<b>摘要</b>正文","imgsrc":"https://img.example/a.jpg"},
          {"docid":"LEH3TTKG05561G0D","title":"带原始链接","source":"","ptime":"2026-12-19 14:30:09",
           "url":"https://3g.163.com/news/article/LEH3TTKG05561G0D.html","digest":""},
          {"docid":"","title":""}
        ]})
        """
        let items = NewsService.parseNetEase(Data(raw.utf8))

        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].title, "中纪委51天打掉9虎")
        XCTAssertEqual(items[0].source, "网易新闻 · 红船融媒")
        XCTAssertEqual(items[0].link?.absoluteString, "https://www.163.com/news/article/LEGTCT760541B1OQ.html")
        // #60 的 HTMLText 重写后，行内标签（<b>）直接去掉、不再替换成空格 —— 不插入额外空白
        XCTAssertEqual(items[0].summary, "摘要正文")
        XCTAssertNotNil(items[0].publishedAt)
        XCTAssertEqual(items[0].imageURL?.absoluteString, "https://img.example/a.jpg")
        XCTAssertEqual(items[1].source, "网易新闻")
        XCTAssertEqual(items[1].link?.absoluteString, "https://3g.163.com/news/article/LEH3TTKG05561G0D.html")
    }

    func testThePaperParserReadsHotNewsWithTimestamp() throws {
        let json = """
        {"resultCode":1,"data":{"hotNews":[
          {"contId":"34731962","name":"马上评｜女大学生泼咖啡，这份高校通报为何难以服众",
           "pubTimeLong":1797588718029,"nodeInfo":{"name":"澎湃评论"},
           "pic":"https://image.example/p.jpg"},
          {"contId":34732706,"name":"证监会召开专家企业家座谈会",
           "pubTimeLong":1797592299695,"nodeInfo":{"name":"牛市点线面"}},
          {"contId":"","name":"没有 id 的条目"},
          {"contId":"1","name":""}
        ]}}
        """
        let items = NewsService.parseThePaper(Data(json.utf8))

        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].title, "马上评｜女大学生泼咖啡，这份高校通报为何难以服众")
        XCTAssertEqual(items[0].source, "澎湃新闻 · 澎湃评论")
        XCTAssertEqual(items[0].link?.absoluteString, "https://www.thepaper.cn/newsDetail_forward_34731962")
        let published = try XCTUnwrap(items[0].publishedAt)
        XCTAssertEqual(published.timeIntervalSince1970, 1797588718.029, accuracy: 0.01)
        XCTAssertEqual(items[0].imageURL?.absoluteString, "https://image.example/p.jpg")
        XCTAssertEqual(items[1].link?.absoluteString, "https://www.thepaper.cn/newsDetail_forward_34732706")
    }

    // MARK: - 筛选、去重、时间排序

    func testFilterNewsIgnoresGenericWordsAndMatchesAnyTerm() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let items = [
            NewsItem(title: "人工智能芯片新品发布", summary: "AI 国产算力", link: URL(string: "https://a.example/1"), source: "36氪", publishedAt: now, imageURL: nil),
            NewsItem(title: "全国大范围降雪", summary: "多地停运", link: URL(string: "https://a.example/2"), source: "新浪新闻 · 人民日报", publishedAt: now, imageURL: nil),
            NewsItem(title: "NBA 季后赛", summary: "AI 复盘", link: URL(string: "https://a.example/3"), source: "腾讯体育", publishedAt: now, imageURL: nil)
        ]

        XCTAssertEqual(NewsService.filterNews(items, matching: "今天国内新闻").count, 3, "全是泛化词时不应筛空")
        XCTAssertEqual(NewsService.filterNews(items, matching: "国内 最新 消息").count, 3)
        XCTAssertEqual(NewsService.queryTerms("今天国内新闻"), [])
        XCTAssertEqual(NewsService.queryTerms("人工智能 芯片"), ["人工智能", "芯片"])
        XCTAssertEqual(NewsService.filterNews(items, matching: "人工智能").map(\.title), ["人工智能芯片新品发布"])
        XCTAssertEqual(NewsService.filterNews(items, matching: "ai").count, 2, "忽略大小写，标题/摘要都能命中")
        XCTAssertEqual(NewsService.filterNews(items, matching: "降雪 季后赛").map(\.title), ["全国大范围降雪", "NBA 季后赛"])
        XCTAssertEqual(NewsService.filterNews(items, matching: "新浪").map(\.title), ["全国大范围降雪"], "来源也能命中")
        XCTAssertTrue(NewsService.filterNews(items, matching: "火星").isEmpty)
    }

    func testDedupeAndSortByPublishedAtAndLimit() {
        let t1 = Date(timeIntervalSince1970: 100)
        let t2 = Date(timeIntervalSince1970: 200)
        let t3 = Date(timeIntervalSince1970: 300)
        let t4 = Date(timeIntervalSince1970: 400)
        func item(_ title: String, _ date: Date?, _ source: String = "来源") -> NewsItem {
            NewsItem(title: title, summary: "", link: URL(string: "https://e.example/item"), source: source, publishedAt: date, imageURL: nil)
        }
        let items = [
            item("旧闻", t1),
            item("没有时间的条目", nil),
            item("ai 芯片", t2, "36氪"),
            item("AI 芯片", t3, "IT之家"),
            item("最新消息", t4)
        ]

        let merged = NewsService.dedupeAndSort(items, limit: 10)
        XCTAssertEqual(merged.map(\.title), ["最新消息", "AI 芯片", "旧闻", "没有时间的条目"])
        XCTAssertEqual(merged[1].source, "IT之家", "重复标题保留排序后更靠前的那条")

        let limited = NewsService.dedupeAndSort(items, limit: 2)
        XCTAssertEqual(limited.map(\.title), ["最新消息", "AI 芯片"])
    }

    func testBalancedMergeKeepsEverySourceInFrontAndDedupes() {
        func item(_ title: String, _ stamp: TimeInterval, _ source: String) -> NewsItem {
            NewsItem(title: title, summary: "", link: URL(string: "https://e.example/item"), source: source, publishedAt: Date(timeIntervalSince1970: stamp), imageURL: nil)
        }
        // 模拟「中新网更新勤快、36氪更新慢」：单看时间排序中新网会霸榜
        let sina = [item("新浪一", 100, "新浪"), item("新浪二", 80, "新浪")]
        let kr = [item("36氪一", 50, "36氪"), item("36氪二", 40, "36氪")]
        let cn = [
            item("中新一", 300, "中新网"), item("中新二", 290, "中新网"),
            item("新浪一", 285, "中新网"), // 跨源重复标题
            item("中新三", 280, "中新网"), item("中新四", 270, "中新网")
        ]

        let merged = NewsService.balancedMerge([sina, kr, cn], perSource: 4, limit: 10)
        let titles = merged.map(\.title)

        XCTAssertEqual(Set(titles.prefix(3)), ["新浪一", "36氪一", "中新一"], "第一层必须每个源各出一条")
        XCTAssertEqual(titles.first, "中新一", "同一层内仍按时间倒序")
        XCTAssertEqual(titles.filter { $0 == "新浪一" }.count, 1, "跨源重复标题要去重")
        XCTAssertEqual(merged.count, 7)
        // 每个源内部保持时间倒序
        let cnTitles = titles.filter { $0.hasPrefix("中新") }
        XCTAssertEqual(cnTitles.first, "中新一")
        XCTAssertEqual(cnTitles.last, "中新三", "perSource=4 只取每个源最新四条")
    }

    // MARK: - 工具 schema 暴露

    func testToolSchemasAdvertiseDomesticNewsAndHotSources() throws {
        let newsSpec = AssistantToolbox.spec(named: "get_news")
        let newsEnum = try enumValues(in: newsSpec, parameter: "kind")
        XCTAssertTrue(newsEnum.contains("china"))
        let newsProps = try properties(in: newsSpec)
        XCTAssertNotNil(newsProps["query"], "get_news 应支持关键词筛选")

        let rankingsSpec = AssistantToolbox.spec(named: "get_rankings")
        let rankingEnum = try enumValues(in: rankingsSpec, parameter: "kind")
        for kind in ["weibo", "baidu", "toutiao", "tencent", "thepaper"] {
            XCTAssertTrue(rankingEnum.contains(kind), "get_rankings 缺少 \(kind)")
        }

        let discoverSpec = try XCTUnwrap(WhaleToolRegistry.tool(named: "get_discover_feed")?.spec)
        let discoverEnum = try enumValues(in: discoverSpec, parameter: "kind")
        for kind in ["github", "zhihu"] {
            XCTAssertFalse(rankingEnum.contains(kind))
            XCTAssertFalse(discoverEnum.contains(kind))
        }
        XCTAssertTrue(discoverEnum.contains("hellogithub"))
        for kind in ["china", "baidu", "toutiao", "tencent", "thepaper"] {
            XCTAssertTrue(discoverEnum.contains(kind), "get_discover_feed 缺少 \(kind)")
        }
    }

    private func properties(in spec: [String: Any]) throws -> [String: Any] {
        let function = try XCTUnwrap(spec["function"] as? [String: Any])
        let parameters = try XCTUnwrap(function["parameters"] as? [String: Any])
        return try XCTUnwrap(parameters["properties"] as? [String: Any])
    }

    private func enumValues(in spec: [String: Any], parameter: String) throws -> [String] {
        let props = try properties(in: spec)
        let field = try XCTUnwrap(props[parameter] as? [String: Any])
        return try XCTUnwrap(field["enum"] as? [String])
    }
}
