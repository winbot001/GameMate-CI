import Foundation
import Observation

enum ReplacementDecision: Equatable {
    case allowed
    case refused
}

/// 活人感 3.0 的本地状态中心。
/// 只读写 `Application Support/alive_experience.json`，不碰网络与系统权限。
@MainActor
@Observable
final class ExperienceStore {
    static let shared = ExperienceStore()

    /// 超过这段离开时长才触发一次「回来感知」
    static let welcomeBackThreshold: TimeInterval = 90 * 60
    /// 「回来感知」最多留这么久；过了就清掉，不拿旧数字糊人
    static let welcomeBackMaxAge: TimeInterval = 6 * 3600

    private(set) var data: ExperienceData
    @ObservationIgnored private let fileURL: URL

    init(fileURL: URL? = nil) {
        let url: URL
        if let fileURL {
            url = fileURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            url = base.appendingPathComponent("alive_experience.json")
        }
        self.fileURL = url

        if let loaded = Self.load(from: url) {
            data = loaded
        } else {
            data = ExperienceData()
            data.firstLaunchAt = Date()
            Self.preserveCorruptFileIfNeeded(at: url)
        }
    }

    // MARK: - 采集

    func capture(_ snapshot: LifeSnapshot, now: Date = Date()) {
        ensureStatusSeed(now)
        let key = ExperienceCalendar.dayKey(now)
        var day = data.days[key] ?? LifeDay(dayKey: key)

        // 跨天保护：零点点开时，AppUsageTracker 的「今天」可能还留着昨天的交互。
        // 不按 dayKey 过滤会把昨天的「最早起 / 最晚睡 / 打开次数」写进今天。
        let todaysInteractions = snapshot.interactions.filter {
            ExperienceCalendar.dayKey($0) == key
        }

        day.steps = max(day.steps, snapshot.steps)
        day.focusSeconds = max(day.focusSeconds, snapshot.focusSeconds)
        day.workoutSeconds = max(day.workoutSeconds, snapshot.workoutSeconds)
        // 打开次数只认今天：有交互时按过滤后的会话数算，避免把昨天的次数带进来。
        let opens = snapshot.interactions.isEmpty
            ? max(0, snapshot.opens)
            : FootprintStoryEngine.sessionCount(todaysInteractions)
        day.opens = max(day.opens, opens)
        day.completedTodos = max(day.completedTodos, snapshot.completedTodos)
        day.diaryWritten = day.diaryWritten || snapshot.diaryTodayCount > 0

        if let firstOpen = snapshot.firstOpenAt,
           ExperienceCalendar.dayKey(firstOpen) == key {
            let minute = ExperienceCalendar.minutesOfDay(firstOpen)
            day.firstOpenMinutes = min(day.firstOpenMinutes ?? minute, minute)
        } else {
            let minute = ExperienceCalendar.minutesOfDay(now)
            day.firstOpenMinutes = min(day.firstOpenMinutes ?? minute, minute)
        }

        if let last = todaysInteractions.last {
            if let existing = day.lastInteractionAt {
                day.lastInteractionAt = max(existing, last)
            } else {
                day.lastInteractionAt = last
            }
        }

        data.days[key] = day
        pruneDays(now: now)
        save()
    }

