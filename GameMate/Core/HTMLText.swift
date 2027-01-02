import Foundation

/// HTML → 可读文本的统一清洗。
///
/// 抓来的仓库描述、RSS 摘要、README 片段都可能是 HTML：直接塞进 Markdown 正文或 `Text` 里，
/// 会把 `<p>`、`<picture>`、`<source srcset=...>`、`<img>` 这些标签原样显示成一堆乱码。
/// 这里用一个小型扫描器（不依赖第三方库）剥掉标签、整块丢掉脚本/样式/图片、解码 HTML 实体，
/// 同时保留链接的可读文字；Markdown 场景下把 `<a href>` 转成可点击的 `[文字](链接)`。
enum HTMLText {
    private enum LinkStyle {
        case text
        case markdown
    }

    private struct ParsedTag {
        let name: String
        let isClosing: Bool
        /// 标签名之后、`>` 之前的部分（属性区）
        let attributes: String
        /// `>` 之后的下标
        let end: Int
    }

    /// 这些标签包住的是纯噪音：脚本、样式、图片块、内嵌媒体等，整块丢掉。
    private static let droppedBlocks: Set<String> = [
        "script", "style", "noscript", "template", "svg", "head", "picture",
        "video", "audio", "iframe", "object", "canvas"
    ]

    /// 没有闭合标签的空元素：图片 / source / meta 等，直接丢掉，不留 srcset 噪音。
    private static let droppedVoidTags: Set<String> = [
        "img", "source", "track", "meta", "link", "input", "embed", "area",
        "base", "col", "param", "wbr", "basefont", "frame", "keygen"
    ]

    /// 块级标签：开闭时留一个分隔，避免两段文字粘在一起。
    private static let blockTags: Set<String> = [
        "p", "div", "section", "article", "header", "footer", "main", "aside",
        "blockquote", "pre", "ul", "ol", "li", "dl", "dt", "dd",
        "h1", "h2", "h3", "h4", "h5", "h6", "table", "thead", "tbody", "tfoot",
        "tr", "td", "th", "figure", "figcaption"
    ]

    private static let namedEntities: [String: String] = [
        "nbsp": " ", "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
        "hellip": "…", "mdash": "—", "ndash": "–", "rsquo": "’", "lsquo": "‘",
        "ldquo": "“", "rdquo": "”", "middot": "·", "bull": "•", "copy": "©",
        "reg": "®", "trade": "™", "times": "×", "divide": "÷", "laquo": "«",
        "raquo": "»", "deg": "°", "plusmn": "±", "euro": "€", "pound": "£",
        "yen": "¥", "cent": "¢", "sect": "§", "para": "¶", "ensp": " ",
        "emsp": " ", "thinsp": " ", "zwnj": "", "zwj": "", "lsaquo": "‹",
        "rsaquo": "›", "sbquo": "‚", "bdquo": "„", "tilde": "˜", "circ": "ˆ",
        "dagger": "†", "Dagger": "‡", "permil": "‰", "prime": "′", "Prime": "″",
        "larr": "←", "rarr": "→", "uarr": "↑", "darr": "↓", "harr": "↔"
    ]

    /// 单行纯文本：去掉标签与实体、丢掉图片/脚本噪音，保留链接文字。
    static func plain(_ html: String) -> String {
        convert(html, linkStyle: .text, preserveLayout: false)
    }

