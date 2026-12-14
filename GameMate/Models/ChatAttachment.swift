import Foundation

/// 对话附件类型。只区分「怎么读」的几大类，不跟着文件后缀乱长：
/// - `image`：相册 / 拍照图，按当前模型能力走原生视觉或本地 OCR
/// - `pdf`：PDFKit 逐页取字，扫描版降级 Vision OCR
/// - `text`：纯文本 / Markdown / 代码 / JSON / CSV，UTF-8 读取
/// - `file`：能选但读不出正文的其它文件，只保留原件与元数据
enum ChatAttachmentKind: String, Codable, CaseIterable {
    case image
    case pdf
    case text
    case file

    var title: String {
        switch self {
        case .image: return "图片"
        case .pdf: return "PDF"
        case .text: return "文本"
        case .file: return "文件"
        }
    }

    var symbol: String {
        switch self {
        case .image: return "photo"
        case .pdf: return "doc.richtext"
        case .text: return "doc.text"
        case .file: return "paperclip"
        }
    }

    /// 文件名缺失时的兜底叫法，界面上绝不出现空标题
    var defaultFileName: String {
        switch self {
        case .image: return "图片"
        case .pdf: return "PDF"
        case .text: return "文本"
        case .file: return "附件"
        }
    }

    /// 拼进模型上下文时的类型标签：`【图片：a.jpg】`
    var contextLabel: String {
        switch self {
        case .image: return "图片"
        case .pdf: return "PDF"
        case .text: return "文本"
        case .file: return "文件"
        }
    }
}

/// 一条附件的元数据。
///
/// **落盘只写元数据**：原件 / 缩略图在 `Application Support/chat_attachments/`，
/// 会话 JSON 里只有 id、类型、文件名、字节数、相对路径与提取结果摘要，
/// 绝不把 Base64 塞进对话 JSON。`relativePath` 是相对 `chat_attachments/` 的路径。
struct ChatAttachment: Identifiable, Codable, Hashable {
    var id: UUID
    var kind: ChatAttachmentKind
    var fileName: String
    var byteSize: Int
    var relativePath: String
    /// 本地提取出的正文字数（图片是 OCR 结果字数）
    var extractedCharCount: Int
    /// PDF 页数；其它类型为 nil
    var pageCount: Int?
    /// 是否走了 Vision OCR（纯文本模型看图的必经路径）
    var ocrUsed: Bool
    /// 气泡下方那一行克制小标记，如「已提取图中文字 · 328 字」
    var summaryLabel: String

    init(
        id: UUID = UUID(),
        kind: ChatAttachmentKind,
        fileName: String,
        byteSize: Int = 0,
        relativePath: String,
        extractedCharCount: Int = 0,
        pageCount: Int? = nil,
        ocrUsed: Bool = false,
        summaryLabel: String = ""
    ) {
        self.id = id
        self.kind = kind
        self.fileName = fileName
        self.byteSize = byteSize
        self.relativePath = relativePath
        self.extractedCharCount = extractedCharCount
        self.pageCount = pageCount
        self.ocrUsed = ocrUsed
        self.summaryLabel = summaryLabel
    }

    var isImage: Bool { kind == .image }

    /// 气泡 / 预览条上的文件名：空名回退成类型名
    var displayName: String {
        let trimmed = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? kind.defaultFileName : trimmed
    }

    /// 小标记：没有明确摘要时退回到类型名，界面上不留空行
    var summaryText: String {
        let trimmed = summaryLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? kind.title : trimmed
    }

    /// 大小展示：1.2 MB / 328 KB
    var byteSizeText: String {
        guard byteSize > 0 else { return "" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(byteSize))
    }

    // MARK: - 编码 / 解码

    private enum CodingKeys: String, CodingKey {
        case id, kind, fileName, byteSize, relativePath
        case extractedCharCount, pageCount, ocrUsed, summaryLabel
    }

    /// 任何一个字段缺失或坏掉都退到安全的默认值：
    /// 一条坏附件不该让整个会话读不出来。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decode(UUID.self, forKey: .id)) ?? UUID()
        kind = (try? container.decode(ChatAttachmentKind.self, forKey: .kind)) ?? .file
        fileName = (try? container.decode(String.self, forKey: .fileName)) ?? ""
        byteSize = (try? container.decode(Int.self, forKey: .byteSize)) ?? 0
        relativePath = (try? container.decode(String.self, forKey: .relativePath)) ?? ""
        extractedCharCount = (try? container.decode(Int.self, forKey: .extractedCharCount)) ?? 0
        pageCount = try? container.decode(Int.self, forKey: .pageCount)
        ocrUsed = (try? container.decode(Bool.self, forKey: .ocrUsed)) ?? false
        summaryLabel = (try? container.decode(String.self, forKey: .summaryLabel)) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encode(fileName, forKey: .fileName)
        try container.encode(byteSize, forKey: .byteSize)
        try container.encode(relativePath, forKey: .relativePath)
        try container.encode(extractedCharCount, forKey: .extractedCharCount)
        try container.encodeIfPresent(pageCount, forKey: .pageCount)
        try container.encode(ocrUsed, forKey: .ocrUsed)
        try container.encode(summaryLabel, forKey: .summaryLabel)
    }

    // MARK: - 摘要文案（纯函数，可单测）

    /// 气泡下方那一行小标记。全部是事实陈述，不夸装饰。
    static func makeSummaryLabel(
        kind: ChatAttachmentKind,
        extractedCharCount: Int,
        pageCount: Int? = nil,
        ocrUsed: Bool = false,
        visionSent: Bool = false
    ) -> String {
        switch kind {
        case .image:
            if ocrUsed {
                return "已提取图中文字 · \(max(0, extractedCharCount)) 字"
            }
            if visionSent {
                return "图片 · 已随消息发送"
            }
            return "图片里没识别到文字"
        case .pdf:
            let pages = max(0, pageCount ?? 0)
            if ocrUsed {
                return "已识别扫描件 · \(pages) 页"
            }
            return "已读取 PDF · \(pages) 页"
        case .text:
            return "已读取文本 · \(max(0, extractedCharCount)) 字"
        case .file:
            return "文件 · 已保存到本地"
        }
    }
}