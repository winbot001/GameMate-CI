import Foundation

/// 未闭环话题：用户说过的承诺、疑问、没做完的事。
struct OpenLoop: Codable, Identifiable, Hashable {
    enum Source: String, Codable, CaseIterable {
        case conversation
        case diary

        var title: String {
            switch self {
            case .conversation: return "对话"
            case .diary: return "日记"
            }
        }
    }

    enum Status: String, Codable, CaseIterable {
        case open
        case done
        case dismissed
    }

    var id: UUID
    var content: String
    /// 证据原话，回访时不能只问候，要能对得上
    var evidence: String
    var createdAt: Date
    var source: Source
    var status: Status
    var revisitCount: Int
    var ignoredCount: Int
    var lastOfferedAt: Date?
    var dueAt: Date?
    var topicKey: String
    var updatedAt: Date?

    init(
        id: UUID = UUID(),
        content: String,
        evidence: String,
        createdAt: Date = Date(),
        source: Source,
        status: Status = .open,
        revisitCount: Int = 0,
        ignoredCount: Int = 0,
        lastOfferedAt: Date? = nil,
        dueAt: Date? = nil,
        topicKey: String = "",
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.content = content
        self.evidence = evidence
        self.createdAt = createdAt
        self.source = source
        self.status = status
        self.revisitCount = revisitCount
        self.ignoredCount = ignoredCount
        self.lastOfferedAt = lastOfferedAt
        self.dueAt = dueAt
        self.topicKey = topicKey
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, content, evidence, createdAt, source, status
        case revisitCount, ignoredCount, lastOfferedAt, dueAt, topicKey, updatedAt
    }

    /// 旧版本或未来新增字段都逐项兜底，不因缺字段整条丢。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        content = try container.decodeIfPresent(String.self, forKey: .content) ?? ""
        evidence = try container.decodeIfPresent(String.self, forKey: .evidence) ?? ""
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        source = try container.decodeIfPresent(Source.self, forKey: .source) ?? .conversation
        status = try container.decodeIfPresent(Status.self, forKey: .status) ?? .open
        revisitCount = try container.decodeIfPresent(Int.self, forKey: .revisitCount) ?? 0
        ignoredCount = try container.decodeIfPresent(Int.self, forKey: .ignoredCount) ?? 0
        lastOfferedAt = try container.decodeIfPresent(Date.self, forKey: .lastOfferedAt)
        dueAt = try container.decodeIfPresent(Date.self, forKey: .dueAt)
        topicKey = try container.decodeIfPresent(String.self, forKey: .topicKey) ?? ""
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
    }

    var isOpen: Bool { status == .open }
}

/// 规则抽取出的候选，`strength` 决定是否还要模型确认。
struct OpenLoopCandidate: Hashable {
    enum Strength: String, Hashable {
        case strong
        case weak
    }

    var content: String
    var evidence: String
    var strength: Strength
    var dueAt: Date?
    var topicKey: String
}

/// 回访时能用的本地证据：步数、放下手机时长、当前日期。
struct LoopEvidence: Equatable {
    var steps: Int
    var awayMinutes: Int
    var now: Date

    init(steps: Int = 0, awayMinutes: Int = 0, now: Date = Date()) {
        self.steps = steps
        self.awayMinutes = awayMinutes
        self.now = now
    }

    @MainActor
    static func current(now: Date = Date()) -> LoopEvidence {
        let monitor = ActivityMonitorService.shared
        return LoopEvidence(
            steps: monitor.snapshot.steps,
            awayMinutes: monitor.minutes(monitor.awayFromPhoneSeconds),
            now: now
        )
    }
}

/// 规则优先的 open loop 抽取：强信号直接建条，弱信号（「想 / 希望」）交给轻量模型确认。
enum OpenLoopExtractor {
    static let strongMarkers = [
        "明天", "后天", "下次", "以后", "改天", "回头", "周末", "下周", "下个月", "明年",
        "要不要", "打算", "准备", "计划", "记得", "还没", "没做完", "没弄完",
        "等我", "等到", "接下来"
    ]
    static let weakMarkers = ["想", "希望", "应该", "考虑", "琢磨", "可能"]
    static let choiceMarkers = ["要不要", "是不是", "该不该", "能不能", "什么时候", "哪天", "怎么弄"]

