import Foundation

/// 切片参数。目标长度落在 350–500 字之间，前后留约 60 字重叠上下文，
/// 这样跨片的一句「它的着色器用了……下一段接着说」不会在检索时被切断。
struct KnowledgeChunkingOptions: Equatable {
    /// 单个切片的目标字数（不含重叠部分）
    var targetLength: Int = 400
    /// 相邻切片的重叠字数
    var overlap: Int = 60
    /// 一个自然段超过它就必须按句子再拆，否则会把一大段塞成一个超大切片
    var maxParagraphLength: Int = 700

    static let standard = KnowledgeChunkingOptions()

    /// 安全归一：目标长度落在 200…800，重叠不超过目标长度的一半
    var normalized: KnowledgeChunkingOptions {
        let target = min(max(targetLength, 200), 800)
        let safeOverlap = min(max(overlap, 0), target / 2)
        return KnowledgeChunkingOptions(
            targetLength: target,
            overlap: safeOverlap,
            maxParagraphLength: min(max(maxParagraphLength, target), 4000)
        )
    }
}

/// 一个切片：正文原样保留，只额外记录页码与所在小节标题。
struct KnowledgeChunk: Equatable {
    let index: Int
    let content: String
    let pageNumber: Int?
    let sectionTitle: String?
}

/// 把任意文档切成可检索的片段。
///
/// 输入可以是：
/// - PDF 的逐页文本（`[(1, "…"), (2, "…")]`，页码直接来自 `PDFKit`）；
/// - `AttachmentProcessor.pdfTranscript` 拼出来的「【第 N 页】」长文本（自动还原页码）；
/// - 网页 / 长文 / 聊天长回答 / 笔记（单页，页码为 nil）。
///
/// 切分策略是「先按段落装箱，段落太长再按句子拆，最后给相邻切片补重叠」：
/// 原文一个字符都不会被丢掉（重叠只是重复，不是替换）。
enum KnowledgeChunker {
    /// 从 PDF 转录文本里还原页码：`【第 4 页】` → 4
    static let pageMarkerPrefix = "【第"
    static let pageMarkerSuffix = "页】"

    // MARK: - 对外

    /// 单页纯文本 → 切片
    static func chunk(
        _ text: String,
        sectionTitle: String? = nil,
        options: KnowledgeChunkingOptions = .standard
    ) -> [KnowledgeChunk] {
        chunk(pages: [(pageNumber: nil, text: text)], sectionTitle: sectionTitle, options: options)
    }

    /// 多页文本 → 切片；页码原样传下去，切片绝不跨页（跨页会把出处指错）
    static func chunk(
        pages: [(pageNumber: Int?, text: String)],
        sectionTitle: String? = nil,
        options: KnowledgeChunkingOptions = .standard
    ) -> [KnowledgeChunk] {
        let config = options.normalized
        var chunks: [KnowledgeChunk] = []

        for page in pages {
            let body = page.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { continue }
            let units = units(from: body, options: config, baseTitle: sectionTitle)
            let packed = pack(units, pageNumber: page.pageNumber, options: config, startIndex: chunks.count)
            chunks.append(contentsOf: packed)
        }
        return chunks
    }

    /// 从 `AttachmentProcessor.pdfTranscript` 的输出里拆回每一页。
    /// 没有页码标记时整段当作单页（页码 nil），绝不因为格式不熟而丢内容。
    static func pages(fromTranscript text: String) -> [(pageNumber: Int?, text: String)] {
        let lines = text.components(separatedBy: .newlines)
        var pages: [(pageNumber: Int?, text: String)] = []
        var currentPage: Int?
        var buffer: [String] = []
        var sawMarker = false

        func flush() {
            let joined = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty || currentPage != nil {
                pages.append((pageNumber: currentPage, text: joined))
            }
            buffer.removeAll(keepingCapacity: true)
        }

        for line in lines {
            if let page = pageNumber(fromMarker: line) {
                if sawMarker { flush() } else if !buffer.isEmpty { flush() }
                currentPage = page
                sawMarker = true
                continue
            }
            buffer.append(line)
        }
        flush()

        if sawMarker {
            return pages
        }
        let whole = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return whole.isEmpty ? [] : [(pageNumber: nil, text: whole)]
    }

