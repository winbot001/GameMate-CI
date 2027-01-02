import Foundation

struct WorkIntent: Equatable {
    var task: String
    var due: Date?
    var journal: String
}

/// 只生成可供确认的草稿；口语不明确时交还对话路由。
enum WorkIntentParser {
    private static let courtesy = #"(?:请\s*)?(?:(?:帮我|给我|替我)\s*)?"#
    private static let connector = #"(?:并且|同时|顺便|然后|另外|并|再)"#
    private static let separator = #"(?:[，,；;。\n]\s*(?:"# + connector + ")?|" + connector + #")\s*"#
    private static let diaryVerb = courtesy + #"(?:写|记|记录|新增|添加)(?:一篇|一条|个|篇|条)?日记"#
    private static let diary = diaryVerb + #"\s*[：:]?\s*"#
    private static let add = #"(?:加入|添加到|放入|记入|列入|设为|转为)(?:我的)?(?:待办|任务)(?:清单|事项)?"#
    private static let create = #"(?:提醒我|(?:新增|新建|添加|创建|记)(?:一个|一条|个|条)?(?:待办|任务)(?:事项)?)\s*[：:]?\s*"#

    /// 单条命令要求显式动词。没有计划时间的待办保持未排期，日记内的日期只属于正文。
    static func command(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> WorkIntent? {
        var input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, input.count <= 4_000 else { return nil }
        if input.contains("日记") {
            if let both = parse(input, now: now, calendar: calendar) { return both }
            // 单篇日记要求标题和正文之间有停顿，避免把「写日记有什么好处」误当成正文。
            guard take("^" + diaryVerb + #"(?:\s*[：:，,]|\s+)"#, from: &input) != nil,
                  input.rangeOfCharacter(from: .letters.union(.decimalDigits)) != nil,
                  !matches(input, separator + "(?:" + diary + "|" + courtesy + create + "|" + courtesy + "(?:把|将).+" + add + ")")
            else { return nil }
            return WorkIntent(task: "", due: nil, journal: input)
        }
        guard input.count <= 200,
              !matches(input, #"^(?:请问|可以|能否|应该|建议)|[？?]|(?:吗|么|呢)[。！!]*$|为什么|有什么|是什么|会不会|要不要|能否|如果|假如"#)
        else { return nil }
        take(#"[。！!]+$"#, from: &input)
        return taskIntent(input, journal: "", now: now, calendar: calendar)
    }

    /// 仅接受整句命中的本地事项问法，不按「进度」「完成」等关键词截走知识问题。
    static func progressQuery(_ text: String) -> Bool {
        guard !text.isEmpty, text.count <= 64 else { return false }
        var query = text.filter { !$0.isWhitespace }
        take(#"[?？。！!]+$"#, from: &query)
        take(#"^(?:请问|请)?(?:帮我|给我)?(?:看看|查看|查一下|说说|总结一下)?"#, from: &query)
        let owner = #"(?:我(?:们)?的?)?"#
        let topic = #"(?:(?:这件事(?:情)?|(?:当前|目前|现在|这个|这项|本)?(?:事项|任务|项目|待办|工作))的?)?"#
        let status = #"(?:目前|现在|当前)?(?:(?:进度|进展)(?:如何|怎么样了?|怎样了?|是多少|呢)?|(?:做到|进行到|进展到|推进到|进度到)哪(?:里|儿|一步)?了|还剩(?:什么|哪些|多少)(?:任务|待办|事项)?)"#
        let next = #"(?:接下来|下一步)(?:呢|(?:我(?:们)?)?(?:应该|该|要|需要|可以)?先?(?:做什么|做啥|干什么|怎么做|怎么安排|怎么推进|是什么))?"#
        let completed = #"(?:最近|今天|这周|本周|刚刚)(?:我(?:们)?)?(?:都|已经)?(?:完成|做完)了?(?:什么|哪些|多少)(?:事|事情|事项|任务|待办)?"#
        return matches(query, "^" + owner + topic + "(?:" + status + "|" + next + "|" + completed + ")$")
    }

    /// 旧入口只解析同时包含待办和日记的输入。
    static func parse(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> WorkIntent? {
        var input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard input.count <= 4_000, !input.contains(where: { "？?".contains($0) }),
              !matches(input, #"^(?:能否|能不能|可以|请问|如何|怎么|如果|假如|不要|不用|别|取消|查看|查询)|(?:吗|么)[。！!]*$"#)
        else { return nil }

        var title: String
        let body: String
        if take("^" + diary, from: &input) != nil {
            // 日记在前时，只在后面确有任务命令或时间的位置断句，保留正文内的逗号。
            let next = courtesy + "(?:" + create + "|把|将|" + day + "|" + clock + ")"
            guard let split = input.range(of: separator + "(?=" + next + ")", options: .regularExpression)
            else { return nil }
            body = String(input[..<split.lowerBound])
            title = String(input[split.upperBound...])
        } else {
            guard let split = input.range(of: separator + diary, options: .regularExpression)
            else { return nil }
            title = String(input[..<split.lowerBound])
            body = String(input[split.upperBound...])
        }
        let journal = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard journal.rangeOfCharacter(from: .letters.union(.decimalDigits)) != nil,
              !matches(journal, separator + "(?:" + diary + "|" + courtesy + create + ")")
        else { return nil }
        return taskIntent(title, journal: journal, now: now, calendar: calendar)
    }

    private static func taskIntent(_ raw: String, journal: String, now: Date, calendar: Calendar) -> WorkIntent? {
        var title = raw
        guard !matches(title, #"不要|不用|不想|不必|不需要|不能|不把|取消|删除|别|查询|查看|是否|有没有|怎么|如何|[，,；;。\n]|或许|可能|有空|大概|改天"#)
        else { return nil }

        let request = take("^" + courtesy, from: &title) ?? ""
        let suffix = take(#"\s*"# + add + "$", from: &title) != nil
        if suffix {
            let imperative = take("^[把将]", from: &title) != nil
            // 「我已经把买纸加入待办」是陈述，不能再建一条。
            guard !journal.isEmpty || imperative || !request.isEmpty else { return nil }
        }
        let prefix = take("^" + create, from: &title) != nil
        let date = take("^" + day, from: &title)
        let time = take("^" + clock, from: &title)
        let reminder = take("^提醒我", from: &title) != nil
        // 避免把普通陈述当成任务。省略「待办」时需明确钟点和行动。
        guard suffix || prefix || reminder ||
                (!journal.isEmpty && time != nil && matches(title, #"^(?:整理|完成|准备|提交|修改|检查|复盘|开会|买|去|给|联系|发送|画|做|写|看|读|跑步|锻炼)"#)),
              (1...120).contains(title.count),
              title.rangeOfCharacter(from: .letters.union(.decimalDigits)) != nil,
              !matches(title, #"^(?:[：:，,。；;]|[0-9一二两三四五六七八九十]+[:：点分刻]|今天|明天|后天|早上|上午|中午|下午|晚上|待办|任务|这个|那个|它$)|日记|提醒我|加入待办"#)
        else { return nil }

        var due: Date?
        if date != nil || time != nil {
            guard let parsed = NaturalDate.parse((date ?? "") + (time ?? ""), now: now, calendar: calendar)
            else { return nil }
            due = parsed
        }
        return WorkIntent(task: title, due: due, journal: journal)
    }

    private static let day = #"(?:大后天|后天|明天|今天|明早|明晚|今早|今晚|下周[一二三四五六日天]|(?:周|星期|礼拜)[一二三四五六日天])"#
    // NaturalDate 会把越界时刻截为 23:59，在这里先要求合法输入。
    private static let clock = #"(?:早上|上午|下午|傍晚|晚上)?\s*(?:(?:[01]?\d|2[0-3])[:：][0-5]\d|(?:[01]?\d|2[0-3]|十一|十二|[一二两三四五六七八九十])点(?:半|[0-5]?\d分?)?)(?![\d分])"#

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    @discardableResult
    private static func take(_ pattern: String, from text: inout String) -> String? {
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
        let match = String(text[range])
        text.removeSubrange(range)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return match
    }
}
