import Foundation

/// 从系统分享面板送进「鲸」的内容类型。
enum ShareKind: String, Codable, Hashable, CaseIterable {
    /// Safari / GitHub App 分享出来的链接
    case url
    /// 纯文本、选中的一段话
    case text
    /// 图片：主 App 侧复用 Batch B 的 `AttachmentProcessor` OCR / 视觉链路
    case image
}

/// 分享扩展上的四个快捷动作。
///
/// 全部是**任务指令**：写清要模型做什么、用哪个工具查实据，
/// 不写语气、不写人设、不预设句数——怎么组织答案交还给模型本身。
enum ShareAction: String, Codable, Hashable, CaseIterable, Identifiable {
    case summarize
    case readRepo
    case makeTodos
    case chat
    /// Phase 3：不发给模型，直接收进本机资料库
    case keepInLibrary

    var id: String { rawValue }

    var title: String {
        switch self {
        case .summarize: return "总结要点"
        case .readRepo: return "深读仓库"
        case .makeTodos: return "拆成待办"
        case .chat: return "带入对话"
        case .keepInLibrary: return "存进资料库"
        }
    }

    var symbol: String {
        switch self {
        case .summarize: return "text.alignleft"
        case .readRepo: return "shippingbox.fill"
        case .makeTodos: return "checklist"
        case .chat: return "bubble.left.and.bubble.right.fill"
        case .keepInLibrary: return "tray.and.arrow.down.fill"
        }
    }

    /// 主 App 打开后是直接发出去，还是只填进输入框等用户补一句。
    /// 「带入对话」必须停在输入框：用户点它是想把链接当聊天的开场，不是要一个固定回答。
    var autoSend: Bool {
        switch self {
        case .chat, .keepInLibrary: return false
        default: return true
        }
    }

    /// 交给模型的任务模板。`chat` 没有模板，正文直接当问题用；
    /// `keepInLibrary` 完全不走模型，由主 App 本地写库，所以模板也是空的。
    var template: String {
        switch self {
        case .summarize:
            return """
            把下面这份内容读一遍，先 web_search 或 fetch_url 把正文抓回来再回答，然后说清：
            1. 它讲的核心结论是什么
            2. 支撑结论的关键事实与数据
            3. 有哪些前提、限制或需要留意的坑
            抓不到正文就直说哪一部分没拿到，别猜。
            """
        case .readRepo:
            return """
            深读这个 GitHub 仓库：先用 github_repo_brief 拿到仓库信息与 README 再回答，然后说清：
            1. 它到底做什么、解决什么问题
            2. 核心架构与关键模块
            3. 安装与运行步骤（给出可直接复制的命令）
            4. 适合用的场景与不该用的场景
            """
        case .makeTodos:
            return """
            把下面这段内容拆成具体、可执行的待办，然后用 manage_todos 逐条记进待办列表：
            今天能做的不要给截止时间，必须排期的写清时间；拆完只回一句记了几条、分别是哪几条。
            """
        case .chat, .keepInLibrary:
            return ""
        }
    }
}

/// 分享载荷。扩展写 App Group 共享目录，主 App 读出来消费；
/// 无 App Group 时**只把安全编码后的短内容**塞进 `gamemate://share` 链接兜底。
struct SharePayload: Identifiable, Codable, Hashable {
    let id: UUID
    let kind: ShareKind
    /// 链接原文（`https://…`）；没有就是 nil
    let url: String?
    /// 文本正文；没有就是 nil
    let text: String?
    let action: ShareAction
    /// 图片写在共享收件箱目录里的相对路径；App Group 不可用时一律 nil
    let imageRelativePath: String?
    let createdAt: Date

    init(
        id: UUID = UUID(),
        kind: ShareKind,
        url: String? = nil,
        text: String? = nil,
        action: ShareAction = .chat,
        imageRelativePath: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.url = Self.cleaned(url)
        self.text = Self.cleaned(text)
        self.action = action
        self.imageRelativePath = Self.cleaned(imageRelativePath)
        self.createdAt = createdAt
    }

    /// 逐字段容错：扩展与主 App 版本不一致时也不能让一条分享整条丢掉
    private enum CodingKeys: String, CodingKey {
        case id, kind, url, text, action, imageRelativePath, createdAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let value = try? container.decodeIfPresent(UUID.self, forKey: .id) {
            id = value
        } else {
            id = UUID()
        }

        let rawKind = (try? container.decodeIfPresent(String.self, forKey: .kind)) ?? ""
        kind = ShareKind(rawValue: rawKind) ?? .text

