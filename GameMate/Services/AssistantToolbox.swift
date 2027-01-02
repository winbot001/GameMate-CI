import Foundation
import CoreLocation
import MapKit

@MainActor
enum AssistantToolbox {
    private static var specList: [[String: Any]] {
        [
            function(
                name: "get_weather",
                description: "查询某个城市的实时天气、温度和空气质量。不传城市时使用用户设置里的默认城市。",
                properties: [
                    "city": ["type": "string", "description": "城市名，例如 上海、Tokyo"] as [String: Any]
                ]
            ),
            function(
                name: "get_my_location",
                description: "获取用户当前所在的经纬度，需要用户授权定位。",
                properties: [:]
            ),
            function(
                name: "search_nearby",
                description: "按用户当前位置搜索附近的店或地点（咖啡、便利店、地铁站、医院等）。凡是问「附近」「周边」「最近的」就用它，不要用 web_search。返回名称、地址、距离（米）和地图链接。",
                properties: [
                    "query": ["type": "string", "description": "要找什么，比如：咖啡、便利店、洗手间"] as [String: Any],
                    "radius_m": ["type": "integer", "description": "搜索半径（米），默认 2000，最大 5000"] as [String: Any]
                ],
                required: ["query"]
            ),
            function(
                name: "get_news",
                description: "获取新闻标题列表。china 是国内综合新闻（新浪、网易、澎湃、36氪、IT之家、中国新闻网等公开源，按时间排序，不需要 Tavily Key）；games 游戏新闻，llm 大模型动态，nvidia 英伟达新闻。",
                properties: [
                    "kind": [
                        "type": "string",
                        "enum": ["games", "llm", "nvidia", "china"],
                        "description": "games 游戏新闻，llm 大模型动态，nvidia 英伟达新闻，china 国内综合新闻"
                    ] as [String: Any],
                    "query": [
                        "type": "string",
                        "description": "可选，按关键词筛选新闻标题/摘要/来源，例如「人工智能」「降雪」。只用于 china；问泛泛的国内新闻时不要传。"
                    ] as [String: Any],
                    "limit": ["type": "integer", "description": "条数，默认 8"] as [String: Any]
                ],
                required: ["kind"]
            ),
            function(
                name: "get_rankings",
                description: "获取排行榜或热榜：GitHub 每日涨星 Top 10（since=daily，按今日新增星数排序）、App Store 手游免费榜/畅销榜、Steam 畅销榜，以及微博热搜、知乎热榜、百度热搜、今日头条热榜、腾讯新闻热榜、澎湃热榜（热榜都是公开接口，不需要 Tavily Key）。",
                properties: [
                    "kind": [
                        "type": "string",
                        "enum": ["github", "appFree", "appGrossing", "steam", "weibo", "zhihu", "baidu", "toutiao", "tencent", "thepaper"],
                        "description": "要查哪个榜"
                    ] as [String: Any],
                    "limit": ["type": "integer", "description": "条数，默认 10"] as [String: Any]
                ],
                required: ["kind"]
            ),
            function(
                name: "web_search",
                description: "联网搜索。新闻、价格、产品发布、赛程、人物近况这类问题都应该先用它查，而不是凭记忆回答。聊到具体开源项目、新游戏/AI 模型、实时新闻或拿不准的技术/生活事实时，也要主动先搜一轮核实，别硬编。",
                properties: [
                    "query": ["type": "string", "description": "搜索关键词，尽量具体，可带时间"] as [String: Any]
                ],
                required: ["query"]
            ),
            function(
                name: "fetch_url",
                description: "读取一个网页的正文（纯文本）。搜索结果里某一条值得细看时用它，能拿到页面上的具体内容、价格、日期等。分析 GitHub 仓库时优先用它读仓库主页/README，再给判断，不要只照着简介复读。",
                properties: [
                    "url": ["type": "string", "description": "完整的 http/https 链接"] as [String: Any]
                ],
                required: ["url"]
            ),
            function(
                name: "remember",
                description: "记住一条关于用户的信息。三层画像：preference/person 进「长期偏好」，event 进「近期惦记」（7 天后自动淡出）；稳定习惯与行为规律用 kind=preference 或反复出现时再说。下次对话会自动带上。同一件事再提到时，用同一个 key 覆盖旧值。",
                properties: [
                    "fact": ["type": "string", "description": "一句话，例如：用户常驻上海"] as [String: Any],
                    "kind": ["type": "string", "enum": ["preference", "person", "event"], "description": "preference=长期偏好，person=用户身边的人或称呼，event=发生过的事"] as [String: Any],
                    "key": ["type": "string", "description": "可选。稳定标识，比如 home_city、call_me、work_schedule；同一个 key 再写会覆盖"] as [String: Any]
                ],
                required: ["fact"]
            ),
            function(
                name: "manage_todos",
                description: "查看用户的待办列表，或新增一条待办（可以带截止时间）。用户说「把这段/刚才的回答存成待办」时可以省略 title，系统会取上一条回答。",
                properties: [
                    "action": ["type": "string", "enum": ["list", "add"]] as [String: Any],
                    "title": ["type": "string", "description": "新增时必填，待办内容"] as [String: Any],
                    "due": ["type": "string", "description": "新增时的截止时间，自然语言也行：明天下午三点、周五、2026-11-29 20:00"] as [String: Any]
                ],
                required: ["action"]
            ),
            function(
                name: "read_diary",
                description: "读用户最近写的日记。用户让你回顾、总结、或者聊到最近过得怎么样时用它；只读，不要编造内容，也别把原文整段念出来。",
                properties: [
                    "days": ["type": "integer", "description": "读最近多少天，默认 7，最大 30"] as [String: Any]
                ],
                required: []
            ),
            function(
                name: "plan_day",
                description: """
                把一天的时间块排成一张「日程提案卡」，用户在卡上可以一键写入待办。用户说「帮我安排今天」「排一下今天的空档」「今晚怎么安排」时用它。
                只生成提案，不要自己创建待办——用户点卡上的「全部写入」才会真正落库。
                给 2-4 个时间块，时间用 HH:mm（如 07:30）或自然语言（如 明天下午三点）。
                """,
                properties: [
                    "intro": ["type": "string", "description": "一句话说明为什么这样排，40 字以内"] as [String: Any],
                    "items": [
                        "type": "array",
                        "description": "时间块列表，2-4 条",
                        "items": [
                            "type": "object",
                            "properties": [
                                "title": ["type": "string", "description": "这件事的名字"] as [String: Any],
                                "time": ["type": "string", "description": "开始时间，HH:mm 或自然语言"] as [String: Any],
                                "note": ["type": "string", "description": "补充说明，可选"] as [String: Any],
                                "priority": ["type": "integer", "description": "0 低 / 1 普通 / 2 紧急，默认 1"] as [String: Any]
                            ],
                            "required": ["title", "time"]
                        ] as [String: Any]
                    ] as [String: Any]
                ],
                required: ["items"]
            ),
            function(
                name: "get_activity_status",
                description: """
                查用户真实的手机活动、运动与足迹状态（零配置，全部来自本机）：步数、步行/跑步/骑行/静止时长、当前运动状态、已放下手机多久、最长专注、GameMate 内各板块使用分布，以及近 N 天的每日记录、未闭环话题、待办（今天到期 / 逾期）和最近微日记数。
                用户问「我今天走了多少步」「最近状态怎么样」「帮我复盘今天 / 这周」时用它；传 days 时返回最近 N 天记录（默认 0 只返回今天，最大 30）。只读，不要编造数字。
                """,
                properties: [
                    "days": ["type": "integer", "minimum": 0, "maximum": 30, "description": "回溯天数：0 只返回今天；1–30 返回最近 N 天每日记录与汇总，默认 0"] as [String: Any]
                ],
                required: []
            )
        ]
    }

