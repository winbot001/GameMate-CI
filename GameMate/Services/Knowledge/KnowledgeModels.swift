import Foundation

/// 一份资料进库的来源。存的是这条资料「怎么进来的」，不是文件格式：
/// 同一份 PDF 从附件收进来是 `pdf`，从分享扩展收进来还是 `pdf`，
/// 而 AI 回答收进来是 `chatAnswer`，定时简报收进来是 `briefing`。
enum KnowledgeSourceKind: String, Codable, CaseIterable, Identifiable, Hashable {
    case pdf
    case web
    case chatAnswer
    case file
    case briefing
    case note

    var id: String { rawValue }

    /// 资料库筛选器上的短标签
    var title: String {
        switch self {
        case .pdf: return "PDF"
        case .web: return "网页"
        case .chatAnswer: return "对话回答"
        case .file: return "文件"
        case .briefing: return "简报"
        case .note: return "笔记"
        }
    }

    var symbol: String {
        switch self {
        case .pdf: return "doc.richtext"
        case .web: return "link"
        case .chatAnswer: return "bubble.left.and.bubble.right"
        case .file: return "doc.text"
        case .briefing: return "tray.full"
        case .note: return "square.and.pencil"
        }
    }

    /// 从工具箱里选进来的文件按后缀判断来源
    static func fromFileExtension(_ raw: String) -> KnowledgeSourceKind {
        switch raw.lowercased() {
        case "pdf": return .pdf
        case "html", "htm", "url", "webloc": return .web
        case "md", "markdown", "txt", "text": return .file
        default: return .file
        }
    }
}

/// 资料库里的一份文档。
///
/// `id` 用 UUID 字符串直接落 SQLite 的 TEXT 主键，省掉两次类型转换；
/// `sourceURL` 既是去重键也是最精确的出处，正文片段检索命中后能直接点回原处。
struct KnowledgeDocument: Identifiable, Hashable {
    let id: String
    var title: String
    var sourceKind: KnowledgeSourceKind
    var sourceURL: String?
    var createdAt: Date
    var charCount: Int
    var chunkCount: Int
    var summary: String
    var tags: [String]
    /// 正文指纹：没有 `sourceURL` 时用它做去重（同内容重复收进来只留一份）
    var contentHash: String

    init(
        id: String = UUID().uuidString,
        title: String,
        sourceKind: KnowledgeSourceKind,
        sourceURL: String? = nil,
        createdAt: Date = Date(),
        charCount: Int = 0,
        chunkCount: Int = 0,
        summary: String = "",
        tags: [String] = [],
        contentHash: String = ""
    ) {
        self.id = id
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sourceKind = sourceKind
        let cleanedURL = sourceURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sourceURL = (cleanedURL?.isEmpty ?? true) ? nil : cleanedURL
        self.createdAt = createdAt
        self.charCount = max(0, charCount)
        self.chunkCount = max(0, chunkCount)
        self.summary = summary
        self.tags = tags
        self.contentHash = contentHash
    }

    /// 界面上那一行「PDF · 12 个片段 · 3800 字」
    var metaLine: String {
        var pieces: [String] = [sourceKind.title]
        if chunkCount > 0 { pieces.append("\(chunkCount) 个片段") }
        if charCount > 0 { pieces.append("\(charCount) 字") }
        return pieces.joined(separator: " · ")
    }

    /// 中文日期（24 小时制）
    var dateText: String { Format.zhDay(createdAt) }
}

/// 一个切片。`pageNumber` 保留 PDF 原始页码，`sectionTitle` 保留最近的标题。
struct KnowledgeChunkRecord: Identifiable, Hashable {
    let chunkID: String
    let docID: String
    let chunkIndex: Int
    let pageNumber: Int?
    let content: String
    let tokens: String

    var id: String { chunkID }

    /// 「第 4 页 · 片段 3」
    var positionText: String {
        var pieces: [String] = []
        if let pageNumber { pieces.append("第 \(pageNumber) 页") }
        pieces.append("片段 \(chunkIndex + 1)")
        return pieces.joined(separator: " · ")
    }
}

/// 一条检索命中。`score` 已经翻成正数：越大越相关（FTS5 的 bm25 是负数越小越好）。
struct KnowledgeHit: Identifiable, Hashable {
    let chunkID: String
    let docID: String
    let docTitle: String
    let pageNumber: Int?
    let snippet: String
    let score: Double
    let sourceURL: String?
    let createdAt: Date
    let sourceKind: KnowledgeSourceKind

    var id: String { chunkID }

    /// 回答里引用的出处：「资料库 · 《xxx.pdf》第 4 页」
    var citationTitle: String {
        var text = "资料库 · 《" + docTitle + "》"
        if let pageNumber { text += "第 \(pageNumber) 页" }
        return text
    }
}

/// 资料库总量统计
struct KnowledgeStatistics: Equatable {
    var documentCount: Int = 0
    var chunkCount: Int = 0
    var charCount: Int = 0
    var countsByKind: [KnowledgeSourceKind: Int] = [:]

    var isEmpty: Bool { documentCount == 0 }

    /// 「12 份资料 · 148 个片段 · 5.2 万字」
    var headline: String {
        guard documentCount > 0 else { return "还没有收进任何资料" }
        let chars = charCount >= 10_000
            ? String(format: "%.1f", Double(charCount) / 10_000) + " 万字"
            : "\(charCount) 字"
        return "\(documentCount) 份资料 · \(chunkCount) 个片段 · \(chars)"
    }

    func count(for kind: KnowledgeSourceKind) -> Int {
        countsByKind[kind] ?? 0
    }
}

/// 入库结果。`.duplicate` 不是失败：就是「这份已经在库里了」，界面上给一句实话。
enum KnowledgeInsertOutcome: Equatable {
    case inserted(KnowledgeDocument)
    case duplicate(KnowledgeDocument)

    var document: KnowledgeDocument {
        switch self {
        case .inserted(let document), .duplicate(let document): return document
        }
    }

    var isNew: Bool {
        if case .inserted = self { return true }
        return false
    }

    /// 4 秒收据条上的那句话
    var receiptSummary: String {
        isNew
            ? "收进资料库：《\(document.title)》"
            : "资料库里已经有《\(document.title)》了"
    }
}

/// 资料库自己的错误：全部带人话描述，界面直接展示，不吞不猜。
enum KnowledgeBaseError: LocalizedError, Equatable {
    case databaseUnavailable(String)
    case sqlite(String, code: Int32)
    case emptyContent
    case documentNotFound(String)

    var errorDescription: String? {
        switch self {
        case .databaseUnavailable(let detail):
            return "资料库打不开：\(detail)"
        case .sqlite(let detail, let code):
            return "资料库操作失败（\(code)）：\(detail)"
        case .emptyContent:
            return "这份内容里没有可入库的文字"
        case .documentNotFound:
            return "资料库里找不到这份资料"
        }
    }
}