        if let value = try? container.decodeIfPresent(String.self, forKey: .url) {
            url = Self.cleaned(value)
        } else {
            url = nil
        }
        if let value = try? container.decodeIfPresent(String.self, forKey: .text) {
            text = Self.cleaned(value)
        } else {
            text = nil
        }

        let rawAction = (try? container.decodeIfPresent(String.self, forKey: .action)) ?? ""
        action = ShareAction(rawValue: rawAction) ?? .chat

        if let value = try? container.decodeIfPresent(String.self, forKey: .imageRelativePath) {
            imageRelativePath = Self.cleaned(value)
        } else {
            imageRelativePath = nil
        }

        if let value = try? container.decodeIfPresent(Date.self, forKey: .createdAt) {
            createdAt = value
        } else {
            createdAt = Date()
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encodeIfPresent(url, forKey: .url)
        try container.encodeIfPresent(text, forKey: .text)
        try container.encode(action, forKey: .action)
        try container.encodeIfPresent(imageRelativePath, forKey: .imageRelativePath)
        try container.encode(createdAt, forKey: .createdAt)
    }

    /// 有没有真正的内容可以给模型
    var isEmpty: Bool {
        url == nil && text == nil && imageRelativePath == nil
    }

    /// 弹窗上那行「分享过来的是什么」
    var headline: String {
        if let text, !text.isEmpty {
            return Self.preview(text, limit: 90)
        }
        if let url, !url.isEmpty {
            return url
        }
        if imageRelativePath != nil {
            return "一张图片"
        }
        return "没有可识别的内容"
    }

    /// 弹窗上的第二行：域名 / 字数 / 图片说明
    var detail: String {
        if let url, !url.isEmpty {
            let host = SharePayloadLink.parsedHost(url)
            return host.isEmpty ? url : host
        }
        if let text, !text.isEmpty {
            return "\(text.count) 字"
        }
        if imageRelativePath != nil {
            return "图片会一起带入对话"
        }
        return ""
    }

    /// 真正交给模型的正文：动作模板在前，分享内容在后。
    /// 只有任务指令 + 原内容，没有任何语气包装。
    var prompt: String {
        let content = sharedBody
        let template = action.template.trimmingCharacters(in: .whitespacesAndNewlines)
        if template.isEmpty { return content }
        if content.isEmpty { return template }
        return template + "\n\n" + content
    }

    /// 分享进来的原始内容块
    var sharedBody: String {
        var pieces: [String] = []
        if let url, !url.isEmpty {
            pieces.append("链接：" + url)
        }
        if let text, !text.isEmpty {
            pieces.append("正文：\n" + text)
        }
        if imageRelativePath != nil {
            pieces.append("（附图已随本条带入对话，请结合图片内容回答）")
        }
        return pieces.joined(separator: "\n\n")
    }

    /// 换一个动作，内容不动（主 App 也可能按需重发）
    func withAction(_ action: ShareAction) -> SharePayload {
        SharePayload(
            id: id,
            kind: kind,
            url: url,
            text: text,
            action: action,
            imageRelativePath: imageRelativePath,
            createdAt: createdAt
        )
    }

    // MARK: - 内部

    /// 去掉首尾空白；空串归一成 nil，界面少一层判空
    static func cleaned(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 摘要截断：按字符切，绝不在中间切开一个 emoji
    static func preview(_ text: String, limit: Int) -> String {
        let flattened = text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard limit > 0 else { return "" }
        guard flattened.count > limit else { return flattened }
        return String(flattened.prefix(limit)) + "…"
    }
}

/// `gamemate://share` 编解码。
///
/// 免签 / 无 App Group 的免费自签环境里，共享容器会返回 nil，
/// 这条链接就是唯一的传递通道，所以它必须自己处理长度与转义：
/// - 只编码 RFC 3986 保留字符之外的字符，`+` 也编码（避免被当成空格）；
/// - 文本超长按字符安全截断并留一个「…」，绝不让 URL 长到被系统丢弃。
enum SharePayloadLink {
    /// 路由 host：`gamemate://share`
    static let host = "share"

    /// 兜底链接里文本的字符上限。中文百分号编码后一个字符最多 9 字节，
    /// 600 字符仍在 iOS 可安全处理的 URL 长度内。
    static let maxTextLength = 600
    /// 兜底链接里链接串的上限
    static let maxURLLength = 1024

    /// 只保留 unreserved 字符，其余全部百分号编码
    private static let unreserved: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return set
    }()

