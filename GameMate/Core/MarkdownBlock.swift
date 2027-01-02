import Foundation

/// Markdown 表格：表头 + 行 + 对齐方式。纯数据结构，渲染与复制都读它。
struct MarkdownTable: Equatable {
    enum Alignment: Equatable {
        case leading
        case center
        case trailing
    }

    let header: [String]
    let rows: [[String]]
    let alignments: [Alignment]

    var columnCount: Int { header.count }

    var isEmpty: Bool { header.isEmpty }

    var rowCount: Int { rows.count }

    init(header: [String], rows: [[String]], alignments: [Alignment] = []) {
        self.header = header
        self.rows = rows
        self.alignments = (0..<header.count).map { index in
            index < alignments.count ? alignments[index] : .leading
        }
    }

    /// 某一列的对齐（越界一律左对齐）
    func alignment(at column: Int) -> Alignment {
        guard column >= 0, column < alignments.count else { return .leading }
        return alignments[column]
    }

    /// 复制成 Markdown 表格
    func markdown() -> String {
        guard !header.isEmpty else { return "" }
        var lines: [String] = []
        lines.append("| " + header.joined(separator: " | ") + " |")
        lines.append("| " + (0..<header.count).map { column in
            switch alignment(at: column) {
            case .leading: return "---"
            case .center: return ":---:"
            case .trailing: return "---:"
            }
        }.joined(separator: " | ") + " |")
        for row in rows {
            lines.append("| " + row.joined(separator: " | ") + " |")
        }
        return lines.joined(separator: "\n")
    }
}

/// 一个渲染块。气泡不再把整段文字当一坨：代码块和表格要横向顺滑滑动 + 一键复制，
/// 纯文字段落继续交给 `SelectableMessageText`（长按能像系统文本一样拖选）。
enum MarkdownBlock: Equatable {
    /// 普通文字段落（可能含列表、引用、标题、行内代码）
    case paragraph(String)
    /// 代码块：语言角标 + 44pt 复制按钮 + 横向 ScrollView
    case code(language: String?, code: String)
    /// 表格：表头苔原绿底色 + 斑马纹 + 横向 ScrollView + 一键复制
    case table(MarkdownTable)
}

/// Markdown 分块解析。纯函数 + 有界缓存，界面和单测读同一份结果。
///
/// 原则和 `ChatMarkdown` 一致：**不认识的语法原样保留，绝不吞字**。
/// 解析不出块就整段当一个 paragraph，一个字都不会少。
enum MarkdownBlockParser {
    private static let cacheLimit = 64
    private static let cacheLock = NSLock()
    private static var cache: [String: [MarkdownBlock]] = [:]

    static func parse(_ text: String) -> [MarkdownBlock] {
        cacheLock.lock()
        let cached = cache[text]
        cacheLock.unlock()
        if let cached { return cached }

        let result = parseUncached(text)

        cacheLock.lock()
        if cache.count >= cacheLimit {
            // 满仓淘汰一半（字典无序，无需 LRU），保证缓存上限有界
            for key in Array(cache.keys.prefix(cacheLimit / 2)) {
                cache.removeValue(forKey: key)
            }
        }
        cache[text] = result
        cacheLock.unlock()
        return result
    }

    /// 真正的解析主体：纯函数，无锁、无共享状态，便于独立测试
    static func parseUncached(_ text: String) -> [MarkdownBlock] {
        let trimmedAll = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAll.isEmpty else { return [] }

        let lines = text.components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var index = 0

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            var kept = paragraph
            while let first = kept.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
                kept.removeFirst()
            }
            while let last = kept.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
                kept.removeLast()
            }
            if !kept.isEmpty {
                blocks.append(.paragraph(kept.joined(separator: "\n")))
            }
            paragraph.removeAll()
        }

        while index < lines.count {
            let line = lines[index]
            let stripped = line.trimmingCharacters(in: .whitespaces)

            // ``` 围栏代码块
            if stripped.hasPrefix("```") {
                let fenceInfo = String(stripped.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                index += 1
                var code: [String] = []
                while index < lines.count,
                      !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[index])
                    index += 1
                }
                if index < lines.count { index += 1 }
                flushParagraph()
                blocks.append(.code(
                    language: fenceInfo.isEmpty ? nil : fenceInfo,
                    code: code.joined(separator: "\n")
                ))
                continue
            }

            // 表格：当前行有 |，且下一行是分隔行
            if isTableStart(lines, at: index) {
                let header = cells(of: line)
                let alignments = alignmentRow(cells(of: lines[index + 1]))
                index += 2

                var rows: [[String]] = []
                while index < lines.count {
                    let rowLine = lines[index]
                    let rowStripped = rowLine.trimmingCharacters(in: .whitespaces)
                    guard !rowStripped.isEmpty, rowStripped.contains("|") else { break }
                    let row = cells(of: rowLine)
                    guard !row.isEmpty else { break }
                    rows.append(normalized(row, to: header.count))
                    index += 1
                }

                flushParagraph()
                blocks.append(.table(MarkdownTable(header: header, rows: rows, alignments: alignments)))
                continue
            }

            paragraph.append(line)
            index += 1
        }

        flushParagraph()
        return blocks
    }

    // MARK: - 行级判定

    /// 表格起始：上一行是表头、下一行是 `|---|:--:|` 形式的分隔行
    static func isTableStart(_ lines: [String], at index: Int) -> Bool {
        guard index >= 0, index + 1 < lines.count else { return false }
        let header = lines[index].trimmingCharacters(in: .whitespaces)
        let delimiter = lines[index + 1].trimmingCharacters(in: .whitespaces)
        guard header.contains("|"), delimiter.contains("|") else { return false }

        let headerCells = cells(of: header)
        let delimiterCells = cells(of: delimiter)
        guard headerCells.count >= 2, headerCells.count == delimiterCells.count else { return false }

        return delimiterCells.allSatisfy(isDelimiterCell)
    }

    /// `---` / `:---` / `---:` / `:---:`
    static func isDelimiterCell(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        var body = trimmed
        if body.hasPrefix(":") { body.removeFirst() }
        if body.hasSuffix(":") { body.removeLast() }
        guard !body.isEmpty else { return false }
        return body.allSatisfy { $0 == "-" }
    }

    /// 拆一行表格：去掉首尾竖线，按 | 切格并去空白
    static func cells(of line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") else { return [] }
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed
            .split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// 对齐行 → 每一列的对齐方式
    static func alignmentRow(_ cells: [String]) -> [MarkdownTable.Alignment] {
        cells.map { cell in
            let trimmed = cell.trimmingCharacters(in: .whitespaces)
            let left = trimmed.hasPrefix(":")
            let right = trimmed.hasSuffix(":")
            if left && right { return .center }
            if right { return .trailing }
            return .leading
        }
    }

    /// 行长度和表头不一致时补齐 / 截断到表头宽度，渲染不会错列
    static func normalized(_ row: [String], to count: Int) -> [String] {
        guard count > 0 else { return [] }
        if row.count == count { return row }
        if row.count > count { return Array(row.prefix(count)) }
        return row + Array(repeating: "", count: count - row.count)
    }
}