    /// 日记 / 待办 / 对话派生：第一次、怪事册的日切。
    /// 「每日一问」已从界面移除，不再在刷新时推进它的状态机；
    /// 旧字段仍保留在 `ExperienceData` 里，老 JSON 继续无损解码。
    func refreshDerived(
        diary: [DiaryEntry],
        todos: [TodoItem],
        chats: [ChatEvidence],
        now: Date = Date()
    ) {
        for entry in diary {
            let key = ExperienceCalendar.dayKey(entry.date)
            var day = data.days[key] ?? LifeDay(dayKey: key)
            day.diaryWritten = true
            data.days[key] = day
        }

        let earliest = (diary.map(\.date) + todos.map(\.createdAt)).min()
        if let earliest, earliest < data.firstLaunchAt {
            data.firstLaunchAt = earliest
        }

        let quoteMap = quotes(diary: diary, chats: chats)
        let history = FirstTimesHistory(
            days: allDays,
            diaryDays: Set(diary.map { ExperienceCalendar.dayKey($0.date) }),
            firstLaunchAt: data.firstLaunchAt,
            todayKey: ExperienceCalendar.dayKey(now),
            now: now,
            quotes: quoteMap
        )
        let newUnlocks = FirstTimesEngine.newUnlocks(
            history: history,
            existingIDs: Set(data.firstUnlocks.map(\.id))
        )
        if !newUnlocks.isEmpty {
            data.firstUnlocks.append(contentsOf: newUnlocks)
            data.lastFirstDiscoveryDay = ExperienceCalendar.dayKey(now)
            data.recentFirstTitle = newUnlocks.max { $0.unlockedAt < $1.unlockedAt }?.title
        }

        data.oddities = OddityEngine.refresh(
            existing: data.oddities,
            deletedKeys: data.deletedOddityKeys,
            diary: diary.map { (date: $0.date, text: $0.text) },
            chats: chats.map { (date: $0.date, text: $0.text) },
            now: now
        )

        save()
    }

    // MARK: - 派生读数

    var allDays: [LifeDay] {
        data.days.values.sorted { $0.dayKey < $1.dayKey }
    }

    func day(for date: Date) -> LifeDay? {
        data.days[ExperienceCalendar.dayKey(date)]
    }

    func todayDay(now: Date = Date()) -> LifeDay {
        let key = ExperienceCalendar.dayKey(now)
        return data.days[key] ?? LifeDay(dayKey: key)
    }

    func daysKnown(now: Date = Date()) -> Int {
        let start = Calendar.current.startOfDay(for: data.firstLaunchAt)
        let today = Calendar.current.startOfDay(for: now)
        let days = Calendar.current.dateComponents([.day], from: start, to: today).day ?? 0
        return max(1, days + 1)
    }

    var firstUnlocks: [FirstUnlock] {
        data.firstUnlocks.sorted { $0.unlockedAt > $1.unlockedAt }
    }

    var oddities: [Oddity] {
        data.oddities.sorted { $0.createdAt > $1.createdAt }
    }

    // MARK: - 早晚仪式

    /// 每次回到今天页时调用；同一时段每天最多返回一次。
    func sessionRitual(now: Date = Date()) -> RitualKind? {
        let today = ExperienceCalendar.dayKey(now)
        guard data.closedDay != today else { return nil }
        guard let kind = RitualEngine.window(for: now) else { return nil }

        switch kind {
        case .morning:
            guard data.morningEvaluatedDay != today else { return nil }
            data.morningEvaluatedDay = today
            if data.morningShownDay == today || data.morningSkippedDay == today {
                save()
                return nil
            }
            data.morningShownDay = today
            save()
            return .morning

        case .evening:
            guard data.eveningEvaluatedDay != today else { return nil }
            data.eveningEvaluatedDay = today
            if data.eveningShownDay == today || data.eveningSkippedDay == today {
                save()
                return nil
            }
            data.eveningShownDay = today
            save()
            return .evening
        }
    }

    func skipRitual(_ kind: RitualKind, now: Date = Date()) {
        let today = ExperienceCalendar.dayKey(now)
        switch kind {
        case .morning:
            data.morningSkippedDay = today
            data.morningSkipCount += 1
        case .evening:
            data.eveningSkippedDay = today
            data.eveningSkipCount += 1
        }
        save()
    }

    func completeEvening(note: String, now: Date = Date()) {
        data.closedDay = ExperienceCalendar.dayKey(now)
        data.eveningNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        data.eveningShownDay = ExperienceCalendar.dayKey(now)
        data.eveningEvaluatedDay = ExperienceCalendar.dayKey(now)
        save()
    }