    /// 工具注册表：加一个工具只在这里加一条，描述、权限、执行体放在一起
    static let all: [AssistantTool] = [
        AssistantTool(
            name: "get_weather",
            access: .read,
            spec: spec(named: "get_weather"),
            confirmation: nil,
            run: { args, context in await weather(args, settings: context.settings, suppressUI: context.suppressUI) }
        ),
        AssistantTool(
            name: "get_my_location",
            access: .read,
            spec: spec(named: "get_my_location"),
            confirmation: nil,
            run: { _, context in await location(suppressUI: context.suppressUI) }
        ),
        AssistantTool(
            name: "search_nearby",
            access: .read,
            spec: spec(named: "search_nearby"),
            confirmation: nil,
            run: { args, _ in await nearby(args) }
        ),
        AssistantTool(
            name: "get_news",
            access: .read,
            spec: spec(named: "get_news"),
            confirmation: nil,
            run: { args, context in await news(args, settings: context.settings, suppressUI: context.suppressUI) }
        ),
        AssistantTool(
            name: "get_rankings",
            access: .read,
            spec: spec(named: "get_rankings"),
            confirmation: nil,
            run: { args, context in await rankings(args, settings: context.settings, suppressUI: context.suppressUI) }
        ),
        AssistantTool(
            name: "web_search",
            access: .read,
            spec: spec(named: "web_search"),
            confirmation: nil,
            run: { args, _ in await webSearch(args) }
        ),
        AssistantTool(
            name: "fetch_url",
            access: .read,
            spec: spec(named: "fetch_url"),
            confirmation: nil,
            run: { args, _ in await fetchURL(args) }
        ),
        AssistantTool(
            name: "remember",
            access: .write,
            spec: spec(named: "remember"),
            confirmation: nil,
            run: { args, _ in remember(args) }
        ),
        AssistantTool(
            name: "manage_todos",
            access: .write,
            spec: spec(named: "manage_todos"),
            // S2：新增待办直接执行，成功后出收据 + 4 秒撤销，不再弹确认卡
            confirmation: nil,
            run: { args, context in manageTodos(args, todos: context.todos, link: context.workLink) }
        ),
        AssistantTool(
            name: "read_diary",
            access: .read,
            spec: spec(named: "read_diary"),
            confirmation: nil,
            run: { args, context in readDiary(args, diary: context.diary, source: context.workLink?.source) }
        ),
        AssistantTool(
            name: "plan_day",
            access: .read,
            spec: spec(named: "plan_day"),
            confirmation: nil,
            run: { args, _ in planDay(args) }
        ),
        AssistantTool(
            name: "get_activity_status",
            access: .read,
            spec: spec(named: "get_activity_status"),
            confirmation: nil,
            run: { args, context in await activityStatus(args, context: context) }
        )
    ] + AssistantActionTools.all

    /// 发给模型的工具描述：注册表里有什么就发什么，
    /// 否则新加的工具虽然能执行，模型却根本不知道它存在
    static var specs: [[String: Any]] { all.map(\.spec) }

    /// 通话模式不带联网搜索：日常聊天直接答，避免每句话都先搜一遍
    static var callSpecs: [[String: Any]] {
        specs.filter { spec in
            guard let function = spec["function"] as? [String: Any],
                  let name = function["name"] as? String else {
                return false
            }
            return name != "web_search" && name != "fetch_url"
        }
    }