    static func candidates(
        from text: String,
        source: OpenLoop.Source,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [OpenLoopCandidate] {
        _ = source
        var result: [OpenLoopCandidate] = []
        var seenKeys: Set<String> = []

        for sentence in MessageSplitter.sentences(text) {
            let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 5, trimmed.count <= 120 else { continue }

            let hasStrong = strongMarkers.contains { trimmed.contains($0) }
            let hasWeak = weakMarkers.contains { trimmed.contains($0) }
            let asksChoice = choiceMarkers.contains { trimmed.contains($0) }
            let firstPerson = trimmed.contains("我")
            // 只说「你明天能帮我查…」是在对鲸下指令，不是用户自己的未闭环
            guard firstPerson else { continue }

            let strength: OpenLoopCandidate.Strength?
            if hasStrong {
                strength = .strong
            } else if hasWeak && firstPerson {
                strength = .weak
            } else if asksChoice && firstPerson {
                strength = .strong
            } else {
                strength = nil
            }
            guard let strength else { continue }

            let key = topicKey(for: trimmed)
            guard !key.isEmpty, seenKeys.insert(key).inserted else { continue }

            result.append(OpenLoopCandidate(
                content: trimmed,
                evidence: trimmed,
                strength: strength,
                dueAt: dueDate(for: trimmed, createdAt: now, calendar: calendar),
                topicKey: key
            ))
        }
        return result
    }

    /// 轻量模型确认弱候选。请求失败返回 nil；成功但没有一条值得留时返回空数组。
    /// 失败时不缓存「被否」，下次还能重试；规则强信号不受影响。
    static func confirm(
        _ candidates: [OpenLoopCandidate],
        config: AIChatConfig,
        apiKey: String,
        timeout: TimeInterval = 12
    ) async -> [OpenLoopCandidate]? {
        guard !candidates.isEmpty, !apiKey.isEmpty else { return [] }

        let lines = candidates.enumerated()
            .map { "\($0.offset). \($0.element.evidence)" }
            .joined(separator: "\n")
        let system = """
        你是「鲸」的未闭环话题筛选器。判断下面哪些句子是用户真的打算做、约好了、或没做完的事。
        寒暄、已经完成的、纯知识提问都不要留。只输出 JSON：{"keep":[0,2]}，不要解释。
        """
        let user = "候选：\n" + lines

        guard let reply = try? await DeepSeekService.complete(
            apiKey: apiKey,
            messages: [
                ["role": "system", "content": system],
                ["role": "user", "content": user]
            ],
            tools: [],
            config: config,
            temperature: 0.1,
            timeout: timeout
        ), let text = reply.text else {
            return nil
        }

        let json = jsonSlice(from: text)
        guard let data = json.data(using: .utf8),
              let draft = try? JSONDecoder().decode(KeepDraft.self, from: data) else {
            return nil
        }
        return draft.keep.compactMap { index in
            candidates.indices.contains(index) ? candidates[index] : nil
        }
    }

    static func isEligible(
        _ loop: OpenLoop,
        at date: Date,
        evidence: LoopEvidence,
        calendar: Calendar = .current
    ) -> Bool {
        guard loop.isOpen, loop.ignoredCount < 2 else { return false }

        if let dueAt = loop.dueAt, dueAt <= date {
            return true
        }
        if OpenLoopCopy.isMovement(loop.content), evidence.steps >= 1000 {
            return true
        }
        if OpenLoopCopy.isFocus(loop.content), evidence.awayMinutes >= 20 {
            return true
        }
        return false
    }

    static func isDuplicate(
        _ candidate: OpenLoopCandidate,
        existing: [OpenLoop],
        now: Date = Date()
    ) -> Bool {
        for loop in existing {
            if loop.isOpen && !candidate.topicKey.isEmpty && loop.topicKey == candidate.topicKey {
                return true
            }
            let recent = now.timeIntervalSince(loop.createdAt) <= 14 * 24 * 3600
            if recent || loop.isOpen {
                if similarity(candidate.content, loop.content) >= 0.6 {
                    return true
                }
            }
        }
        return false
    }

    static func topicKey(for text: String) -> String {
        var result = ""
        for scalar in text.lowercased().unicodeScalars
        where CharacterSet.alphanumerics.contains(scalar) {
            result += String(scalar)
        }
        return result
    }

    /// 中英文都够用的 2-gram Jaccard；完全包含时给高分。
    static func similarity(_ lhs: String, _ rhs: String) -> Double {
        let left = topicKey(for: lhs)
        let right = topicKey(for: rhs)
        guard !left.isEmpty, !right.isEmpty else { return 0 }
        if left == right { return 1 }
        if left.contains(right) || right.contains(left) { return 0.9 }

        let leftGrams = bigrams(left)
        let rightGrams = bigrams(right)
        guard !leftGrams.isEmpty, !rightGrams.isEmpty else { return 0 }
        let intersection = leftGrams.intersection(rightGrams).count
        let union = leftGrams.union(rightGrams).count
        return union == 0 ? 0 : Double(intersection) / Double(union)
    }

    static func dueDate(for text: String, createdAt: Date, calendar: Calendar = .current) -> Date {
        let dayStart = calendar.startOfDay(for: createdAt)

        func at(hour: Int, addingDays days: Int) -> Date {
            let shifted = calendar.date(byAdding: .day, value: days, to: dayStart) ?? dayStart
            return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: shifted) ?? shifted
        }

        var due: Date?
        if text.contains("明天") {
            due = at(hour: 9, addingDays: 1)
        } else if text.contains("后天") {
            due = at(hour: 9, addingDays: 2)
        } else if text.contains("下周") {
            due = at(hour: 9, addingDays: 7)
        } else if text.contains("下个月") {
            due = at(hour: 9, addingDays: 30)
        } else if text.contains("明年") {
            due = at(hour: 9, addingDays: 365)
        } else if text.contains("周末") {
            due = nextWeekend(from: createdAt, calendar: calendar)
        } else if text.contains("今晚") {
            due = at(hour: 21, addingDays: 0)
        } else if text.contains("下次") || text.contains("以后") || text.contains("改天")
            || text.contains("回头") || text.contains("之后") {
            due = at(hour: 9, addingDays: 3)
        } else if text.contains("要不要") || text.contains("考虑") {
            due = at(hour: 20, addingDays: 1)
        } else {
            due = at(hour: 9, addingDays: 1)
        }

        guard let due else { return createdAt.addingTimeInterval(24 * 3600) }
        // 「今晚」如果已经过点，顺延到明晚
        if due <= createdAt {
            return calendar.date(byAdding: .day, value: 1, to: due) ?? due
        }
        return due
    }