    /// 通知深链打断了正在展示的仪式：清掉今天的「已展示」标记，等 sheet 关掉后再补一次。
    func allowRitualAgain(_ kind: RitualKind, now: Date = Date()) {
        let today = ExperienceCalendar.dayKey(now)
        switch kind {
        case .morning:
            if data.morningShownDay == today {
                data.morningShownDay = nil
                data.morningEvaluatedDay = nil
            }
        case .evening:
            if data.eveningShownDay == today {
                data.eveningShownDay = nil
                data.eveningEvaluatedDay = nil
            }
        }
        save()
    }

    func isTodayClosed(now: Date = Date()) -> Bool {
        data.closedDay == ExperienceCalendar.dayKey(now)
    }

    func eveningInput(now: Date = Date(), diary: [DiaryEntry]) -> EveningInput {
        let calendar = Calendar.current
        let today = todayDay(now: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)
        let todayDiary = diary
            .filter { calendar.isDate($0.date, inSameDayAs: now) }
            .sorted { $0.date > $1.date }
            .first
        return EveningInput(
            steps: today.steps,
            yesterdaySteps: yesterday.flatMap { day(for: $0)?.steps },
            focusSeconds: today.focusSeconds,
            completedTodos: today.completedTodos,
            opens: today.opens,
            firstOpenMinutes: today.firstOpenMinutes,
            lastInteractionAt: today.lastInteractionAt,
            diaryTitle: todayDiary?.title,
            calendar: calendar
        )
    }

    func morningSkipCount() -> Int { data.morningSkipCount }
    func eveningSkipCount() -> Int { data.eveningSkipCount }

    // MARK: - 每日猜谜

    func quiz(now: Date = Date(), actualSteps: Int) -> DailyQuizState? {
        let today = ExperienceCalendar.dayKey(now)
        if data.quizSkippedDays.contains(today) { return nil }

        if data.quizDay != today {
            let history = allDays.filter { $0.dayKey != today }
            let guess = DailyPlayEngine.guess(now: now, days: history)
            data.quizDay = today
            data.quizGuess = guess.value
            data.quizRevealed = false
            data.quizActualSteps = 0
            data.quizRevealedAt = nil
            save()
        }

        let line = DailyPlayEngine.guess(
            now: now,
            days: allDays.filter { $0.dayKey != today }
        ).line
        return DailyQuizState(
            dayKey: today,
            guess: data.quizGuess,
            guessLine: line,
            revealed: data.quizRevealed,
            actualSteps: data.quizActualSteps,
            revealLine: data.quizRevealed
                ? DailyPlayEngine.revealLine(guess: data.quizGuess, actual: data.quizActualSteps)
                : nil,
            actualKnown: actualSteps > 0
        )
    }

    @discardableResult
    func revealQuiz(actualSteps: Int, now: Date = Date()) -> DailyQuizState? {
        let today = ExperienceCalendar.dayKey(now)
        guard data.quizDay == today, !data.quizRevealed else { return nil }
        guard actualSteps > 0 else {
            noteLookupMiss("今天的步数还没拿到", now: now)
            return nil
        }
        data.quizRevealed = true
        data.quizActualSteps = actualSteps
        data.quizRevealedAt = now
        save()
        return quiz(now: now, actualSteps: actualSteps)
    }

    func skipQuiz(now: Date = Date()) {
        data.quizSkippedDays.insert(ExperienceCalendar.dayKey(now))
        save()
    }

    // MARK: - 每日一问

    func questionStatus(now: Date = Date()) -> DailyQuestionStatus {
        let today = ExperienceCalendar.dayKey(now)
        if let paused = data.question.pausedUntil, now < paused {
            return .paused(paused)
        }
        if data.question.answeredDay == today {
            return .answered(data.question.answered.last?.answer ?? "")
        }
        if data.question.lastPresentedDay == today {
            return .due(DailyPlayEngine.question(for: today))
        }
        return .idle
    }