    /// 多行 Markdown 正文清洗：适用于仓库描述、README 片段与历史简报正文。
    ///
    /// - 保留换行与段落，不把 Markdown 正文压成一行；
    /// - ```` ``` ```` 围栏代码块原样保留，不误伤代码里的 `<div>`；
    /// - `<a href="...">文字</a>` 转成 `[文字](链接)`，链接文字等于链接本身时不重复输出。
    static func sanitizedMarkdown(_ text: String) -> String {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        // 没有 HTML 迹象时不去动 Markdown：避免误改纯文本里的缩进与符号
        guard looksLikeHTML(normalized) else {
            return normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var output: [String] = []
        var prose: [String] = []
        var inFence = false

        func flushProse() {
            guard !prose.isEmpty else { return }
            let raw = prose.joined(separator: "\n")
            prose.removeAll()
            let cleaned = convert(raw, linkStyle: .markdown, preserveLayout: true)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                output.append(contentsOf: cleaned.components(separatedBy: "\n"))
            }
        }

        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                flushProse()
                inFence.toggle()
                output.append(line)
            } else if inFence {
                output.append(line)
            } else {
                prose.append(line)
            }
        }
        flushProse()

        // 清理围栏外可能出现的连续空行
        var result: [String] = []
        var lastBlank = false
        for line in output {
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)
            if trimmedLine.isEmpty {
                if lastBlank { continue }
                result.append("")
                lastBlank = true
            } else {
                result.append(line.trimmingCharacters(in: .whitespaces))
                lastBlank = false
            }
        }
        while result.first?.isEmpty == true { result.removeFirst() }
        while result.last?.isEmpty == true { result.removeLast() }
        return result.joined(separator: "\n")
    }

    /// 是否包含真正的 HTML 标签 / 注释 / 实体（`1 < 2`、`<https://...>` 不算）。
    static func looksLikeHTML(_ text: String) -> Bool {
        guard text.contains("<") || text.contains("&") else { return false }
        if text.contains("<!--") { return true }
        if text.range(of: "&(#[0-9]+|#x[0-9A-Fa-f]+|[A-Za-z][A-Za-z0-9]+);", options: .regularExpression) != nil {
            return true
        }
        let chars = Array(text)
        var index = 0
        while index < chars.count {
            if chars[index] == "<", parseTag(chars, at: index) != nil {
                return true
            }
            index += 1
        }
        return false
    }

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let pattern = "&(#x[0-9A-Fa-f]+|#[0-9]+|[A-Za-z][A-Za-z0-9]+);"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }

        var result = ""
        var cursor = 0
        for match in matches {
            let range = match.range
            if range.location > cursor {
                result += ns.substring(with: NSRange(location: cursor, length: range.location - cursor))
            }
            let token = ns.substring(with: match.range(at: 1))
            if let replacement = entityValue(token) {
                result += replacement
            } else {
                result += ns.substring(with: range)
            }
            cursor = range.location + range.length
        }
        if cursor < ns.length {
            result += ns.substring(with: NSRange(location: cursor, length: ns.length - cursor))
        }
        return result
    }

    /// RSS 正文的首张可用图。懒加载的原图优先，某张图无效时继续找同一篇中的下一张。
    static func firstImageURL(in html: String, resolve: (String) -> URL? = { URL(string: $0) }) -> URL? {
        guard html.range(of: "<img", options: .caseInsensitive) != nil else { return nil }
        let chars = Array(html)
        var index = 0
        while index < chars.count {
            guard chars[index] == "<" else { index += 1; continue }
            if starts(chars, at: index, with: "<!--") {
                index = find(chars, "-->", from: index + 4) ?? chars.count
                continue
            }
            guard let tag = parseTag(chars, at: index) else { index += 1; continue }
            index = tag.end
            guard !tag.isClosing else { continue }
            let name = tag.name.lowercased()
            if droppedBlocks.contains(name), name != "picture" {
                index = skipBlock(chars, from: index, tag: name) ?? index
                continue
            }
            guard name == "img" else { continue }
            let tiny = ["width", "height"].contains { key in
                guard let size = attribute(key, in: tag.attributes) else { return false }
                return Int(size.lowercased().replacingOccurrences(of: "px", with: "")).map { $0 <= 2 } ?? false
            }
            guard !tiny else { continue }
            for key in ["data-original", "data-src", "data-lazy-src", "src"] {
                if let raw = attribute(key, in: tag.attributes), !raw.isEmpty,
                   let url = resolve(decodeEntities(raw)) { return url }
            }
        }
        return nil
    }

    // MARK: - 扫描器

    /// 两遍扫描：第一遍剥真实标签并解码实体；若解码后又露出了标签
    /// （GitHub Trending 页面会把仓库描述里的 HTML 转义成 `&lt;p&gt;`），
    /// 第二遍只剥标签、不再解码实体，避免 `&amp;lt;` 被二次解码。
    private static func convert(_ html: String, linkStyle: LinkStyle, preserveLayout: Bool) -> String {
        let first = scan(html, linkStyle: linkStyle, preserveLayout: preserveLayout, decode: true)
        guard first.contains("<") else { return first }
        return scan(first, linkStyle: linkStyle, preserveLayout: preserveLayout, decode: false)
    }

    private static func scan(
        _ html: String,
        linkStyle: LinkStyle,
        preserveLayout: Bool,
        decode: Bool
    ) -> String {
        let chars = Array(html)
        var output: [Character] = []
        var anchors: [(start: Int, href: String)] = []
        var index = 0

        while index < chars.count {
            let char = chars[index]
            if char != "<" {
                output.append(char)
                index += 1
                continue
            }

            // 注释
            if starts(chars, at: index, with: "<!--") {
                if let end = find(chars, "-->", from: index + 4) {
                    index = end
                } else {
                    index = chars.count
                }
                continue
            }

            // <!DOCTYPE ...> / <?xml ...?> 等声明
            if index + 1 < chars.count, chars[index + 1] == "!" || chars[index + 1] == "?" {
                if let end = find(chars, ">", from: index + 2) {
                    index = end
                } else {
                    index = chars.count
                }
                continue
            }

            guard let tag = parseTag(chars, at: index) else {
                output.append(char)
                index += 1
                continue
            }
            index = tag.end
            let name = tag.name.lowercased()

            if tag.isClosing {
                if name == "a" {
                    closeAnchor(output: &output, anchors: &anchors, style: linkStyle, decode: decode)
                } else if blockTags.contains(name) {
                    appendSeparator(to: &output, preserveLayout: preserveLayout)
                }
                continue
            }

            if droppedBlocks.contains(name) {
                // 找到对应的闭合标签整块丢掉；找不到就只丢开标签，继续处理后面的正文
                if let after = skipBlock(chars, from: index, tag: name) {
                    index = after
                }
                continue
            }
            if droppedVoidTags.contains(name) {
                continue
            }
            if name == "br" {
                appendSeparator(to: &output, preserveLayout: preserveLayout)
                continue
            }
            if name == "hr" {
                appendSeparator(to: &output, preserveLayout: preserveLayout)
                continue
            }
            if name == "a" {
                if let href = attribute("href", in: tag.attributes),
                   !href.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   !isDangerousLink(href) {
                    anchors.append((output.count, href))
                }
                continue
            }
            if blockTags.contains(name) {
                appendSeparator(to: &output, preserveLayout: preserveLayout)
                continue
            }
            // 其余行内标签（span / strong / code / font ...）直接忽略，只留里面的文字
        }

        var text = String(output)
        if decode {
            text = decodeEntities(text)
        }
        if preserveLayout {
            return normalizeLayout(text)
        }
        return normalizeSingleLine(text)
    }

    private static func closeAnchor(
        output: inout [Character],
        anchors: inout [(start: Int, href: String)],
        style: LinkStyle,
        decode: Bool
    ) {
        guard let anchor = anchors.popLast() else { return }
        let start = min(anchor.start, output.count)
        let rawInner = String(output[start..<output.count])
        let inner = rawInner.trimmingCharacters(in: .whitespacesAndNewlines)
        output.removeSubrange(start..<output.count)

        // 只包了图片 / 空文字的链接（徽章、图标）整段丢掉，避免只剩一个噪音链接
        guard !inner.isEmpty else { return }

        let rawHref = decode ? decodeEntities(anchor.href) : anchor.href
        let href = rawHref.trimmingCharacters(in: .whitespacesAndNewlines)
        let decodedInner = decode ? decodeEntities(inner) : inner
        switch style {
        case .text:
            output.append(contentsOf: inner)
        case .markdown:
            if href.isEmpty || decodedInner == href || href.hasPrefix("mailto:") && decodedInner == String(href.dropFirst(7)) {
                output.append(contentsOf: inner)
            } else {
                let label = inner
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespaces)
                output.append(contentsOf: "[\(label)](\(href))")
            }
        }
    }

    private static func appendSeparator(to output: inout [Character], preserveLayout: Bool) {
        if preserveLayout {
            if let last = output.last, last == "\n" { return }
            if output.isEmpty { return }
            output.append("\n")
        } else {
            guard let last = output.last else { return }
            if last.isWhitespace { return }
            output.append(" ")
        }
    }

    private static func parseTag(_ chars: [Character], at start: Int) -> ParsedTag? {
        var i = start + 1
        guard i < chars.count else { return nil }

        var isClosing = false
        if chars[i] == "/" {
            isClosing = true
            i += 1
        }
        // 标签名必须以 ASCII 字母开头：`<https://...>`、`<user@example.com>`、`1 < 2` 都不是标签
        guard i < chars.count, isASCIILetter(chars[i]) else { return nil }
        let nameStart = i
        while i < chars.count, isTagNameChar(chars[i]) { i += 1 }
        let name = String(chars[nameStart..<i])
        guard i < chars.count else { return nil }

        let afterName = chars[i]
        guard afterName == ">" || afterName == "/" || afterName.isWhitespace else { return nil }

        let attrStart = i
        var quote: Character?
        var j = i
        while j < chars.count {
            let c = chars[j]
            if let q = quote {
                if c == q { quote = nil }
            } else if c == "\"" || c == "'" {
                quote = c
            } else if c == ">" {
                var attrs = String(chars[attrStart..<j])
                if attrs.hasSuffix("/") { attrs.removeLast() }
                return ParsedTag(name: name, isClosing: isClosing, attributes: attrs, end: j + 1)
            }
            j += 1
        }
        return nil
    }

    private static func skipBlock(_ chars: [Character], from start: Int, tag: String) -> Int? {
        let tagChars = Array(tag)
        var i = start
        while i + 2 + tagChars.count <= chars.count {
            if chars[i] == "<", chars[i + 1] == "/", matches(chars, at: i + 2, tagChars) {
                let afterName = i + 2 + tagChars.count
                if afterName < chars.count, chars[afterName] == ">" || chars[afterName].isWhitespace {
                    if let end = find(chars, ">", from: afterName) {
                        return end
                    }
                }
            }
            i += 1
        }
        return nil
    }

    private static func attribute(_ name: String, in source: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: name)
        let pattern = "(?i)(?:^|[\\s/])" + escaped + "\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'=<>`]+))"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = source as NSString
        guard let match = regex.firstMatch(in: source, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        for group in 1...3 {
            let range = match.range(at: group)
            if range.location != NSNotFound {
                return ns.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }

    private static func isDangerousLink(_ href: String) -> Bool {
        let lower = href.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("javascript:") || lower.hasPrefix("data:") || lower.hasPrefix("vbscript:")
    }

    private static func entityValue(_ token: String) -> String? {
        if token.hasPrefix("#x") || token.hasPrefix("#X") {
            let hex = String(token.dropFirst(2))
            guard let value = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(value) else { return nil }
            return String(Character(scalar))
        }
        if token.hasPrefix("#") {
            guard let value = UInt32(token.dropFirst()), let scalar = Unicode.Scalar(value) else { return nil }
            return String(Character(scalar))
        }
        if let exact = namedEntities[token] { return exact }
        if let lower = namedEntities[token.lowercased()] { return lower }
        return nil
    }

    // MARK: - 文本规整

    private static func normalizeSingleLine(_ text: String) -> String {
        text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizeLayout(_ text: String) -> String {
        let unified = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = unified.components(separatedBy: "\n").map { line -> String in
            var collapsed = ""
            for c in line {
                if c == " " || c == "\t" || c == "\u{00A0}" {
                    if collapsed.last != " " { collapsed.append(" ") }
                } else {
                    collapsed.append(c)
                }
            }
            return collapsed.trimmingCharacters(in: .whitespaces)
        }
        var result: [String] = []
        var lastBlank = true
        for line in lines {
            if line.isEmpty {
                if lastBlank { continue }
                result.append("")
                lastBlank = true
            } else {
                result.append(line)
                lastBlank = false
            }
        }
        while result.last?.isEmpty == true { result.removeLast() }
        return result.joined(separator: "\n")
    }

    // MARK: - 字符工具

    private static func isASCIILetter(_ c: Character) -> Bool {
        guard c.isASCII else { return false }
        return (c >= "a" && c <= "z") || (c >= "A" && c <= "Z")
    }

    private static func isTagNameChar(_ c: Character) -> Bool {
        if isASCIILetter(c) { return true }
        if c.isASCII, c >= "0", c <= "9" { return true }
        return c == "-"
    }

    private static func starts(_ chars: [Character], at index: Int, with literal: String) -> Bool {
        let target = Array(literal)
        guard index + target.count <= chars.count else { return false }
        for offset in 0..<target.count where chars[index + offset] != target[offset] {
            return false
        }
        return true
    }

    private static func matches(_ chars: [Character], at index: Int, _ lowerTag: [Character]) -> Bool {
        guard index + lowerTag.count <= chars.count else { return false }
        for offset in 0..<lowerTag.count {
            let c = chars[index + offset]
            let lowered = Character(String(c).lowercased())
            if lowered != lowerTag[offset] { return false }
        }
        return true
    }

    /// 从 `from` 开始找 `needle`，返回 `needle` 之后的下标
    private static func find(_ chars: [Character], _ needle: String, from: Int) -> Int? {
        let target = Array(needle)
        guard !target.isEmpty, from <= chars.count - target.count else { return nil }
        var i = max(0, from)
        while i <= chars.count - target.count {
            if starts(chars, at: i, with: needle) {
                return i + target.count
            }
            i += 1
        }
        return nil
    }
}
