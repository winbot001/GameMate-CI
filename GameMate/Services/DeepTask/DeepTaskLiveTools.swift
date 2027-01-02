import Foundation

/// 生产环境的真实工具适配器：深度任务只调这里，不自己造数据。
///
/// - `.webSearch` → 既有 `web_search` 的 Tavily 出口（结构化命中）
/// - `.githubRepo` → `GitHubService.repoDetail`（仓库实据 + README）
/// - `.knowledgeBase` → Phase 3 的 `KnowledgeBaseStore`（本机资料库）
/// - `.stock` → `StockService`（真实行情）
/// - `.discover` → `NewsService`（今日资讯）
///
/// 任何一路拿不到东西都返回带 `error` 的结果：由 Step Gate 判定降级，
/// 引擎据此改词重试或如实标注缺口，绝不编参数。
@MainActor
final class DeepTaskLiveTools: DeepTaskToolProviding {
    func run(tool: DeepTaskToolKind, query: String, timeout: TimeInterval) async -> DeepTaskToolOutcome {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure("这一步没有可用的检索词")
        }

        switch tool {
        case .webSearch:
            return await webSearch(trimmed, timeout: timeout)
        case .githubRepo:
            return await githubRepo(trimmed, timeout: timeout)
        case .knowledgeBase:
            return await knowledgeBase(trimmed)
        case .stock:
            return await stock(trimmed, timeout: timeout)
        case .discover:
            return await discover(trimmed, timeout: timeout)
        case .synthesis:
            // 汇总步骤不查外部数据，引擎不会走到这里；真走到了就如实说
            return .failure("汇总步骤不查外部工具")
        }
    }

    // MARK: - 联网

    private func webSearch(_ query: String, timeout: TimeInterval) async -> DeepTaskToolOutcome {
        let result = await AssistantToolbox.webSearchHits(query, limit: 5, timeout: timeout)
        if let error = result.error, result.hits.isEmpty {
            return .failure(error)
        }
        guard !result.hits.isEmpty else {
            return .failure("没有搜到结果")
        }

        var facts: [String] = []
        var sources: [ChatSourceLink] = []
        for hit in result.hits {
            let title = hit.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let snippet = hit.snippet.trimmingCharacters(in: .whitespacesAndNewlines)
            if snippet.isEmpty {
                facts.append(title.isEmpty ? hit.url : title)
            } else {
                facts.append((title.isEmpty ? "" : title + "：") + snippet)
            }
            sources.append(ChatSourceLink(
                title: title.isEmpty ? ChatSourceLink.parsedHost(hit.url) : title,
                url: hit.url,
                snippet: snippet
            ))
        }
        return DeepTaskToolOutcome(facts: facts, sources: sources)
    }

    // MARK: - GitHub

    private func githubRepo(_ query: String, timeout: TimeInterval) async -> DeepTaskToolOutcome {
        guard let detail = await GitHubService.repoDetail(matching: query, timeout: timeout) else {
            return .failure("没找到匹配的 GitHub 仓库")
        }

        var facts: [String] = ["仓库：\(detail.fullName)"]
        if !detail.description.isEmpty {
            facts.append("简介：\(detail.description)")
        }
        if !detail.language.isEmpty {
            facts.append("主要语言：\(detail.language)")
        }
        facts.append("总星数：\(detail.stars)")
        if !detail.topics.isEmpty {
            facts.append("标签：" + detail.topics.joined(separator: "、"))
        }
        if let readme = detail.readme, !readme.isEmpty {
            facts.append("README 摘录：" + String(readme.prefix(600)))
        }

        var metrics: [String: String] = [:]
        let digits = detail.stars.filter { $0.isNumber }
        if !digits.isEmpty, let stars = DeepTaskReportComposer.numericValue(digits) {
            metrics["星数"] = String(format: "%.0f", stars)
        }

        var sources: [ChatSourceLink] = []
        if let url = detail.url, !url.isEmpty {
            sources.append(ChatSourceLink(
                title: detail.fullName,
                url: url,
                snippet: String(detail.description.prefix(200))
            ))
        }
        return DeepTaskToolOutcome(facts: facts, metrics: metrics, sources: sources)
    }

    // MARK: - 本机资料库（Phase 3）

    private func knowledgeBase(_ query: String) async -> DeepTaskToolOutcome {
        // 统一走 MemoryHub 的唯一门面：不再直接同步调用 KnowledgeBaseStore，
        // 同时享受「库不可用就返回空结果」的防线与引擎侧的超时护栏。
        let hits = await MemoryHub.shared.searchKnowledge(query: query, limit: 5)
        guard !hits.isEmpty else {
            return .failure("本机资料库里没有匹配内容")
        }

        var facts: [String] = []
        var sources: [ChatSourceLink] = []
        for hit in hits {
            let snippet = hit.snippet.trimmingCharacters(in: .whitespacesAndNewlines)
            facts.append(hit.citationTitle + (snippet.isEmpty ? "" : "：" + snippet))
            if let raw = hit.sourceURL, let link = ChatSourceLink(title: hit.docTitle, url: raw).link {
                sources.append(ChatSourceLink(
                    title: "资料库 · 《\(hit.docTitle)》",
                    url: link.absoluteString,
                    snippet: String(snippet.prefix(200))
                ))
            }
        }
        return DeepTaskToolOutcome(facts: facts, sources: sources)
    }

    // MARK: - 行情

    private func stock(_ query: String, timeout: TimeInterval) async -> DeepTaskToolOutcome {
        let matches = (try? await StockService.search(query, timeout: timeout)) ?? []
        guard let first = matches.first else {
            return .failure("没有找到这个标的")
        }
        let quotes = (try? await StockService.quotes(for: [first.code], timeout: timeout)) ?? []
        guard let quote = quotes.first else {
            return .failure("没拿到「\(first.name)」的行情")
        }

        let facts: [String] = [
            "\(quote.name)（\(quote.code)）最新价 \(quote.priceText)",
            "涨跌 \(quote.changeText)（\(quote.percentText)），行情时间 \(quote.time)",
            "今日最高 \(String(format: "%.2f", quote.high))、最低 \(String(format: "%.2f", quote.low))、成交额 \(String(format: "%.0f", quote.turnover)) 万元"
        ]
        let metrics: [String: String] = [
            "最新价": quote.priceText,
            "涨跌幅": quote.percentText
        ]
        let url = "https://gu.qq.com/\(quote.code)/gp"
        let sources = [ChatSourceLink(
            title: "\(quote.name) 行情",
            url: url,
            domain: "gu.qq.com",
            snippet: "最新价 \(quote.priceText)，\(quote.percentText)"
        )]
        return DeepTaskToolOutcome(facts: facts, metrics: metrics, sources: sources)
    }

    // MARK: - 今日资讯

    private func discover(_ query: String, timeout: TimeInterval) async -> DeepTaskToolOutcome {
        let items: [NewsItem]
        if query.contains("游戏") {
            items = await NewsService.fetchGameNews(timeout: timeout)
        } else {
            // 国内公开新闻源按关键词过滤 + 既有话题源（Hacker News / 扩展 feed）合并
            let filtered = await NewsService.searchDomesticNews(query: query, timeout: timeout, limit: 20)
            let topic = (try? await NewsService.fetchTopicNews(query: query, timeout: timeout)) ?? []
            let merged = NewsService.dedupeAndSort(filtered + topic, limit: 60)
            items = merged.isEmpty ? await NewsService.fetchGameNews(timeout: timeout) : merged
        }

        guard !items.isEmpty else {
            return .failure("今天这一路资讯没有拿到内容")
        }

        var facts: [String] = []
        var sources: [ChatSourceLink] = []
        for item in items.prefix(8) {
            let summary = item.summary.trimmingCharacters(in: .whitespacesAndNewlines)
            facts.append(item.title + (summary.isEmpty ? "" : "：" + String(summary.prefix(200))))
            if let link = item.link {
                sources.append(ChatSourceLink(
                    title: item.title,
                    url: link.absoluteString,
                    domain: item.source.isEmpty ? nil : item.source,
                    snippet: String(summary.prefix(200))
                ))
            }
        }
        return DeepTaskToolOutcome(facts: facts, sources: sources)
    }
}