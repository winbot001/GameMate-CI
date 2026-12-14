import Foundation

/// 本地资料库的中英文分词器。
///
/// iOS 自带 SQLite 的 FTS5 只带 `unicode61` 分词器：它把一整串连续汉字当成**一个**词元，
/// 于是「着色器」这种三字词只有整串命中才搜得到，「着色」永远搜不出来；英文里
/// `awesome-gamedev` 又会被拆成两段，用户搜完整仓库名反而漏。
///
/// 这里自己补一套**入库端与查询端共用**的分词规则：
/// - 英文与数字：小写完整词元；带 `-_.+#/` 连接的复合词额外补一个「连写词元」；
/// - 连续汉字：逐字 + 相邻双字 bigram 与隔一字双字（`着色器` → `着 色 器 着色 色器 着器`）；
/// - 其它字符只当分隔符，不产生词元。
///
/// 全函数纯计算、零状态、零网络，直接单测。展示用的原文一直留在 `chunks.content` 里，
/// 分词结果只进 FTS 索引，绝不拿来当摘要给用户看。
enum KnowledgeTokenizer {
    /// 允许出现在索引里的连接符：出现在两段字母数字之间时视为「同一个复合词」
    static let joiners: Set<Character> = ["-", "_", ".", "+", "#", "/", ":"]

    /// 复合词最多拼几段，防止一行 URL 拼出一个超长词元
    static let maxCompoundParts = 4

    // MARK: - 对外

    /// 一段文本 → 去重后的词元序列（保持首次出现顺序，保证同一份文本永远得到同一串词元）
    static func tokens(from text: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for token in rawTokens(from: text) where !token.isEmpty {
            guard seen.insert(token).inserted else { continue }
            result.append(token)
        }
        return result
    }

    /// 入库用的词元串：空格分隔，直接写进 `chunks.tokens` 与 `chunks_fts`
    static func tokenString(from text: String) -> String {
        tokens(from: text).joined(separator: " ")
    }

    /// 查询端：与入库端**完全同一套规则**，所以「着色器」「早睡」「史低」「awesome-gamedev」都能命中
    static func queryTokens(_ query: String) -> [String] {
        tokens(from: query)
    }

    /// FTS5 的 MATCH 表达式：每个词元加双引号再用 OR 连接，任一命中即召回。
    /// 一个有效词元都没有时返回 nil，调用方据此直接给空结果，不把空串塞进 MATCH。
    static func ftsQuery(from query: String) -> String? {
        let list = queryTokens(query).prefix(64)
        guard !list.isEmpty else { return nil }
        return list.map { "\"" + $0 + "\"" }.joined(separator: " OR ")
    }

    /// LIKE 降级检索用的关键词（原文切口，不转义），按长度从长到短排，先匹配更有意义的词
    static func likeKeywords(from query: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted {
            result.append(trimmed)
        }
        for token in queryTokens(query) where token.count >= 2 {
            guard seen.insert(token).inserted else { continue }
            result.append(token)
        }
        if result.isEmpty, !trimmed.isEmpty {
            result.append(trimmed)
        }
        return result.sorted { lhs, rhs in
            lhs.count == rhs.count ? lhs < rhs : lhs.count > rhs.count
        }
    }

    /// 命中摘要：以第一个命中的关键词为中心取一段窗口，前后补「…」。
    /// 只用于展示，正文原样留在库里，不做任何删除。
    static func snippet(from content: String, query: String, limit: Int = 120) -> String {
        let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        let safeLimit = max(24, limit)
        guard text.count > safeLimit else { return text }

        let keywords = likeKeywords(from: query).filter { !$0.isEmpty }
        var matchIndex: String.Index?
        for keyword in keywords {
            if let range = text.range(of: keyword, options: [.caseInsensitive]) {
                if let current = matchIndex {
                    if range.lowerBound < current { matchIndex = range.lowerBound }
                } else {
                    matchIndex = range.lowerBound
                }
            }
        }

        guard let hit = matchIndex else {
            return String(text.prefix(safeLimit)) + "…"
        }

        let hitOffset = text.distance(from: text.startIndex, to: hit)
        // 命中点前面留三分之一窗口，读起来能看到上下文
        let start = max(0, hitOffset - safeLimit / 3)
        let startIndex = text.index(text.startIndex, offsetBy: start)
        let endIndex = text.index(
            startIndex,
            offsetBy: min(safeLimit, text.count - start),
            limitedBy: text.endIndex
        ) ?? text.endIndex

        var snippet = String(text[startIndex..<endIndex])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if start > 0 { snippet = "…" + snippet }
        if endIndex < text.endIndex { snippet += "…" }
        return snippet
    }