    /// `【第 12 页】` → 12；不是页码行返回 nil
    static func pageNumber(fromMarker line: String) -> Int? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(pageMarkerPrefix), trimmed.hasSuffix(pageMarkerSuffix) else { return nil }
        let digits = trimmed
            .dropFirst(pageMarkerPrefix.count)
            .dropLast(pageMarkerSuffix.count)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Int(digits)
    }

    /// 一段文本按句读切开；只在超长段落里用，普通段落整段保留
    static func sentences(from paragraph: String) -> [String] {
        var result: [String] = []
        var buffer = ""
        for character in paragraph {
            buffer.append(character)
            if "。！？!?；;\n".contains(character) {
                let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { result.append(trimmed) }
                buffer.removeAll(keepingCapacity: true)
            }
        }
        let rest = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rest.isEmpty { result.append(rest) }
        return result
    }

    // MARK: - 内部

    /// 一个待装箱单元：正文 + 它所在的小节标题
    private struct Unit {
        let text: String
        let heading: String?
    }

    /// 段落 → 单元；超长段落按句子再拆，句子仍然超长就按字数硬拆（不丢字）
    private static func units(
        from text: String,
        options: KnowledgeChunkingOptions,
        baseTitle: String?
    ) -> [Unit] {
        let paragraphs = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n")

        var result: [Unit] = []
        var heading = baseTitle
        // 一个自然段最长只能占一个切片：再长就按句子拆，保证单片不超过目标长度
        let paragraphLimit = min(options.maxParagraphLength, options.targetLength)

        for raw in paragraphs {
            let paragraph = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !paragraph.isEmpty else { continue }

            if let title = markdownHeading(paragraph) {
                heading = title
            }

            if paragraph.count <= paragraphLimit {
                result.append(Unit(text: paragraph, heading: heading))
                continue
            }

            // 长段落：按句子打包成不超过目标长度的块
            var buffer = ""
            func flushBuffer() {
                let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    result.append(Unit(text: trimmed, heading: heading))
                }
                buffer.removeAll(keepingCapacity: true)
            }
            for sentence in sentences(from: paragraph) {
                if sentence.count > options.targetLength {
                    // 单句就超长（代码块 / 无标点长文）：按字数硬切，绝不截断内容
                    flushBuffer()
                    for piece in hardSplit(sentence, limit: options.targetLength) {
                        result.append(Unit(text: piece, heading: heading))
                    }
                    continue
                }
                if buffer.isEmpty {
                    buffer = sentence
                } else if buffer.count + 1 + sentence.count <= options.targetLength {
                    buffer += "\n" + sentence
                } else {
                    flushBuffer()
                    buffer = sentence
                }
            }
            flushBuffer()
        }
        return result
    }

    /// `# 标题` / `## 标题` → 标题文本；普通段落返回 nil
    private static func markdownHeading(_ paragraph: String) -> String? {
        let firstLine = paragraph
            .components(separatedBy: .newlines)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        let trimmed = firstLine.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("#") else { return nil }
        let title = trimmed
            .drop(while: { $0 == "#" })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : String(title)
    }

    /// 按固定长度硬拆：只在「一整句比一个切片还长」时兜底，保证零丢失
    private static func hardSplit(_ text: String, limit: Int) -> [String] {
        let safeLimit = max(1, limit)
        guard text.count > safeLimit else { return [text] }
        var result: [String] = []
        var index = text.startIndex
        while index < text.endIndex {
            let end = text.index(index, offsetBy: safeLimit, limitedBy: text.endIndex) ?? text.endIndex
            let piece = String(text[index..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty { result.append(piece) }
            index = end
        }
        return result
    }

    /// 段落装箱 + 相邻切片重叠
    private static func pack(
        _ units: [Unit],
        pageNumber: Int?,
        options: KnowledgeChunkingOptions,
        startIndex: Int
    ) -> [KnowledgeChunk] {
        guard !units.isEmpty else { return [] }

        var chunks: [KnowledgeChunk] = []
        var current = ""
        var currentHeading: String?
        var index = startIndex

        func emit() {
            let content = current.trimmingCharacters(in: .whitespacesAndNewlines)
            current.removeAll(keepingCapacity: true)
            guard !content.isEmpty else { return }
            chunks.append(KnowledgeChunk(
                index: index,
                content: content,
                pageNumber: pageNumber,
                sectionTitle: currentHeading
            ))
            index += 1
        }

        for unit in units {
            if current.isEmpty {
                current = unit.text
                currentHeading = unit.heading
                continue
            }
            if current.count + 1 + unit.text.count <= options.targetLength {
                current += "\n" + unit.text
                continue
            }

            let previous = current
            emit()
            // 重叠：把上一片尾巴接上来，跨片的句子在下一片里还是完整的
            let overlapBudget = max(0, options.targetLength + options.overlap - unit.text.count)
            let overlapText = suffix(previous, limit: min(options.overlap, overlapBudget))
            currentHeading = unit.heading
            current = overlapText.isEmpty ? unit.text : overlapText + "\n" + unit.text
        }
        emit()
        return chunks
    }

    /// 取尾部若干字符，并尽量从一个标点处开始，读起来不断句。
    /// 从头裁掉一部分只会让结果仍然是原文的后缀，所以「重叠 = 上一片的尾巴」这条性质始终成立；
    /// 同时保证至少留一半（下限 8 字），别把重叠削没了。
    private static func suffix(_ text: String, limit: Int) -> String {
        guard limit > 0 else { return "" }
        guard text.count > limit else { return text }
        let start = text.index(text.endIndex, offsetBy: -limit)
        let tail = String(text[start...])
        let minimum = max(8, limit / 2)
        if let boundary = tail.firstIndex(where: { "，。！？；、,.;!? ".contains($0) }) {
            let after = tail.index(after: boundary)
            if after < tail.endIndex {
                let trimmed = String(tail[after...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.count >= minimum { return trimmed }
            }
        }
        return tail.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}