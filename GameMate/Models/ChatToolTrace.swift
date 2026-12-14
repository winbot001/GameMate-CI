import Foundation

/// 一次工具调用的过程记录。
///
/// 它跟着消息一起落盘：回答顶部那个「已查 2 项工具 · 5 个来源」的折叠卡就是从这里读的。
/// 每个字段都用 `decodeIfPresent` 兜底，旧会话文件里没有这些键也能正常读出来。
struct ChatToolTrace: Identifiable, Hashable, Codable {
    /// 单步状态：进行中 / 完成 / 失败 / 降级（例如 GitHub Trending 解析失败退回近似榜）
    enum Status: String, Codable, Hashable {
        case running
        case success
        case failed
        case fallback

        var label: String {
            switch self {
            case .running: return "进行中"
            case .success: return "完成"
            case .failed: return "失败"
            case .fallback: return "降级"
            }
        }

        /// 失败或降级都要在过程卡上显式标出来，不能让用户以为查到了
        var isFailure: Bool {
            self == .failed || self == .fallback
        }
    }

    let id: String
    let toolName: String
    /// 说人话的标题：「读取 GitHub README」「查今日步数与足迹」「查行情」
    let displayTitle: String
    /// 入参摘要：「深度求索/DeepSeek-V3」「上海」「自选股」
    let querySummary: String
    let status: Status
    let durationMs: Int
    /// 结果的一句话摘要：「12.3k stars · TypeScript」「今天 6823 步」
    let resultBrief: String

    init(
        id: String = UUID().uuidString,
        toolName: String,
        displayTitle: String,
        querySummary: String = "",
        status: Status = .running,
        durationMs: Int = 0,
        resultBrief: String = ""
    ) {
        self.id = id
        self.toolName = toolName
        self.displayTitle = displayTitle
        self.querySummary = querySummary
        self.status = status
        self.durationMs = durationMs
        self.resultBrief = resultBrief
    }

    /// 秒数，给界面显示「1.2s」
    var durationText: String {
        if durationMs <= 0 { return "" }
        if durationMs < 1000 { return "\(durationMs)ms" }
        return String(format: "%.1fs", Double(durationMs) / 1000)
    }

    private enum CodingKeys: String, CodingKey {
        case id, toolName, displayTitle, querySummary, status, durationMs, resultBrief
    }

    /// 逐字段容错：老文件缺字段、字段类型不对都不该让整条消息消失
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decode(String.self, forKey: .id)) ?? UUID().uuidString
        toolName = (try? container.decode(String.self, forKey: .toolName)) ?? ""
        displayTitle = (try? container.decode(String.self, forKey: .displayTitle)) ?? ""
        querySummary = (try? container.decode(String.self, forKey: .querySummary)) ?? ""
        status = (try? container.decode(Status.self, forKey: .status)) ?? .success
        durationMs = (try? container.decode(Int.self, forKey: .durationMs)) ?? 0
        resultBrief = (try? container.decode(String.self, forKey: .resultBrief)) ?? ""
    }
}

/// 一条外部 / GitHub 查证来源。相对 `ChatSource` 多了域名与摘要，展开后能看清「为什么引用它」。
struct ChatSourceLink: Identifiable, Hashable, Codable {
    let title: String
    let url: String
    let domain: String
    let snippet: String

    var id: String { url.isEmpty ? title : url }

    /// 可点击直链；拼不出来就返回 nil，界面上不做成按钮
    var link: URL? {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let value = URL(string: trimmed),
              let scheme = value.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        return value
    }

    /// 站内路由（`gamemate://knowledge…` 等）：点击交给 AppRouter，不交给系统浏览器。
    /// 只认路由表里存在的链接，坏深链仍然不可点。
    var inAppLink: URL? {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let value = URL(string: trimmed),
              value.scheme?.lowercased() == GameMateDeepLink.scheme,
              GameMateDeepLink.route(for: value) != nil else {
            return nil
        }
        return value
    }

    /// 界面上能不能把这条来源做成按钮
    var isClickable: Bool { inAppLink != nil || link != nil }

    init(title: String, url: String, domain: String? = nil, snippet: String = "") {
        self.title = title
        self.url = url
        self.snippet = snippet

        let host = (domain ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !host.isEmpty {
            self.domain = host
        } else {
            let raw = url.trimmingCharacters(in: .whitespacesAndNewlines)
            let parsed = ChatSourceLink.parsedHost(raw)
            self.domain = parsed
        }
    }

    private enum CodingKeys: String, CodingKey {
        case title, url, domain, snippet
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? container.decode(String.self, forKey: .title)) ?? ""
        url = (try? container.decode(String.self, forKey: .url)) ?? ""
        snippet = (try? container.decode(String.self, forKey: .snippet)) ?? ""
        let stored = (try? container.decode(String.self, forKey: .domain)) ?? ""
        domain = stored.isEmpty ? Self.parsedHost(url) : stored
    }

    /// 从 URL 里抠出站点名：`https://www.apple.com/x` → `apple.com`
    static func parsedHost(_ raw: String) -> String {
        guard let value = URL(string: raw), let host = value.host else { return "" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// 折叠胶囊上那一行字的算法。纯函数，界面和单测读的是同一份结果。
enum ChatToolTraceCopy {
    /// 执行中的实时胶囊：「正在查 GitHub README · 5 个来源…」
    static func runningLine(traces: [ChatToolTrace], sourceCount: Int) -> String {
        let active = traces.last(where: { $0.status == .running }) ?? traces.last
        let title = (active?.displayTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var text = "正在" + (title.isEmpty ? "处理" : title)
        if sourceCount > 0 {
            text += " · \(sourceCount) 个来源"
        }
        return text + "…"
    }

    /// 完成后的折叠胶囊：「已查 2 项工具 · 5 个来源 · 思考过程 3.2s」
    /// 没有工具、没有来源、没有思考流时返回 nil，界面上不出现这条。
    static func collapsedLine(
        traces: [ChatToolTrace],
        sourceCount: Int,
        reasoningSeconds: Double
    ) -> String? {
        var pieces: [String] = []

        if !traces.isEmpty {
            pieces.append("已查 \(traces.count) 项工具")
        }
        if sourceCount > 0 {
            pieces.append("\(sourceCount) 个来源")
        }
        if reasoningSeconds > 0 {
            pieces.append(reasoningLine(seconds: reasoningSeconds))
        }

        guard !pieces.isEmpty else { return nil }
        return pieces.joined(separator: " · ")
    }

    /// 只有思考流、没有工具时的折叠文案
    static func reasoningLine(seconds: Double) -> String {
        seconds > 0
            ? "思考过程 · " + String(format: "%.1fs", seconds)
            : "思考过程"
    }
}