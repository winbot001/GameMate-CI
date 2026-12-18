import Foundation
import UIKit

/// 气泡里的 Markdown 轻量渲染。
///
/// 目标是「读完能看懂完整内容」，不是规范级 Markdown：
/// 支持标题、分段、无序 / 有序列表、代码块、引用、加粗、斜体、行内代码与链接。
/// 不认识的语法**原样保留**，绝不吞字——信息完整优先于好看。
enum ChatMarkdown {
    struct Style {
        var font: UIFont
        var textColor: UIColor
        var secondaryTextColor: UIColor
        var linkColor: UIColor
        var codeFont: UIFont
        var codeTextColor: UIColor
        var codeBackgroundColor: UIColor?
        /// 正文行距；微信式气泡用 6pt（15.5pt × 1.6 行高），旧页面默认 2pt 不变
        var lineSpacing: CGFloat

        init(
            font: UIFont,
            textColor: UIColor,
            secondaryTextColor: UIColor,
            linkColor: UIColor,
            codeFont: UIFont? = nil,
            codeTextColor: UIColor? = nil,
            codeBackgroundColor: UIColor? = nil,
            lineSpacing: CGFloat = 2
        ) {
            self.font = font
            self.textColor = textColor
            self.secondaryTextColor = secondaryTextColor
            self.linkColor = linkColor
            self.codeFont = codeFont ?? UIFont.monospacedSystemFont(
                ofSize: max(font.pointSize - 1, 11),
                weight: .regular
            )
            self.codeTextColor = codeTextColor ?? textColor
            self.codeBackgroundColor = codeBackgroundColor ?? UIColor.secondaryLabel.withAlphaComponent(0.08)
            self.lineSpacing = lineSpacing
        }
    }

    /// 把一段 Markdown 转成气泡要画的东西
    static func attributed(_ text: String, style: Style) -> NSAttributedString {
        let output = NSMutableAttributedString()
        let lines = text.components(separatedBy: "\n")
        var index = 0

        while index < lines.count {
            let raw = lines[index]
            let line = raw.trimmingCharacters(in: .whitespaces)

            // ``` 代码块：原样保留缩进与换行
            if line.hasPrefix("```") {
                index += 1
                var code: [String] = []
                while index < lines.count,
                      !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[index])
                    index += 1
                }
                if index < lines.count { index += 1 }
                appendCodeBlock(to: output, code: code.joined(separator: "\n"), style: style)
                continue
            }

            if line.isEmpty {
                appendBlankLine(to: output, style: style)
                index += 1
                continue
            }

            if let heading = headingContent(line) {
                let font = headingFont(level: heading.level, base: style.font)
                appendBlock(
                    to: output,
                    prefix: nil,
                    text: heading.text,
                    font: font,
                    color: style.textColor,
                    indent: 0,
                    style: style
                )
                index += 1
                continue
            }

            if line.hasPrefix(">") {
                let content = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                appendBlock(
                    to: output,
                    prefix: "│ ",
                    text: content,
                    font: style.font,
                    color: style.secondaryTextColor,
                    indent: 12,
                    style: style
                )
                index += 1
                continue
            }

            if isHorizontalRule(line) {
                index += 1
                continue
            }

            if let item = listItem(line) {
                appendBlock(
                    to: output,
                    prefix: item.marker,
                    text: item.text,
                    font: style.font,
                    color: style.textColor,
                    indent: item.indent,
                    style: style
                )
                index += 1
                continue
            }