    private static func nextWeekend(from date: Date, calendar: Calendar) -> Date {
        let weekday = calendar.component(.weekday, from: date) // 周日 = 1，周六 = 7
        let daysUntilSaturday = (7 - weekday + 7) % 7
        let offset = daysUntilSaturday == 0 ? 7 : daysUntilSaturday
        let target = calendar.date(byAdding: .day, value: offset, to: date) ?? date
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: target) ?? target
    }

    private static func bigrams(_ text: String) -> Set<String> {
        let characters = Array(text)
        guard characters.count >= 2 else { return Set([text]) }
        var result: Set<String> = []
        for index in 0..<(characters.count - 1) {
            result.insert(String(characters[index...index + 1]))
        }
        return result
    }

    private struct KeepDraft: Decodable {
        let keep: [Int]
    }

    private static func jsonSlice(from text: String) -> String {
        guard let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}"),
              start < end else { return text }
        return String(text[start...end])
    }
}

/// 回访文案：必须具体到「哪件事」，有本地数据就用数据。
enum OpenLoopCopy {
    static let movementWords = ["跑", "走", "步", "运动", "健身", "骑车", "游泳", "锻炼", "公里", "散步"]
    static let focusWords = ["专注", "放下手机", "手机", "看书", "学习", "刷题", "工作"]

    static func isMovement(_ text: String) -> Bool {
        movementWords.contains { text.contains($0) }
    }

    static func isFocus(_ text: String) -> Bool {
        focusWords.contains { text.contains($0) }
    }

    static func opener(for loop: OpenLoop, evidence: LoopEvidence, now: Date = Date()) -> String {
        let converted = secondPerson(loop.content)
            .trimmingCharacters(in: CharacterSet(charactersIn: "。！？!?；;，, "))
        let thing = converted.hasPrefix("你") ? String(converted.dropFirst()) : converted
        guard !thing.isEmpty else { return "" }

        if isMovement(thing), evidence.steps > 0 {
            return "你之前说\(thing)，今天已经走了 \(grouped(evidence.steps)) 步，动了吗？"
        }
        if isFocus(thing), evidence.awayMinutes > 0 {
            return "你之前说\(thing)，今天已经放下手机 \(evidence.awayMinutes) 分钟了。"
        }
        if let dueAt = loop.dueAt, dueAt <= now {
            return "你之前说\(thing)，今天到期了，弄好了吗？"
        }
        return "你之前说\(thing)，后来怎么样了？"
    }

    /// 把用户的第一人称转成对用户说话的「你」。
    /// 注意：一对一对话里「我们」是「你和我」，不能改成「你们」——
    /// 「我们周末去爬山」二创出来必须是「你之前说我们周末去爬山」。
    static func secondPerson(_ text: String) -> String {
        var result = ""
        var index = text.startIndex
        while index < text.endIndex {
            if text[index...].hasPrefix("我们") {
                result += "我们"
                index = text.index(index, offsetBy: 2)
                continue
            }
            if text[index] == "我" {
                result += "你"
            } else {
                result.append(text[index])
            }
            index = text.index(after: index)
        }
        return result
    }

    static func grouped(_ value: Int) -> String {
        // 手写分组：不走 NumberFormatter，避免免费机 / 冷启动时 ICU 慢查询与地区差异
        let negative = value < 0
        var digits = String(abs(value))
        var result = ""
        while digits.count > 3 {
            let index = digits.index(digits.endIndex, offsetBy: -3)
            result = "," + String(digits[index...]) + result
            digits = String(digits[..<index])
        }
        result = digits + result
        return negative ? "-" + result : result
    }
}