    @discardableResult
    func answerQuestion(_ answer: String, now: Date = Date()) -> Bool {
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let today = ExperienceCalendar.dayKey(now)
        guard data.question.lastPresentedDay == today,
              data.question.answeredDay != today else { return false }
        let question = DailyPlayEngine.question(for: today)
        DailyPlayEngine.recordAnswer(
            &data.question,
            question: question,
            answer: trimmed,
            now: now
        )
        AssistantMemory.add(
            "每日一问 · \(question) \(trimmed)",
            kind: .preference,
            key: "daily-question-\(today)"
        )
        save()
        return true
    }

    // MARK: - 状态条 / 回来感知

    func statusSeed(now: Date = Date()) -> Int {
        ensureStatusSeed(now)
        return data.statusSeed
    }

    func markBackground(now: Date = Date()) {
        data.lastBackgroundAt = now
        data.lastActiveAt = now
        save()
    }

    func markActive(now: Date = Date()) {
        // 只有真正超过 90 分钟的离开才触发一次「回来感知」，并把这段时长锁死。
        // 之后接个电话、切一下后台（不到 90 分钟）不会覆盖成「1 分钟没见」。
        if let background = data.lastBackgroundAt {
            let gap = now.timeIntervalSince(background)
            if gap >= Self.welcomeBackThreshold {
                data.welcomeBackAt = now
                data.awayMinutes = max(1, Int(gap / 60))
            }
        }
        data.lastActiveAt = now
        save()
    }

    func welcomeBackLine(now: Date = Date()) -> String? {
        // 深夜安静态：不弹「刚去忙了？」打扰，和对话层 TimeTone 一致
        guard TimeTone.standard.profile(at: now).phase != .lateNight else { return nil }
        guard let at = data.welcomeBackAt else { return nil }
        // 跨天 / 放太久：这条感知已经过期，清掉，别再拿旧数字说话。
        guard Calendar.current.isDate(at, inSameDayAs: now),
              now.timeIntervalSince(at) <= Self.welcomeBackMaxAge else {
            clearWelcomeBack()
            return nil
        }
        // 旧版本只存了 welcomeBackAt，没有 awayMinutes：用当时的后台时刻补算一次。
        let minutes: Int
        if let locked = data.awayMinutes {
            minutes = locked
        } else if let background = data.lastBackgroundAt {
            minutes = max(1, Int(at.timeIntervalSince(background) / 60))
        } else {
            clearWelcomeBack()
            return nil
        }
        guard minutes >= Int(Self.welcomeBackThreshold / 60) else {
            clearWelcomeBack()
            return nil
        }
        if minutes >= 120 {
            return "刚去忙了？\(minutes / 60) 小时 \(minutes % 60) 分钟没见。"
        }
        return "刚去忙了？\(minutes) 分钟没见。"
    }

    /// 消费掉这条感知：连同时长一起清 nil。
    func dismissWelcomeBack() {
        clearWelcomeBack()
    }

    private func clearWelcomeBack() {
        guard data.welcomeBackAt != nil || data.awayMinutes != nil else { return }
        data.welcomeBackAt = nil
        data.awayMinutes = nil
        save()
    }

    // MARK: - 今天卡片重排

    func todayOrder(now: Date = Date(), steps: Int) -> TodayCardOrder {
        if data.reorderRestoredDay == ExperienceCalendar.dayKey(now) {
            return TodayCardOrder(briefFirst: false, reason: nil)
        }
        // 只把最近 7 天的真实 LifeDay 传进去：没有历史就不该出现具体时刻。
        let calendar = Calendar.current
        let weekStart = calendar.date(
            byAdding: .day,
            value: -6,
            to: calendar.startOfDay(for: now)
        ) ?? now
        let todayKey = ExperienceCalendar.dayKey(now)
        let recentDays = data.days.values.filter { day in
            guard day.dayKey <= todayKey,
                  let date = ExperienceCalendar.date(fromDayKey: day.dayKey) else {
                return false
            }
            return date >= weekStart
        }
        return TodayOrderEngine.order(now: now, steps: steps, recentDays: recentDays)
    }