    /// 组装兜底链接。内容为空也返回打开对话的链接，主 App 不会白屏。
    static func link(for payload: SharePayload) -> URL {
        var pairs: [(String, String)] = []
        pairs.append(("id", payload.id.uuidString))
        pairs.append(("kind", payload.kind.rawValue))
        pairs.append(("action", payload.action.rawValue))
        if let url = payload.url {
            pairs.append(("url", clamp(url, limit: maxURLLength)))
        }
        if let text = payload.text {
            pairs.append(("text", clamp(text, limit: maxTextLength)))
        }

        let query = pairs
            .map { encode($0.0) + "=" + encode($0.1) }
            .joined(separator: "&")
        if let url = URL(string: "gamemate://" + host + "?" + query) {
            return url
        }
        // 理论上到不了：所有值都已百分号编码。真到了也给一条能开对话的链接
        return URL(string: "gamemate://" + host)!
    }

    /// 这条 URL 是不是 `gamemate://share…`；主 App 的路由据此分流
    static func isShareLink(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "gamemate" else { return false }
        let host = (url.host ?? "").lowercased()
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        return (host.isEmpty ? path : host) == Self.host
    }

    /// 从 `gamemate://share?id=<uuid>` 里取共享目录文件名用的 id。
    /// 兜底链接也带 id，但内容在参数里——调用方应先按 id 读共享目录，读不到再用内容参数。
    static func payloadID(from url: URL) -> UUID? {
        guard isShareLink(url) else { return nil }
        return queryItems(of: url)["id"].flatMap { UUID(uuidString: $0) }
    }

    /// 解析兜底链接。不是 share 路由就返回 nil，坏链接绝不把用户带离当前页面。
    static func payload(from url: URL) -> SharePayload? {
        guard isShareLink(url) else { return nil }
        let host = (url.host ?? "").lowercased()
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let target = host.isEmpty ? path : host
        guard target == Self.host else { return nil }

        let items = queryItems(of: url)
        func value(_ name: String) -> String? { items[name] }

        guard !items.isEmpty else { return nil }

        let id = value("id").flatMap { UUID(uuidString: $0) } ?? UUID()
        let rawKind = value("kind") ?? ""
        let rawAction = value("action") ?? ""
        let urlText = value("url")
        let text = value("text")

        let kind = ShareKind(rawValue: rawKind) ?? inferredKind(url: urlText, text: text)
        let action = ShareAction(rawValue: rawAction) ?? .chat

        let payload = SharePayload(
            id: id,
            kind: kind,
            url: urlText.map { clamp($0, limit: maxURLLength) },
            text: text.map { clamp($0, limit: maxTextLength) },
            action: action,
            imageRelativePath: nil
        )
        return payload.isEmpty ? nil : payload
    }

    // MARK: - 内部

    /// 自己实现的查询串解析：`URLComponents.queryItems` 会把 `+` 当空格，
    /// 这里要的是「编码成什么就解出什么」的可预测行为。
    private static func queryItems(of url: URL) -> [String: String] {
        var result: [String: String] = [:]
        guard let raw = url.query, !raw.isEmpty else { return result }
        for pair in raw.split(separator: "&") {
            let pieces = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let name = pieces.first.map(String.init) else { continue }
            let rawValue = pieces.count > 1 ? String(pieces[1]) : ""
            let key = decode(name)
            guard !key.isEmpty else { continue }
            result[key] = decode(rawValue)
        }
        return result
    }

    private static func encode(_ raw: String) -> String {
        raw.addingPercentEncoding(withAllowedCharacters: unreserved) ?? raw
    }

    private static func decode(_ raw: String) -> String {
        raw.removingPercentEncoding ?? raw
    }

    /// 只写了 url / text 没写 kind 时按内容判断，主 App 不会拿错渲染分支
    private static func inferredKind(url: String?, text: String?) -> ShareKind {
        if let url, !url.isEmpty { return .url }
        if let text, !text.isEmpty { return .text }
        return .text
    }

    /// 超长安全截断：按字符切，末尾留一个「…」表示后面还有内容。
    /// 已经不超过上限时原样返回（对已截断内容再截断结果不变）。
    static func clamp(_ text: String, limit: Int) -> String {
        guard limit > 0 else { return "" }
        guard text.count > limit else { return text }
        return String(text.prefix(limit)) + "…"
    }

    /// 从链接里抠出站点名：`https://www.apple.com/x` → `apple.com`
    static func parsedHost(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = URL(string: trimmed), let host = value.host else { return "" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}