    static func tool(named name: String) -> AssistantTool? {
        all.first { $0.name == name }
    }

    /// 工具描述还是从上面那张表里取，避免两处维护
    static func spec(named name: String) -> [String: Any] {
        specList.first { spec in
            (spec["function"] as? [String: Any])?["name"] as? String == name
        } ?? [:]
    }

    /// 给 `WhaleToolRegistry` 复用既有实现用：按名字找到工具并走统一超时 / 错误兜底。
    /// 找不到就把错误压成 JSON 交回模型，调用方不用再判空。
    static func runExisting(
        _ name: String,
        _ arguments: [String: Any],
        context: ToolContext
    ) async -> String {
        guard let tool = tool(named: name) else {
            return ToolRunner.errorJSON(tool: name, message: "没有这个工具")
        }
        return await ToolRunner.run(tool, arguments: arguments, context: context)
    }

    // MARK: - 工具实现

    private static func weather(_ args: [String: Any], settings: SettingsStore, suppressUI: Bool = false) async -> String {
        var place = settings.place
        if let city = (args["city"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !city.isEmpty {
            if let results = try? await WeatherService.geocode(query: city), let first = results.first {
                place = first.place
            } else {
                return json(["error": "没有找到城市 \(city)"])
            }
        }

        guard place.isSet else {
            return json(["error": "还没有设置城市，请先让用户在设置里选择常驻城市"])
        }

        do {
            let snapshot = try await WeatherService.fetchMain(latitude: place.latitude, longitude: place.longitude)

            let forecast: [[String: Any]] = snapshot.daily.prefix(3).map { day -> [String: Any] in
                [
                    "date": day.day,
                    "condition": WeatherCode.describe(day.code),
                    "high_c": Int(day.high.rounded()),
                    "low_c": Int(day.low.rounded())
                ]
            }

            var payload: [String: Any] = [
                "city": place.name,
                "temperature_c": Int(snapshot.current.temperature.rounded()),
                "feels_like_c": Int(snapshot.current.apparent.rounded()),
                "condition": WeatherCode.describe(snapshot.current.code),
                "humidity_percent": Int(snapshot.current.humidity.rounded()),
                "wind_kmh": Int(snapshot.current.wind.rounded()),
                "forecast": forecast
            ]

            if let direction = snapshot.current.windDirection {
                payload["wind"] = "\(WindScale.direction(direction)) \(WindScale.force(snapshot.current.wind))级"
            }

            let air = await WeatherService.fetchAirQuality(
                latitude: place.latitude,
                longitude: place.longitude
            )
            if let air {
                payload["aqi"] = air.aqi
                payload["aqi_level"] = air.level
            }

            if !suppressUI {
                CardRegistry.add(.weather(WeatherCard(
                city: place.name,
                temperature: Int(snapshot.current.temperature.rounded()),
                condition: WeatherCode.describe(snapshot.current.code),
                high: Int((snapshot.daily.first?.high ?? snapshot.current.temperature).rounded()),
                low: Int((snapshot.daily.first?.low ?? snapshot.current.temperature).rounded()),
                aqi: air?.aqi,
                aqiLevel: air?.level,
                windDirection: snapshot.current.windDirection.map(WindScale.direction),
                windForce: WindScale.force(snapshot.current.wind)
            )))
            }

            return json(payload)
        } catch {
            return json(["error": "天气查询失败：\(FriendlyError.text(error))"])
        }
    }

    private static func location(suppressUI: Bool = false) async -> String {
        guard let current = await OneShotLocation().request() else {
            return json(["error": "拿不到定位，可能是没有授权"])
        }
        var payload: [String: Any] = [
            "latitude": current.coordinate.latitude,
            "longitude": current.coordinate.longitude
        ]
        if let address = await reverseGeocode(current) {
            payload["address"] = address
        }

        PlaceRegistry.add(.make(
            name: "我的位置",
            address: payload["address"] as? String,
            coordinate: current.coordinate,
            distanceMeters: 0
        ))

        // 深海鲸 2.0：「我在哪」给一张地址卡，卡上可直接导航
        if !suppressUI {
            CardRegistry.add(.place(PlaceCard(
                name: "我的位置",
                address: payload["address"] as? String,
                distanceMeters: nil,
                latitude: current.coordinate.latitude,
                longitude: current.coordinate.longitude
            )))
        }

        return json(payload)
    }

    /// 把坐标换成「上海市黄浦区南京东路」这种能直接说给人听的地址
    private static func reverseGeocode(_ location: CLLocation) async -> String? {
        await withCheckedContinuation { continuation in
            CLGeocoder().reverseGeocodeLocation(location) { placemarks, _ in
                guard let placemark = placemarks?.first else {
                    continuation.resume(returning: nil)
                    return
                }
                let parts = [
                    placemark.locality,
                    placemark.subLocality,
                    placemark.thoroughfare,
                    placemark.name
                ].compactMap { $0 }
                continuation.resume(returning: parts.isEmpty ? nil : parts.joined(separator: " "))
            }
        }
    }

    /// 系统地图的本地搜索：不需要任何 Key，直接用当前位置找附近的店
    private static func nearby(_ args: [String: Any]) async -> String {
        let query = ((args["query"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return json(["error": "缺少要找的东西，比如「咖啡」"])
        }
        guard let current = await OneShotLocation().request() else {
            return json(["error": "拿不到当前位置，可以让用户说一个地名再查"])
        }

        let center = current.coordinate
        let span = Double(min(max((args["radius_m"] as? Int) ?? 2000, 500), 5000))

        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.region = MKCoordinateRegion(
            center: center,
            latitudinalMeters: span,
            longitudinalMeters: span
        )

        let response = await withCheckedContinuation { (continuation: CheckedContinuation<MKLocalSearch.Response?, Never>) in
            MKLocalSearch(request: request).start { result, _ in
                continuation.resume(returning: result)
            }
        }

        guard let response, !response.mapItems.isEmpty else {
            return json(["error": "附近没有搜到「\(query)」，可以换个说法或者扩大范围"])
        }

        let userLocation = CLLocation(latitude: center.latitude, longitude: center.longitude)
        let ordered = response.mapItems.sorted { lhs, rhs in
            let left = lhs.placemark.location.map { userLocation.distance(from: $0) } ?? .greatestFiniteMagnitude
            let right = rhs.placemark.location.map { userLocation.distance(from: $0) } ?? .greatestFiniteMagnitude
            return left < right
        }

        let items: [[String: Any]] = ordered.prefix(6).map { item in
            var entry: [String: Any] = ["name": item.name ?? ""]
            entry["address"] = item.placemark.title ?? ""
            if let spot = item.placemark.location {
                entry["distance_m"] = Int(userLocation.distance(from: spot))
                let coordinate = spot.coordinate
                entry["map_url"] = "https://maps.apple.com/?ll=\(coordinate.latitude),\(coordinate.longitude)&q=\(item.name ?? query)"
            }
            if let phone = item.phoneNumber, !phone.isEmpty {
                entry["phone"] = phone
            }
            return entry
        }

        for item in ordered.prefix(6) {
            guard let spot = item.placemark.location else { continue }
            PlaceRegistry.add(.make(
                name: item.name ?? query,
                address: item.placemark.title,
                coordinate: spot.coordinate,
                distanceMeters: Int(userLocation.distance(from: spot))
            ))
        }

        return json([
            "query": query,
            "lat": center.latitude,
            "lon": center.longitude,
            "results": items
        ])
    }

    private static func news(_ args: [String: Any], settings: SettingsStore, suppressUI: Bool = false) async -> String {
        let kind = ((args["kind"] as? String) ?? "games")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let limit = max(1, min((args["limit"] as? Int) ?? 8, 20))
        let query = ((args["query"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var items: [NewsItem] = []
        switch kind {
        case "llm":
            items = (try? await NewsService.fetchLLMNews(query: settings.aiKeywords)) ?? []
        case "nvidia":
            items = (try? await NewsService.fetchNvidiaNews()) ?? []
        case "china", "domestic":
            if query.isEmpty {
                items = await NewsService.fetchDomesticNews()
            } else {
                items = await NewsService.searchDomesticNews(query: query, limit: limit)
            }
        default:
            items = await NewsService.fetchGameNews()
        }
        if items.isEmpty {
            if kind == "china" || kind == "domestic" {
                let suffix = query.isEmpty ? "" : "和「\(query)」相关的"
                return json(["error": "暂时没有拿到\(suffix)国内新闻"])
            }
            return json(["error": "暂时没有拿到资讯"])
        }

        // 深海鲸 2.0：资讯不再只吐一段文字，前三条直接变成可视化卡片
        if !suppressUI {
            for item in items.prefix(3) {
                CardRegistry.add(.news(NewsCard(
                    title: item.title,
                    source: item.source,
                    summary: item.summary.isEmpty ? nil : String(item.summary.prefix(140)),
                    imageURL: item.imageURL,
                    link: item.link,
                    publishedAt: item.publishedAt,
                    kind: kind
                )))
            }
        }

        // 国内新闻的每一条都登记成可点来源，回答里提到时用户能直接点开
        if kind == "china" || kind == "domestic" {
            for item in items.prefix(limit) {
                guard let link = item.link else { continue }
                SourceRegistry.add(
                    title: item.source.isEmpty ? item.title : "\(item.source)：\(item.title)",
                    url: link,
                    snippet: item.summary
                )
            }
        }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let payload: [[String: Any]] = items.prefix(limit).map { item -> [String: Any] in
            var row: [String: Any] = [
                "title": item.title,
                "source": item.source,
                "summary": String(item.summary.prefix(80))
            ]
            if let link = item.link { row["url"] = link.absoluteString }
            if let date = item.publishedAt { row["published"] = iso.string(from: date) }
            return row
        }
        return json(["kind": kind, "items": payload])
    }

    private static func rankings(_ args: [String: Any], settings: SettingsStore, suppressUI: Bool = false) async -> String {
        let kind = (args["kind"] as? String) ?? "github"
        let limit = max(1, min((args["limit"] as? Int) ?? 10, 20))

        do {
            switch kind {
            case "github":
                // 固定 GitHub 每日涨星 Top 10（since=daily），不再受设置里的本周/本月影响
                let daily = try await GitHubService.fetchDailyTop10(limit: limit)
                let repos = daily.repos
                let items: [[String: Any]] = repos.prefix(limit).map { repo -> [String: Any] in
                    [
                        "rank": repos.firstIndex(of: repo).map { $0 + 1 } ?? 0,
                        "name": repo.fullName,
                        "description": repo.description,
                        "stars": repo.stars,
                        "starsToday": repo.todayStars ?? "",
                        "language": repo.language ?? "",
                        "source": daily.isFallback ? "GitHub Search 近似榜（非今日涨星）" : "GitHub Trending since=daily"
                    ]
                }
                if !suppressUI, !repos.isEmpty {
                    let rows = repos.prefix(10).map { repo in
                        GitHubCardRow(
                            fullName: repo.fullName,
                            language: repo.language,
                            stars: repo.stars,
                            todayStars: repo.todayStars,
                            summary: repo.description.isEmpty ? nil : repo.description,
                            link: repo.url ?? URL(string: "https://github.com/\(repo.fullName)")
                        )
                    }
                    CardRegistry.add(.github(GitHubCard(
                        title: "GitHub 每日涨星 Top 10",
                        rows: rows,
                        footnote: daily.isFallback ? "近 30 天新建高星 · 近似" : "since=daily · 今日新增 ★"
                    )))
                }
                return json(["kind": "GitHub 每日涨星 Top 10", "note": daily.note ?? "", "items": items])

            case "appFree", "appGrossing":
                let chart: AppChart = (kind == "appFree") ? .free : .grossing
                let charts = try await AppStoreRankingService.fetch(chart: chart, region: settings.appStoreRegion)
                let items: [[String: Any]] = charts.prefix(limit).map { item -> [String: Any] in
                    ["rank": item.rank, "name": item.name, "developer": item.developer]
                }
                if !suppressUI, !charts.isEmpty {
                    let rows = charts.prefix(6).map { item in
                        RankingCardRow(
                            rank: item.rank,
                            name: item.name,
                            subtitle: item.developer,
                            note: nil,
                            artworkURL: item.artworkURL,
                            link: item.link
                        )
                    }
                    CardRegistry.add(.ranking(RankingCard(
                        title: "App Store \(chart.rawValue)",
                        kind: kind,
                        rows: rows,
                        footnote: settings.appStoreRegion
                    )))
                }
                return json(["kind": kind, "items": items])

            case "steam":
                let sections = try await SteamService.fetchAll(region: settings.steamRegion)
                let top = sections[.topSellers] ?? []
                let items: [[String: Any]] = top.prefix(limit).map { item -> [String: Any] in
                    [
                        "rank": item.rank,
                        "name": item.name,
                        "price": Format.price(item.finalPrice, currency: item.currency)
                    ]
                }
                if !suppressUI, !top.isEmpty {
                    let rows = top.prefix(6).map { item in
                        RankingCardRow(
                            rank: item.rank,
                            name: item.name,
                            subtitle: item.discount.map { "-\($0)%" },
                            note: Format.price(item.finalPrice, currency: item.currency),
                            artworkURL: item.imageURL,
                            link: URL(string: "https://store.steampowered.com/app/\(item.id)")
                        )
                    }
                    CardRegistry.add(.ranking(RankingCard(
                        title: "Steam 畅销榜",
                        kind: kind,
                        rows: rows,
                        footnote: settings.steamRegion
                    )))
                }
                return json(["kind": "Steam 畅销榜", "items": items])

            default:
                // 热榜：weibo / zhihu / baidu / toutiao / tencent / thepaper（含常见别名）
                guard let source = HotSource.from(kind: kind) else {
                    return json(["error": "未知榜单 \(kind)"])
                }
                let topics = try await HotSearchService.fetch(source)
                let items: [[String: Any]] = topics.prefix(limit).map { topic -> [String: Any] in
                    [
                        "rank": topic.rank,
                        "title": topic.title,
                        "detail": topic.detail,
                        "url": topic.link?.absoluteString ?? ""
                    ]
                }
                if !suppressUI, !topics.isEmpty {
                    let rows = topics.prefix(6).map { topic in
                        RankingCardRow(
                            rank: topic.rank,
                            name: topic.title,
                            subtitle: topic.detail.isEmpty ? nil : topic.detail,
                            note: topic.badge,
                            artworkURL: nil,
                            link: topic.link
                        )
                    }
                    CardRegistry.add(.ranking(RankingCard(
                        title: source.rawValue,
                        kind: source.kind,
                        rows: rows
                    )))
                }
                return json(["kind": source.rawValue, "items": items])
            }
        } catch {
            return json(["error": "榜单获取失败：\(FriendlyError.text(error))"])
        }
    }

    private static func webSearch(_ args: [String: Any]) async -> String {
        let query = ((args["query"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return json(["error": "缺少搜索关键词"])
        }

        let result = await webSearchHits(query, limit: 5)
        if let error = result.error {
            return json(["error": error])
        }
        guard !result.hits.isEmpty else {
            return json(["error": "没有搜到结果，换个关键词试试"])
        }

        // 顺手把这轮用到的网页记下来，界面上会列成「来源」
        for item in result.hits {
            guard let link = URL(string: item.url) else { continue }
            SourceRegistry.add(title: item.title, url: link)
        }

        let items: [[String: Any]] = result.hits.map { item in
            [
                "title": item.title,
                "url": item.url,
                "snippet": item.snippet
            ]
        }
        return json(["query": query, "results": items])
    }

    /// 一次联网搜索的结果（结构化，给深度任务引擎直接用）。
    struct WebSearchHit: Hashable {
        let title: String
        let url: String
        let snippet: String
    }

    struct WebSearchHitsResult {
        let hits: [WebSearchHit]
        let error: String?
    }

    /// 联网搜索的结构化出口：工具调用和深度任务引擎共用同一份 Tavily 请求，
    /// 避免「同一个搜索在两处各写一遍、口径慢慢漂移」。
    /// 只负责查，不登记 `SourceRegistry`——深度任务会把来源写进自己的 StepNote。
    static func webSearchHits(
        _ query: String,
        limit: Int = 5,
        timeout: TimeInterval = 30
    ) async -> WebSearchHitsResult {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return WebSearchHitsResult(hits: [], error: "缺少搜索关键词")
        }
        guard let apiKey = AssistantViewModel.currentTavilyKey else {
            return WebSearchHitsResult(
                hits: [],
                error: "没有配置 Tavily Key，无法联网搜索；国内新闻和热榜可直接用 get_news(kind: \"china\") 或 get_rankings，不需要 Key"
            )
        }
        guard let url = URL(string: "https://api.tavily.com/search") else {
            return WebSearchHitsResult(hits: [], error: "搜索地址无效")
        }

        let safeLimit = min(max(limit, 1), 8)
        let body: [String: Any] = [
            "query": trimmed,
            "max_results": safeLimit,
            "search_depth": "basic"
        ]

        do {
            let data = try await HTTP.postJSON(
                url,
                body: body,
                headers: ["Authorization": "Bearer \(apiKey)"],
                timeout: timeout
            )
            guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let results = root["results"] as? [[String: Any]] else {
                return WebSearchHitsResult(hits: [], error: "搜索没有返回结果")
            }

            let hits: [WebSearchHit] = results.prefix(safeLimit).map { item in
                WebSearchHit(
                    title: item["title"] as? String ?? "",
                    url: item["url"] as? String ?? "",
                    snippet: String((item["content"] as? String ?? "").prefix(400))
                )
            }.filter { !$0.url.isEmpty }

            return WebSearchHitsResult(hits: hits, error: hits.isEmpty ? "没有搜到结果，换个关键词试试" : nil)
        } catch {
            return WebSearchHitsResult(hits: [], error: "搜索失败：\(FriendlyError.text(error))")
        }
    }

    private static let browserUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    private static let safeSession: URLSession = {
        URLSession(configuration: .default, delegate: SafeRedirectDelegate(), delegateQueue: nil)
    }()

    /// 只放行公网地址：防止模型被网页内容引导去读本机、内网或云元数据地址
    nonisolated static func isBlockedHost(_ host: String) -> Bool {
        let lowered = host.lowercased()
        if lowered.isEmpty { return true }
        if lowered == "localhost" || lowered.hasSuffix(".local") { return true }

        let parts = lowered.split(separator: ".").compactMap { Int($0) }
        if parts.count == 4 {
            let first = parts[0]
            let second = parts[1]
            if first == 0 || first == 10 || first == 127 { return true }
            if first == 192 && second == 168 { return true }
            if first == 172 && (16...31).contains(second) { return true }
            if first == 169 && second == 254 { return true }
        }

        if lowered.contains(":") {
            if lowered == "::1" || lowered.hasPrefix("fe80") || lowered.hasPrefix("fc") || lowered.hasPrefix("fd") {
                return true
            }
        }
        return false
    }

    private static func fetchURL(_ args: [String: Any]) async -> String {
        let raw = ((args["url"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return json(["error": "缺少 url"]) }
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return json(["error": "只支持 http/https 链接"])
        }

        if let host = url.host, isBlockedHost(host) {
            return json(["error": "不支持读取本机或内网地址"])
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 25
        request.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")

        do {
            // 下载到临时文件再判断大小：直接 data(for:) 会先把整个响应读进内存，
            // gzip 解压后几百 MB 的页面会直接把 App 撑爆
            let (fileURL, response) = try await safeSession.download(for: request)
            defer { try? FileManager.default.removeItem(at: fileURL) }

            if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                return json(["error": "页面返回 \(http.statusCode)"])
            }

            let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
            let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
            guard size > 0 else { return json(["error": "页面是空的"]) }
            guard size <= 3_000_000 else {
                return json(["error": "页面太大（\(size / 1024) KB），没有读取"])
            }

            guard let data = try? Data(contentsOf: fileURL) else {
                return json(["error": "无法读取页面内容"])
            }
            guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                return json(["error": "无法解码页面内容"])
            }

            let title = firstMatch(html, pattern: "<title[^>]*>([\\s\\S]*?)</title>")
                .map { HTMLText.plain($0) } ?? (url.host ?? url.absoluteString)
                SourceRegistry.add(title: title, url: url)

            // 先去掉导航、页眉页脚这类结构性噪声，否则前几千字全是菜单
            var cleaned = html
            for tag in ["nav", "header", "footer", "aside", "noscript", "svg", "form"] {
                cleaned = cleaned.replacingOccurrences(
                    of: "<\(tag)[\\s\\S]*?</\(tag)>",
                    with: " ",
                    options: [.regularExpression, .caseInsensitive]
                )
            }

            let text = HTMLText.plain(cleaned)
            guard text.count > 40 else {
                return json(["error": "页面没有可读文本，可能是纯 JS 渲染的"])
            }

            return json([
                "url": url.absoluteString,
                "title": title,
                "text": String(text.prefix(4000))
            ])
        } catch {
            return json(["error": "读取失败：\(FriendlyError.text(error))"])
        }
    }

    private static func firstMatch(_ text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges > 1,
              let sub = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[sub])
    }

    private static func remember(_ args: [String: Any]) -> String {
        let fact = ((args["fact"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fact.isEmpty else { return json(["error": "没有可记住的内容"]) }
        let kind = AssistantMemoryFact.Kind(rawValue: (args["kind"] as? String) ?? "event") ?? .event
        let key = ((args["key"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        let hub = MemoryHub.shared
        let before = Set(AssistantMemory.load().map(\.id))
        let layer: MemoryFact.Layer = kind == .event ? .recent : .profile
        let stored = hub.remember(
            fact,
            layer: layer,
            source: "tool",
            key: key.isEmpty ? nil : key,
            kind: kind
        )
        guard stored != nil else { return json(["error": "记忆写入失败"]) }

        // S2：记记忆属于「新增类」，直接执行并留收据；能撤销就挂上反向动作
        let after = AssistantMemory.load()
        if let added = after.first(where: { fact in !before.contains(fact.id) }) {
            ActionReceiptStore.shared.record(
                action: "memory.add",
                target: added.text,
                summary: "记住：\(added.text)",
                payload: .removeMemory(added.id)
            )
        } else {
            ActionReceiptStore.shared.record(
                action: "memory.update",
                target: fact,
                summary: "更新了记忆：\(fact)",
                undoable: false,
                payload: .none
            )
        }

        return json(["remembered": fact, "key": key])
    }

    /// 活动与运动状态：只读聚合，供聊天/语音随时查询；days > 0 时合并近 N 天足迹复盘
    private static func activityStatus(_ args: [String: Any], context: ToolContext) async -> String {
        let monitor = ActivityMonitorService.shared
        let tracker = AppUsageTracker.shared

        let usage: [[String: Any]] = tracker.entries.prefix(6).map { entry in
            [
                "name": entry.name,
                "minutes": entry.minutes
            ]
        }

        var payload: [String: Any] = [
            "steps": monitor.snapshot.steps,
            "distance_km": (monitor.snapshot.distanceMeters / 1000 * 10).rounded() / 10,
            "current_state": monitor.currentStateTitle,
            "walking_minutes": monitor.minutes(monitor.snapshot.walkingSeconds),
            "running_minutes": monitor.minutes(monitor.snapshot.runningSeconds),
            "cycling_minutes": monitor.minutes(monitor.snapshot.cyclingSeconds),
            "away_from_phone_minutes": monitor.minutes(monitor.awayFromPhoneSeconds),
            "longest_focus_minutes": monitor.minutes(monitor.longestFocusSeconds),
            "stationary_minutes": monitor.minutes(monitor.snapshot.stationarySeconds),
            "usage": usage
        ]
        if monitor.authorization != .authorized {
            payload["note"] = "用户还没开启运动与健身权限，只能给到使用分布"
        }

        let days = min(max((args["days"] as? Int) ?? 0, 0), 30)
        guard days > 0 else { return json(payload) }

        // 计步器 / 运动时长兜底（仅今天），有权限才拿得到
        if let steps = await AliveActivityReader.todaySteps() { payload["pedometer_steps"] = steps }
        if let workout = await AliveActivityReader.todayWorkoutSeconds() {
            payload["pedometer_workout_minutes"] = Int(workout / 60)
        }

        let calendar = Calendar.current
        let start = calendar.startOfDay(
            for: calendar.date(byAdding: .day, value: -(days - 1), to: Date()) ?? Date()
        )
        var recent: [[String: Any]] = []
        for day in ExperienceStore.shared.allDays {
            guard let date = ExperienceCalendar.date(fromDayKey: day.dayKey), date >= start else { continue }
            recent.append([
                "day": day.dayKey,
                "steps": day.steps,
                "workout_minutes": Int(day.workoutSeconds / 60),
                "focus_minutes": Int(day.focusSeconds / 60),
                "opens": day.opens,
                "completed_todos": day.completedTodos,
                "diary_written": day.diaryWritten
            ])
        }
        recent.sort { (($0["day"] as? String) ?? "") < (($1["day"] as? String) ?? "") }
        payload["recent_days"] = recent
        payload["window_days"] = days

        let todos = context.todos
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date())) ?? Date()
        payload["active_todos"] = todos.active.count
        payload["todos_overdue"] = todos.active.filter { $0.isOverdue }.count
        payload["todos_due_today"] = todos.active.filter { item in
            guard let due = item.dueDate else { return false }
            return due < endOfToday
        }.count
        payload["open_loops"] = OpenLoopStore.shared.openCount()

        let diaryCount = context.diary.entries.filter { $0.date >= start }.count
        payload["diary_entries"] = diaryCount
        payload["diary_entries_note"] = diaryCount == 0
            ? "近 \(days) 天没有写微日记"
            : "近 \(days) 天写了 \(diaryCount) 篇微日记"

        if (payload["steps"] as? Int ?? 0) == 0 && (payload["pedometer_steps"] as? Int ?? 0) == 0 {
            payload["note"] = "今天还没读到步数：可能是没有运动与健身权限，或者今天还没开始走"
        }
        return json(payload)
    }

    /// 日程提案：只生成卡片，不写库；用户点卡上的「全部写入」才真正落待办
    private static func planDay(_ args: [String: Any]) -> String {
        let raw = (args["items"] as? [[String: Any]]) ?? []
        guard !raw.isEmpty else { return json(["error": "没有给出时间块"]) }

        let intro = ((args["intro"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        var items: [PlanItem] = []
        var echoed: [[String: Any]] = []

        for entry in raw.prefix(4) {
            let title = ((entry["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }

            let timeText = ((entry["time"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let start = planTime(timeText)
            let note = ((entry["note"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let priority = min(max((entry["priority"] as? Int) ?? 1, 0), 2)

            items.append(PlanItem(
                title: title,
                start: start,
                note: note.isEmpty ? nil : note,
                priority: priority
            ))

            var echo: [String: Any] = ["title": title, "time": timeText]
            if let start {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "zh_CN")
                formatter.dateFormat = "M月d日 HH:mm"
                echo["start"] = formatter.string(from: start)
            }
            echoed.append(echo)
        }

        guard !items.isEmpty else { return json(["error": "时间块都缺少标题"]) }

        CardRegistry.add(.plan(PlanCard(
            title: "今天的安排",
            intro: intro.isEmpty ? nil : intro,
            items: items,
            footnote: "点「全部写入」才会真正创建待办"
        )))

        return json([
            "plan": echoed,
            "note": "提案卡已生成；用户点「全部写入」后才会创建待办，不要自己在回答里再列一遍"
        ])
    }

    /// 解析「07:30」「7:30」「7点30」这类时间块；其余交给 NaturalDate
    private static func planTime(_ raw: String) -> Date? {
        let text = raw.replacingOccurrences(of: "：", with: ":").replacingOccurrences(of: " ", with: "")
        guard !text.isEmpty else { return nil }

        let clock = text.replacingOccurrences(of: "点", with: ":")
        let parts = clock.split(separator: ":")
        if parts.count >= 1, parts.count <= 2,
           let hour = Int(parts[0]), (0...23).contains(hour) {
            let minute = parts.count == 2 ? (Int(parts[1]) ?? 0) : 0
            var components = Calendar.current.dateComponents([.year, .month, .day], from: Date())
            components.hour = hour
            components.minute = min(59, max(0, minute))
            components.second = 0
            return Calendar.current.date(from: components)
        }

        return NaturalDate.parse(raw)
    }

    private static func readDiary(_ args: [String: Any], diary: DiaryStore, source: WorkSource?) -> String {
        let days = min(max((args["days"] as? Int) ?? 7, 1), 30)
        guard let since = Calendar.current.date(byAdding: .day, value: -days, to: Date()) else {
            return json(["error": "时间计算失败"])
        }

        let entries = WorkLink.scoped(diary.entries, to: source, link: \.workLink)
            .filter { $0.date >= since }
            .sorted { $0.date > $1.date }

        guard !entries.isEmpty else {
            return json(["result": "最近 \(days) 天没有写日记"])
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"

        let payload: [[String: Any]] = entries.prefix(12).map { entry in
            [
                "date": formatter.string(from: entry.date),
                "text": String(entry.text.prefix(600))
            ]
        }
        return json(["days": days, "count": entries.count, "entries": payload])
    }

    private static func manageTodos(_ args: [String: Any], todos: TodoStore, link: WorkLink?) -> String {
        let action = (args["action"] as? String) ?? "list"
        let active = WorkLink.scoped(todos.active, to: link?.source, link: \.workLink)

        if action == "add" {
            let title = ((args["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return json(["error": "缺少待办内容"]) }

            var item = TodoItem()
            item.title = title
            item.workLink = link

            var warning: String?
            if let raw = (args["due"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
                if let date = NaturalDate.parse(raw) {
                    item.dueDate = date
                } else {
                    warning = "没看懂时间「\(raw)」，先按不限时间记下了"
                }
            }

            todos.add(item)
            VoiceUndo.shared.record(.removeTodo(item.id), label: "加待办「\(title)」")
            // S2：新增直接执行 + 收据（4 秒内可撤销）
            ActionReceiptStore.shared.record(
                action: "todo.add",
                target: title,
                summary: "新建待办「\(title)」",
                after: item.dueDate.map { Format.relative($0) },
                payload: .removeTodo(item.id)
            )
            CardRegistry.add(.todo(TodoCard(
                title: title,
                detail: item.dueDate.map { Format.relative($0) },
                state: .added,
                todoID: item.id
            )))

            var payload: [String: Any] = [
                "added": title,
                "todo_id": item.id.uuidString,
                "active_count": WorkLink.scoped(todos.active, to: link?.source, link: \.workLink).count
            ]
            if let warning {
                payload["warning"] = warning
            }
            return json(payload)
        }

        let items: [[String: Any]] = active.prefix(10).map { item -> [String: Any] in
            [
                "title": item.title,
                "priority": item.priority.label,
                "due": item.dueDate.map { Format.relative($0) } ?? ""
            ]
        }
        return json(["active_count": active.count, "items": items])
    }

    // MARK: - 工具描述与编码

    private static func function(
        name: String,
        description: String,
        properties: [String: [String: Any]],
        required: [String] = []
    ) -> [String: Any] {
        let parameters: [String: Any] = [
            "type": "object",
            "properties": properties,
            "required": required
        ]
        let body: [String: Any] = [
            "name": name,
            "description": description,
            "parameters": parameters
        ]
        return [
            "type": "function",
            "function": body
        ]
    }

    private static func json(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }
}

@MainActor
final class OneShotLocation: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation?, Never>?

    func request() async -> CLLocation? {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            manager.delegate = self
            manager.desiredAccuracy = kCLLocationAccuracyKilometer

            switch manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways:
                requestLocationWithTimeout()
            case .notDetermined:
                // 授权弹窗要等用户，给一个宽松上限；
                // 但绝不能没有上限，否则 continuation 永不返回会把助手永久卡在「思考中」
                manager.requestWhenInUseAuthorization()
                DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
                    self?.finish(nil)
                }
            default:
                finish(nil)
            }
        }
    }

    private func requestLocationWithTimeout() {
        manager.requestLocation()
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            self?.finish(nil)
        }
    }

    private func finish(_ location: CLLocation?) {
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(returning: location)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        finish(locations.last)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(nil)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard continuation != nil else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            requestLocationWithTimeout()
        case .denied, .restricted:
            finish(nil)
        default:
            break
        }
    }
}

/// 拒绝指向内网/本机的重定向，否则一个公网 URL 可以 302 到 127.0.0.1
private final class SafeRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        if let host = request.url?.host, AssistantToolbox.isBlockedHost(host) {
            completionHandler(nil)
        } else {
            completionHandler(request)
        }
    }
}