    func restoreTodayOrder(now: Date = Date()) {
        data.reorderRestoredDay = ExperienceCalendar.dayKey(now)
        save()
    }

    // MARK: - 第一次 / 怪事

    func newFirstHint(now: Date = Date()) -> String? {
        let today = ExperienceCalendar.dayKey(now)
        guard data.lastFirstDiscoveryDay == today,
              data.seenFirstsDay != today else { return nil }
        return data.recentFirstTitle
    }

    func markFirstsSeen(now: Date = Date()) {
        data.seenFirstsDay = ExperienceCalendar.dayKey(now)
        save()
    }

    /// 删除一条怪事：只按这条的 stableID 记账，不写 text ——
    /// 否则同一模板的其它句子会被一起封杀，等于永久封掉整类。
    func deleteOddity(_ oddity: Oddity) {
        data.deletedOddityKeys.insert(oddity.id)
        var archived = data.deletedOddities.filter { $0.id != oddity.id }
        archived.append(oddity)
        data.deletedOddities = Array(archived.suffix(20))
        data.oddities.removeAll { $0.id == oddity.id }
        save()
    }

    /// 删掉的怪事：按时间倒序，给我们页的「恢复」列表用。
    var deletedOddities: [Oddity] {
        data.deletedOddities.sorted { $0.createdAt > $1.createdAt }
    }

    /// 恢复某条被删掉的怪事：解除 stableID 封锁并放回列表。
    @discardableResult
    func restoreOddity(_ oddity: Oddity) -> Bool {
        data.deletedOddityKeys.remove(oddity.id)
        data.deletedOddities.removeAll { $0.id == oddity.id }
        if !data.oddities.contains(where: { $0.id == oddity.id }) {
            data.oddities.append(oddity)
        }
        save()
        return true
    }

    // MARK: - 不完美 UI

    func retractAnswer(title: String, now: Date = Date()) {
        data.retractedAnswerDay = ExperienceCalendar.dayKey(now)
        data.retractedAnswerTitle = title
        save()
    }

    func retractedAnswer(now: Date = Date()) -> String? {
        guard data.retractedAnswerDay == ExperienceCalendar.dayKey(now) else { return nil }
        return data.retractedAnswerTitle
    }

    func clearRetractedAnswer() {
        data.retractedAnswerDay = nil
        data.retractedAnswerTitle = nil
        save()
    }

    func noteLookupMiss(_ text: String, now: Date = Date()) {
        data.lookupMissDay = ExperienceCalendar.dayKey(now)
        data.lookupMissText = text
        save()
    }

    func lookupMiss(now: Date = Date()) -> String? {
        guard data.lookupMissDay == ExperienceCalendar.dayKey(now) else { return nil }
        return data.lookupMissText
    }

    func dismissLookupMiss() {
        data.lookupMissDay = nil
        data.lookupMissText = nil
        save()
    }

    func registerReplacement(now: Date = Date()) -> ReplacementDecision {
        let today = ExperienceCalendar.dayKey(now)
        if data.refreshRefusedDay == today { return .refused }
        if data.refreshTapDay != today {
            data.refreshTapDay = today
            data.refreshTapCount = 0
        }
        data.refreshTapCount += 1
        if data.refreshTapCount >= 3 {
            data.refreshRefusedDay = today
            save()
            return .refused
        }
        save()
        return .allowed
    }

    func replacementRefused(now: Date = Date()) -> Bool {
        data.refreshRefusedDay == ExperienceCalendar.dayKey(now)
    }

    // MARK: - 下拉求真

