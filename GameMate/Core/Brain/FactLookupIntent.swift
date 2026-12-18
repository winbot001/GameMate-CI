import Foundation

/// 「这个问题得先查实据再回答」的本地判定，外加第一轮的检索计划。
///
/// 真机截图暴露的问题：用户问「awesome-gamedev-agent-skills 这是什么，怎么用」，
/// 模型第一轮没查，先回了「我没核实过，要不我搜一下？」，用户非得再补一句「搜索一下」
/// 才拿到 5 个来源。根因是**本地没有任何触发逻辑**，全靠模型自己想到去搜。
///
/// 这里把「具体项目名 / 仓库名 / 新工具 + 这是什么、怎么用」在本地判出来，
/// 在**发起模型请求之前**就把实据抓回来喂给大模型，让它一次答完——
/// 客户端只负责把资料递过去，不规定它怎么写。
enum FactLookupIntent {
    struct Plan: Equatable {
        /// 交给 web_search 的查询词
        let query: String
        /// 需要顺带查 GitHub 的仓库关键字（`owner/repo` 或 kebab-case 项目名）
        let repo: String?
        /// 注入系统提示的强制指令
        let directive: String
    }

    /// 只说明「实据已经在下面」，不规定章节、不规定句式。
    static let directive = """
    【本轮已替你查过】下面是从 GitHub 与联网搜索拿到的实据，直接据此回答。
    没查到的部分说明是哪一部分没查到，不要再回「我没核实过」「要不要我搜一下」。
    """

    static func plan(for question: String) -> Plan? {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, !isSmallTalk(trimmed) else { return nil }

        let lowered = trimmed.lowercased()
        let repo = repositoryToken(in: trimmed)
        let product = productToken(in: trimmed)
        let hasIntent = intentMarkers.contains { lowered.contains($0) }
        let hasFreshness = freshnessMarkers.contains { lowered.contains($0) }
        let hasTechCue = techMarkers.contains { lowered.contains($0) }

        let needsLookup = repo != nil
            || lowered.contains("github")
            || (hasTechCue && (hasIntent || hasFreshness))
            || (product != nil && (hasIntent || hasFreshness))
        guard needsLookup else { return nil }

        // 有明确项目名就按「项目名 + github」搜，命中率最高；
        // 否则退回原问题（截短，去掉换行），别自己瞎编关键词。
        let subject = repo ?? product
        let query: String
        if let subject, repo != nil {
            query = "\(subject) github 项目"
        } else if let subject {
            query = hasIntent ? "\(subject) 是什么 怎么用" : "\(subject) 最新 现状"
        } else {
            let collapsed = trimmed.replacingOccurrences(of: "\n", with: " ")
            query = collapsed.count > 60 ? String(collapsed.prefix(60)) + " github" : collapsed + " github"
        }

        return Plan(query: query, repo: repo, directive: directive)
    }

    /// 只判「要不要先查」，不给计划时用它（例如埋点或测试）
    static func needsEvidence(_ question: String) -> Bool {
        plan(for: question) != nil
    }

    // MARK: - 词表

    /// 回答里迟早要展开「是什么 / 怎么用」的问法
    static let intentMarkers = [
        "这是什么", "是什么", "干什么", "干嘛的", "怎么用", "怎么安装", "怎么装",
        "如何使用", "怎么使用", "介绍一下", "介绍下", "有什么用", "有哪些", "什么功能",
        "特点", "值得", "怎么玩", "怎么配置", "怎么部署", "教程", "文档", "对比",
        "区别", "原理", "怎么实现", "怎么接入"
    ]

    /// 会变的事实：必须查完再答
    static let freshnessMarkers = [
        "最新", "最近", "现在", "目前", "今年", "今天", "前几天", "版本", "发布",
        "更新", "价格", "免费", "新闻", "榜单", "排名", "热度", "star", "星标",
        "多少", "什么时候", "实况"
    ]

    /// 技术对象的通用线索
    static let techMarkers = [
        "github", "开源", "仓库", "框架", "插件", "工具", "模型", "sdk", "api",
        "cli", "agent", "skill", "skills", "npm", "pip", "cargo", "docker", "安装"
    ]

    /// 完全不用查的招呼语：别一开口就联网
    static let smallTalk: Set<String> = [
        "在吗", "在么", "晚安", "早安", "早上好", "晚上好", "你好", "嗨", "hi", "hello",
        "谢谢", "谢了", "哈哈", "好的", "收到", "嗯", "哦", "好", "没事", "睡了吗", "忙吗"
    ]

    /// 常见英文虚词，不算「项目名」
    static let stopWords: Set<String> = [
        "the", "and", "for", "you", "with", "this", "that", "app", "apps", "ok",
        "please", "how", "what", "why", "is", "are", "to", "of", "in", "on", "it",
        "my", "me", "can", "new", "use", "using", "docs"
    ]

    // MARK: - 词法

    private static func isSmallTalk(_ text: String) -> Bool {
        let stripped = text.trimmingCharacters(in: CharacterSet(charactersIn: " 。，！？!?、…~～"))
        if smallTalk.contains(stripped.lowercased()) { return true }
        return stripped.count <= 2
    }

    /// 按非「词内字符」切词；中文整体成一个 token，不影响大小写判断
    static func tokens(in text: String) -> [String] {
        var result: [String] = []
        var current = ""
        for character in text {
            let keep = character.isLetter || character.isNumber
                || character == "-" || character == "/" || character == "_" || character == "."
            if keep {
                current.append(character)
            } else if !current.isEmpty {
                result.append(current)
                current = ""
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private static func isAlphaNumeric(_ scalar: Unicode.Scalar) -> Bool {
        CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" || scalar == "."
    }

    /// `owner/repo` 或 kebab-case 项目名（`awesome-gamedev-agent-skills`）
    static func repositoryToken(in text: String) -> String? {
        for token in tokens(in: text) {
            let value = token.trimmingCharacters(in: CharacterSet(charactersIn: ".-_/"))
            guard value.count >= 4 else { continue }
            guard value.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) }) else { continue }
            // 整体只允许词内字符（斜杠是 `owner/repo` 的分隔符）
            guard value.unicodeScalars.allSatisfy({ isAlphaNumeric($0) || $0 == "/" }) else { continue }

            let pieces = value.split(separator: "/")
            if pieces.count == 2,
               pieces[0].count >= 2,
               pieces.allSatisfy({ !$0.isEmpty }),
               pieces.allSatisfy({ piece in piece.unicodeScalars.allSatisfy(isAlphaNumeric) }) {
                return value
            }

            if value.contains("-") {
                let parts = value.split(separator: "-")
                if parts.count >= 2,
                   parts.allSatisfy({ $0.count >= 2 }),
                   parts.allSatisfy({ piece in piece.unicodeScalars.allSatisfy(isAlphaNumeric) }) {
                    return value
                }
            }
        }
        return nil
    }

    /// 英文产品 / 工具名（`DeepSeek`、`Claude`、`Vite`）
    static func productToken(in text: String) -> String? {
        for token in tokens(in: text) {
            guard token.count >= 3, token.count <= 60 else { continue }
            guard let first = token.unicodeScalars.first,
                  CharacterSet.letters.contains(first),
                  first.isASCII else { continue }
            guard token.unicodeScalars.allSatisfy({ $0.isASCII }) else { continue }
            guard !stopWords.contains(token.lowercased()) else { continue }
            return token
        }
        return nil
    }
}