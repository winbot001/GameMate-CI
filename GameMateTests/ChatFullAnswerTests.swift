import XCTest
import UIKit
@testable import GameMate

/// 对话回归完整高信息量直答（feat/chat-full-answer）
///
/// 锁死四件事：
/// 1. 一条回复就是一个气泡，不再按句拆成碎气泡；
/// 2. 正文里的 Markdown（列表 / 代码块 / 引用 / 加粗 / 链接）能被渲染出来，且不吞字；
/// 3. `TimeTone` 只认时段，不截断句数、不压扁列表、深夜不拦截提问；
/// 4. 「具体项目名 + 这是什么 / 怎么用」这类问题，第一轮就先查实据。
@MainActor
final class ChatFullAnswerTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func date(hour: Int, minute: Int = 0) -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 11
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components)!
    }

    // MARK: - 1. 单气泡完整渲染

    func testAssistantReplyIsOneBubbleWithFullText() {
        let answer = """
        榜上看到的是「awesome-gamedev-agent-skills」，它是一份给游戏开发用的 agent skills 合集。
        核心特点：
        - 关卡设计提示词
        - 数值平衡提示词

        安装：
        ```bash
        git clone https://github.com/example/awesome-gamedev-agent-skills
        ```

        1. 克隆仓库
        2. 把 skills 目录拷到 ~/.claude/skills
        """

        let segments = ChatBubblePresentation.segments(for: answer)
        XCTAssertEqual(segments.count, 1, "一条回复只允许一个气泡，禁止按句拆碎")
        XCTAssertEqual(segments.first, answer.trimmingCharacters(in: .whitespacesAndNewlines))
        XCTAssertTrue(segments[0].contains("- 关卡设计提示词"))
        XCTAssertTrue(segments[0].contains("```bash"))
        XCTAssertTrue(segments[0].contains("2. 把 skills 目录拷到"))
    }

    func testEmptyReplyRendersNoBubble() {
        XCTAssertTrue(ChatBubblePresentation.segments(for: "").isEmpty)
        XCTAssertTrue(ChatBubblePresentation.segments(for: "   \n ").isEmpty)
    }

    /// 以前会按 1–4 段编排打字停顿；现在一条长回复也只出现一次
    func testLongMultiSentenceReplyIsNotSplit() {
        let answer = "第一句。第二句。第三句。第四句。第五句。第六句。"
        XCTAssertEqual(ChatBubblePresentation.segments(for: answer), [answer])
    }

    // MARK: - 2. 完整 Markdown 渲染

    func testMarkdownRendersListsCodeQuoteAndLinks() {
        let markdown = """
        # 标题

        - 步骤一
        - 步骤二

        1. 第一条
        2. 第二条

        ```swift
        let x = 1
        ```

        > 引用一句

        **加粗** 与 [链接](https://example.com)
        """

        let style = ChatMarkdown.Style(
            font: .systemFont(ofSize: 17),
            textColor: .label,
            secondaryTextColor: .secondaryLabel,
            linkColor: .systemBlue
        )
        let attributed = ChatMarkdown.attributed(markdown, style: style)
        let plain = attributed.string

        XCTAssertTrue(plain.contains("标题"))
        XCTAssertTrue(plain.contains("• 步骤一"), "无序列表要保留成要点")
        XCTAssertTrue(plain.contains("1. 第一条"), "有序列表要保留编号")
        XCTAssertTrue(plain.contains("let x = 1"), "代码块内容必须原样保留")
        XCTAssertTrue(plain.contains("引用一句"))
        XCTAssertTrue(plain.contains("加粗"))
        XCTAssertFalse(plain.contains("**"), "行内语法不该裸露")
        XCTAssertFalse(plain.contains("```"), "代码围栏不该出现在正文里")

        var found: URL?
        attributed.enumerateAttribute(
            .link,
            in: NSRange(location: 0, length: attributed.length)
        ) { value, _, _ in
            if let url = value as? URL { found = url }
        }
        XCTAssertEqual(found?.absoluteString, "https://example.com")
    }

    func testPlainParagraphKeepsEverySentence() {
        let style = ChatMarkdown.Style(
            font: .systemFont(ofSize: 17),
            textColor: .label,
            secondaryTextColor: .secondaryLabel,
            linkColor: .systemBlue
        )
        let text = "第一句说明。第二句补细节。第三句给结论。"
        XCTAssertTrue(ChatMarkdown.attributed(text, style: style).string.contains("第二句补细节"))
    }

    // MARK: - 3. TimeTone 不再截断正文

    func testFinalizeKeepsFullBodyAtAnyHour() {
        let body = """
        第一段背景说明。
        第二段细节：
        - 要点一
        - 要点二
        1. 第一步
        2. 第二步
        ```bash
        pip install awesome-gamedev-agent-skills
        ```
        """
        // 文字界面：原样保留（含列表、代码块、多段）
        XCTAssertEqual(ChatBubblePresentation.finalizedAnswer(body, voiceCall: false), body)
        // 语音播报才压换行
        XCTAssertFalse(ChatBubblePresentation.finalizedAnswer(body, voiceCall: true).contains("\n"))
    }

    func testTimeToneOnlyCarriesPhaseNotContentLimits() {
        let night = TimeTone.standard.profile(at: date(hour: 23, minute: 30), calendar: calendar)
        XCTAssertEqual(night.phase, .lateNight)
        XCTAssertFalse(night.allowsProactive, "深夜不主动开口")

        let dawn = TimeTone.standard.profile(at: date(hour: 6, minute: 0), calendar: calendar)
        XCTAssertEqual(dawn.phase, .dawn)
        XCTAssertTrue(dawn.allowsProactive)
    }

    /// 深夜提重活（做计划、查资料）也要正常作答，不许换成「这个明天说，你先睡。」
    func testLateNightHeavyQuestionIsNeverReplacedByClosingLine() async throws {
        try XCTSkipIf(AssistantViewModel.currentAPIKey != nil, "本机配了 Key，这条只在无 Key 的 CI 环境跑")

        let model = AssistantViewModel()
        let cal = calendar
        model.nowProvider = {
            var components = DateComponents()
            components.year = 2026
            components.month = 12
            components.day = 11
            components.hour = 23
            components.minute = 30
            return cal.date(from: components) ?? Date()
        }

        _ = await model.send(
            "帮我安排一下明天的计划",
            settings: SettingsStore(),
            todos: TodoStore(),
            diary: DiaryStore(),
            speakReply: false,
            speaker: SpeechSpeaker()
        )

        XCTAssertFalse(
            model.messages.contains { $0.text.contains("这个明天说") },
            "深夜也不许把用户的提问打发成「这个明天说，你先睡。」"
        )
    }

    // MARK: - 4. 第一轮主动查证

    func testRepoQuestionTriggersFirstRoundLookup() {
        let model = AssistantViewModel()
        guard let plan = model.lookupPlan(for: "awesome-gamedev-agent-skills 这是什么，怎么用") else {
            XCTFail("具体项目名 + 「这是什么、怎么用」必须在本地就判成要查证")
            return
        }
        XCTAssertEqual(plan.repo, "awesome-gamedev-agent-skills")
        XCTAssertTrue(plan.query.contains("awesome-gamedev-agent-skills"))
        // 实据指令只说「已经查过、直接用」，不规定回答章节
        XCTAssertTrue(plan.directive.contains("查过"))
        XCTAssertFalse(plan.directive.contains("分点"))
        XCTAssertFalse(plan.directive.contains("代码块"))
    }

    func testLookupPlanCoversRepoToolAndVersionQuestions() {
        XCTAssertNotNil(FactLookupIntent.plan(for: "owner/repo 介绍一下"))
        XCTAssertNotNil(FactLookupIntent.plan(for: "Claude Code 怎么安装"))
        XCTAssertNotNil(FactLookupIntent.plan(for: "DeepSeek 最新价格是多少"))
        XCTAssertNotNil(FactLookupIntent.plan(for: "这个开源工具怎么配置"))
    }

    func testLookupPlanIgnoresChitChatAndLocalChores() {
        XCTAssertNil(FactLookupIntent.plan(for: "晚安"))
        XCTAssertNil(FactLookupIntent.plan(for: "在吗"))
        XCTAssertNil(FactLookupIntent.plan(for: "帮我安排一下明天的计划"))
        XCTAssertNil(FactLookupIntent.plan(for: "今天心情有点差"))
    }

    func testRepoTokenRecognition() {
        XCTAssertEqual(
            FactLookupIntent.repositoryToken(in: "看看 awesome-gamedev-agent-skills 这个仓库"),
            "awesome-gamedev-agent-skills"
        )
        XCTAssertEqual(FactLookupIntent.repositoryToken(in: "openai/swift-sdk 怎么样"), "openai/swift-sdk")
        XCTAssertNil(FactLookupIntent.repositoryToken(in: "晚安"))
        XCTAssertNil(FactLookupIntent.repositoryToken(in: "今天天气怎么样"))
    }

    // MARK: - 5. 系统提示极简 + 客户端零固定式回答（源码契约）

    func testSystemPromptHasIdentityAndToolRulesButNoPersonaRules() {
        let model = AssistantViewModel()
        let text = model.systemPrompt(callMode: false)

        XCTAssertTrue(text.contains("你是「鲸」"), "系统提示要先说清自己是谁")
        XCTAssertTrue(text.contains("web_search"), "联网搜索的用法必须留在提示里")
        XCTAssertTrue(text.contains("get_stock"))
        XCTAssertTrue(text.contains("search_nearby"))

        // 曾经的「活人感宪法 / 性格滑块 / 短句 / 禁止列表 / 装不完美」一条都不许回来
        for banned in [
            "宪法", "性格", "语气要求", "微信", "一两句", "2–4 句", "最多 2 句", "最多 4 句",
            "不要列清单", "不要用 Markdown", "不完美", "先接人", "先接情绪", "话术"
        ] {
            XCTAssertFalse(text.contains(banned), "系统提示不该再出现「\(banned)」")
        }
    }

    func testVoiceSystemPromptDropsSentenceCaps() {
        let model = AssistantViewModel()
        let text = model.systemPrompt(callMode: true)
        XCTAssertTrue(text.contains("语音通话"))
        for banned in ["一两句", "1–2 句", "宪法", "性格"] {
            XCTAssertFalse(text.contains(banned), "语音提示不该再写死「\(banned)」")
        }
    }

    /// 客户端不许再有固定式回答：这些符号一旦回到源码里，就说明拦截/模板/分条又长回来了。
    func testClientHasNoFixedReplyOrPostProcessing() throws {
        let viewModel = try codeOnly(relativePath: "GameMate/Services/AssistantViewModel.swift")
        for banned in [
            "AssistantPersona",
            "ImperfectionProtocol",
            "TimeTone.enforce",
            "lateNightDeferralReply",
            "lateNightClosing",
            "deliverOpenLoop",
            "OpenLoopCopy",
            "textSegments",
            "MessageSplitter.split"
        ] {
            XCTAssertFalse(viewModel.contains(banned), "AssistantViewModel 里不该再出现 \(banned)")
        }

        let view = try codeOnly(relativePath: "GameMate/Views/AssistantView.swift")
        for banned in ["textSegments", "visibleSegmentCount", "typingPause", "revealNewAssistant"] {
            XCTAssertFalse(view.contains(banned), "AssistantView 里不该再出现 \(banned)")
        }

        let root = repoRoot()
        for dead in [
            "GameMate/Core/Brain/ImperfectionProtocol.swift",
            "GameMate/Core/Brain/ChatMessageSegments.swift",
            "GameMate/Models/AssistantPersona.swift"
        ] {
            XCTAssertFalse(
                FileManager.default.fileExists(atPath: root.appendingPathComponent(dead).path),
                "\(dead) 已经下线，不该再出现在仓库里"
            )
        }
    }

    private func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    /// 只检查会编译的代码行，注释里会解释「为什么删掉」，不该被当成违规
    private func codeOnly(relativePath: String) throws -> String {
        let url = repoRoot().appendingPathComponent(relativePath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("源码不在预期的检出路径：\(url.path)")
        }
        let source = try String(contentsOf: url, encoding: .utf8)
        return source
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix("//") && !$0.hasPrefix("/*") && !$0.hasPrefix("*") }
            .joined(separator: "\n")
    }
}