    func nextRefreshTruth(now: Date = Date()) -> String {
        let context = refreshTruthContext(now: now)
        data.refreshTruthIndex = RefreshTruths.nextIndex(
            after: data.refreshTruthIndex,
            context: context
        )
        save()
        return RefreshTruths.line(at: data.refreshTruthIndex, context: context)
    }

    /// 只用真实本地数据组装求真上下文；没有的数据留空，由文案层退化成无数字观察句。
    private func refreshTruthContext(now: Date) -> RefreshTruthContext {
        let calendar = Calendar.current
        let todayKey = ExperienceCalendar.dayKey(now)
        let weekStart = calendar.date(
            byAdding: .day,
            value: -6,
            to: calendar.startOfDay(for: now)
        ) ?? now
        let recentDays = data.days.values
            .filter { day in
                guard day.dayKey <= todayKey,
                      let date = ExperienceCalendar.date(fromDayKey: day.dayKey) else {
                    return false
                }
                return date >= weekStart
            }
            .sorted { $0.dayKey < $1.dayKey }

        return RefreshTruthContext(
            now: now,
            calendar: calendar,
            recentDays: recentDays,
            today: data.days[todayKey],
            knownDays: daysKnown(now: now),
            diaryCount: DiaryStore.shared.entries.count,
            openLoopCount: OpenLoopStore.shared.openCount(),
            pendingTodoCount: TodoStore.shared.active.count
        )
    }

    // MARK: - 落盘

    private func ensureStatusSeed(_ now: Date) {
        let today = ExperienceCalendar.dayKey(now)
        guard data.statusSeedDay != today else { return }
        data.statusSeedDay = today
        data.statusSeed = Int(now.timeIntervalSince1970.truncatingRemainder(dividingBy: 997))
    }

    private func pruneDays(now: Date) {
        let cutoff = Calendar.current.date(byAdding: .day, value: -180, to: now) ?? now
        data.days = data.days.filter { entry in
            guard let date = ExperienceCalendar.date(fromDayKey: entry.key) else { return false }
            return date >= cutoff
        }
    }

    private func quotes(diary: [DiaryEntry], chats: [ChatEvidence]) -> [String: String] {
        var result: [String: String] = [:]
        for entry in diary.sorted(by: { $0.date < $1.date }) {
            let key = ExperienceCalendar.dayKey(entry.date)
            if let sentence = Self.firstSentence(entry.text) {
                result[key] = sentence
            }
        }
        for chat in chats.sorted(by: { $0.date < $1.date }) {
            let key = ExperienceCalendar.dayKey(chat.date)
            if result[key] == nil, let sentence = Self.firstSentence(chat.text) {
                result[key] = sentence
            }
        }
        return result
    }

    private static func firstSentence(_ text: String) -> String? {
        let separators = CharacterSet(charactersIn: "。！？!?\n")
        let sentence = text
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { $0.count >= 4 }
        guard let sentence else { return nil }
        return sentence.count <= 60 ? sentence : String(sentence.prefix(60)) + "…"
    }

    private func save() {
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .deferredToDate
            let raw = try encoder.encode(data)
            try raw.write(to: fileURL, options: .atomic)
        } catch {
            AppLog.error("活人感状态保存失败：\(error.localizedDescription)")
        }
    }

    private static func load(from url: URL) -> ExperienceData? {
        guard let raw = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ExperienceData.self, from: raw)
    }

    private static func preserveCorruptFileIfNeeded(at url: URL) {
        guard let raw = try? Data(contentsOf: url), !raw.isEmpty else { return }
        let stamp = Int(Date().timeIntervalSince1970)
        let copy = url.deletingLastPathComponent()
            .appendingPathComponent("alive_experience.corrupt-\(stamp).json")
        try? raw.write(to: copy)
        AppLog.error("活人感状态读取失败，已忽略旧文件并另存备份")
    }
}