            appendBlock(
                to: output,
                prefix: nil,
                text: line,
                font: style.font,
                color: style.textColor,
                indent: 0,
                style: style
            )
            index += 1
        }

        return output
    }

    // MARK: - 行级语法

    struct Heading {
        let level: Int
        let text: String
    }

    static func headingContent(_ line: String) -> Heading? {
        var level = 0
        for character in line {
            if character == "#" { level += 1 } else { break }
        }
        guard (1...4).contains(level) else { return nil }
        let content = String(line.dropFirst(level)).trimmingCharacters(in: .whitespaces)
        guard !content.isEmpty else { return nil }
        return Heading(level: level, text: content)
    }

    struct ListItem {
        let marker: String
        let text: String
        let indent: CGFloat
    }

    static func listItem(_ line: String) -> ListItem? {
        for marker in ["- ", "* ", "+ ", "• ", "· "] where line.hasPrefix(marker) {
            let text = String(line.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
            if !text.isEmpty { return ListItem(marker: "• ", text: text, indent: 14) }
        }

        // 有序列表：1. / 1、 / 1)
        let characters = Array(line)
        var digitEnd = 0
        while digitEnd < characters.count, digitEnd < 3, characters[digitEnd].isNumber {
            digitEnd += 1
        }
        guard digitEnd > 0, digitEnd < characters.count else { return nil }
        let separator = characters[digitEnd]
        guard separator == "." || separator == "、" || separator == ")" else { return nil }
        let after = digitEnd + 1
        guard after < characters.count else { return nil }
        // 1.5 公里这种小数不是列表
        if separator == ".", characters[after].isNumber { return nil }
        let text = String(characters[after...]).trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return ListItem(marker: "\(String(characters[0..<digitEnd]))\(separator) ", text: text, indent: 18)
    }

    private static func isHorizontalRule(_ line: String) -> Bool {
        let stripped = line.filter { !$0.isWhitespace }
        guard stripped.count >= 3 else { return false }
        return stripped.allSatisfy { $0 == "-" || $0 == "*" || $0 == "_" || $0 == "─" }
    }

    private static func headingFont(level: Int, base: UIFont) -> UIFont {
        let extra: CGFloat
        switch level {
        case 1: extra = 5
        case 2: extra = 3
        case 3: extra = 1
        default: extra = 0
        }
        return UIFont.systemFont(ofSize: base.pointSize + extra, weight: .semibold)
    }

    // MARK: - 块级拼装

    private static func appendBlock(
        to output: NSMutableAttributedString,
        prefix: String?,
        text: String,
        font: UIFont,
        color: UIColor,
        indent: CGFloat,
        style: Style
    ) {
        let content = NSMutableAttributedString()
        if let prefix {
            content.append(NSAttributedString(string: prefix, attributes: [
                .font: font,
                .foregroundColor: color
            ]))
        }
        content.append(inline(text, style: style, baseFont: font, color: color, depth: 0))

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = style.lineSpacing
        paragraph.paragraphSpacing = 6
        paragraph.headIndent = indent
        paragraph.firstLineHeadIndent = 0
        content.addAttribute(
            .paragraphStyle,
            value: paragraph,
            range: NSRange(location: 0, length: content.length)
        )

        output.append(content)
        output.append(NSAttributedString(string: "\n", attributes: [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ]))
    }

    private static func appendCodeBlock(to output: NSMutableAttributedString, code: String, style: Style) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 1
        paragraph.paragraphSpacing = 8
        paragraph.headIndent = 10
        paragraph.firstLineHeadIndent = 10

        var attributes: [NSAttributedString.Key: Any] = [
            .font: style.codeFont,
            .foregroundColor: style.codeTextColor,
            .paragraphStyle: paragraph
        ]
        if let background = style.codeBackgroundColor {
            attributes[.backgroundColor] = background
        }
        output.append(NSAttributedString(string: code + "\n", attributes: attributes))
    }

    private static func appendBlankLine(to output: NSMutableAttributedString, style: Style) {
        output.append(NSAttributedString(string: "\n", attributes: [
            .font: UIFont.systemFont(ofSize: max(style.font.pointSize * 0.45, 6)),
            .foregroundColor: style.textColor
        ]))
    }

    // MARK: - 行内语法

    private static func inline(
        _ text: String,
        style: Style,
        baseFont: UIFont,
        color: UIColor,
        depth: Int
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        guard depth < 4 else {
            return NSAttributedString(string: text, attributes: [
                .font: baseFont,
                .foregroundColor: color
            ])
        }

        let characters = Array(text)
        var buffer = ""

        func flush() {
            guard !buffer.isEmpty else { return }
            result.append(NSAttributedString(string: buffer, attributes: [
                .font: baseFont,
                .foregroundColor: color
            ]))
            buffer.removeAll()
        }

        var index = 0
        while index < characters.count {
            let character = characters[index]

            // **加粗** 与 *斜体*
            if character == "*" || character == "_" {
                let doubled = [character, character]
                if let close = closingIndex(characters, from: index + 2, marker: doubled) {
                    flush()
                    let inner = String(characters[(index + 2)..<close])
                    result.append(inline(
                        inner,
                        style: style,
                        baseFont: bold(baseFont),
                        color: color,
                        depth: depth + 1
                    ))
                    index = close + 2
                    continue
                }
                if let close = closingIndex(characters, from: index + 1, marker: [character]) {
                    flush()
                    let inner = String(characters[(index + 1)..<close])
                    result.append(inline(
                        inner,
                        style: style,
                        baseFont: italic(baseFont),
                        color: color,
                        depth: depth + 1
                    ))
                    index = close + 1
                    continue
                }
            }

            // `行内代码`
            if character == "`" {
                if let close = characters[(index + 1)...].firstIndex(of: "`"), close > index + 1 {
                    flush()
                    let inner = String(characters[(index + 1)..<close])
                    var attributes: [NSAttributedString.Key: Any] = [
                        .font: style.codeFont,
                        .foregroundColor: style.codeTextColor
                    ]
                    if let background = style.codeBackgroundColor {
                        attributes[.backgroundColor] = background
                    }
                    result.append(NSAttributedString(string: inner, attributes: attributes))
                    index = close + 1
                    continue
                }
            }

            // [标题](链接)
            if character == "[" || (character == "!" && index + 1 < characters.count && characters[index + 1] == "[") {
                let start = character == "!" ? index + 1 : index
                if let link = linkRanges(in: characters, from: start) {
                    flush()
                    let title = String(characters[link.titleRange])
                    var attributes: [NSAttributedString.Key: Any] = [
                        .font: baseFont,
                        .foregroundColor: color
                    ]
                    let urlText = String(characters[link.urlRange])
                    if let url = URL(string: urlText) {
                        attributes[.link] = url
                        attributes[.foregroundColor] = style.linkColor
                    } else {
                        buffer += "[" + title + "](" + urlText + ")"; index = link.end; continue
                    }
                    result.append(NSAttributedString(string: title, attributes: attributes))
                    index = link.end
                    continue
                }
            }

            buffer.append(character)
            index += 1
        }

        flush()
        return result
    }

    private struct LinkRanges {
        let titleRange: Range<Int>
        let urlRange: Range<Int>
        let end: Int
    }

    private static func linkRanges(in characters: [Character], from index: Int) -> LinkRanges? {
        guard index < characters.count, characters[index] == "[" else { return nil }
        guard let closeBracket = characters[index...].firstIndex(of: "]") else { return nil }
        let after = closeBracket + 1
        guard after < characters.count, characters[after] == "(" else { return nil }
        guard let closeParen = characters[(after + 1)...].firstIndex(of: ")") else { return nil }
        guard closeParen > after + 1, closeBracket > index + 1 else { return nil }
        return LinkRanges(
            titleRange: (index + 1)..<closeBracket,
            urlRange: (after + 1)..<closeParen,
            end: closeParen + 1
        )
    }

    private static func closingIndex(
        _ characters: [Character],
        from start: Int,
        marker: [Character]
    ) -> Int? {
        guard !marker.isEmpty, start < characters.count else { return nil }
        var index = start
        while index + marker.count <= characters.count {
            if Array(characters[index..<(index + marker.count)]) == marker {
                return index
            }
            index += 1
        }
        return nil
    }

    private static func bold(_ font: UIFont) -> UIFont {
        UIFont.systemFont(ofSize: font.pointSize, weight: .semibold)
    }

    private static func italic(_ font: UIFont) -> UIFont {
        guard let descriptor = font.fontDescriptor.withSymbolicTraits(.traitItalic) else { return font }
        return UIFont(descriptor: descriptor, size: font.pointSize)
    }
}