    /// 文档摘要：压平换行后取开头一段，只做展示。
    static func summary(from text: String, limit: Int = 120) -> String {
        let flattened = text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let safeLimit = max(16, limit)
        guard flattened.count > safeLimit else { return flattened }
        return String(flattened.prefix(safeLimit)) + "…"
    }

    /// 内容指纹：FNV-1a 64 位十六进制。用来做「同一份内容重复入库」的去重键，
    /// 不引入任何第三方哈希库，也不落 CryptoKit 依赖。
    static func fingerprint(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        let prime: UInt64 = 0x0000_0100_0000_01b3
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* prime
        }
        return String(hash, radix: 16)
    }

    // MARK: - 内部

    /// 未去重的原始词元序列（保持文本顺序）
    static func rawTokens(from text: String) -> [String] {
        guard !text.isEmpty else { return [] }

        var result: [String] = []
        var parts: [String] = []
        var pendingSeparator = false
        /// 上一个汉字：只在「紧邻上一个字符也是汉字」时才有值，用来生成双字 bigram
        var lastHan: Character?
        /// 上上个汉字：用来生成隔一字双字，保证「早睡」这类短词在「早点睡」里也能索引
        var secondLastHan: Character?

        func flushParts() {
            guard !parts.isEmpty else { return }
            if parts.count == 1 {
                result.append(parts[0])
            } else {
                // 复合词：先给每段，再给一个连写词元，搜完整仓库名与搜其中一段都能命中
                result.append(contentsOf: parts)
                let compound = parts.joined()
                if compound.count > 1, compound.count <= 64 {
                    result.append(compound)
                }
            }
            parts.removeAll(keepingCapacity: true)
        }

        for scalar in text.unicodeScalars {
            if isCJK(scalar) {
                flushParts()
                pendingSeparator = false
                let character = Character(scalar)
                let single = String(character)
                // 先单字，再双字 bigram：`着色器` → 着 着色 色 色器 器
                result.append(single)
                if let previous = lastHan {
                    result.append(String(previous) + single)
                }
                if let skip = secondLastHan {
                    result.append(String(skip) + single)
                }
                secondLastHan = lastHan
                lastHan = character
                continue
            }

            lastHan = nil
            secondLastHan = nil

            if isASCIIAlnum(scalar) {
                if pendingSeparator, parts.count >= maxCompoundParts { flushParts() }
                let lowered = String(Character(scalar)).lowercased()
                if parts.isEmpty || pendingSeparator {
                    parts.append(lowered)
                } else {
                    parts[parts.count - 1] += lowered
                }
                pendingSeparator = false
                continue
            }

            // 其它字符：只当分隔符；是连接符就允许下一段并进同一个复合词
            if !parts.isEmpty {
                pendingSeparator = joiners.contains(Character(scalar))
                if !pendingSeparator { flushParts() }
            } else {
                pendingSeparator = false
            }
        }
        flushParts()
        return result
    }

    static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3400...0x4DBF,     // CJK 扩展 A
             0x4E00...0x9FFF,     // CJK 基本区
             0xF900...0xFAFF,     // CJK 兼容表意
             0x20000...0x2FA1F:   // CJK 扩展 B 及以上
            return true
        default:
            return false
        }
    }

    static func isASCIIAlnum(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A:
            return true
        default:
            return false
        }
    }
}