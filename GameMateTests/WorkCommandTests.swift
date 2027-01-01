import XCTest
@testable import GameMate

final class WorkCommandTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        return calendar
    }

    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 12))!
    }

    private func command(_ text: String) -> WorkIntent? {
        WorkIntentParser.command(text, now: now, calendar: calendar)
    }

    func testStandaloneTaskAndReminders() {
        let tomorrow = calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 15))
        let expected = WorkIntent(task: "整理参考图", due: tomorrow, journal: "")
        for input in ["提醒我明天下午三点整理参考图", "明天 15:00 提醒我整理参考图。", "请帮我新增一个待办：明天下午3点整理参考图"] {
            XCTAssertEqual(command(input), expected, input)
            XCTAssertNil(WorkIntentParser.parse(input, now: now, calendar: calendar))
        }
        XCTAssertEqual(command("帮我把买画纸加入待办清单"), WorkIntent(task: "买画纸", due: nil, journal: ""))
        XCTAssertEqual(command("添加待办：寄快递"), WorkIntent(task: "寄快递", due: nil, journal: ""))
    }

    func testJournalKeepsDatesAndNegationsInBody() {
        let body = "明天上午9点去写生，远景不要太满。"
        for input in ["记一篇日记：" + body, "请帮我写日记，" + body, "记录一条日记\n" + body] {
            XCTAssertEqual(command(input), WorkIntent(task: "", due: nil, journal: body), input)
            XCTAssertNil(WorkIntentParser.parse(input, now: now, calendar: calendar))
        }
    }

    func testCompoundStillUsesOriginalParser() throws {
        for input in [
            "明天下午3点整理海面参考图，并记一篇日记：海面要留白",
            "请写日记：风停了，云还在；然后提醒我下周一上午九点半提交草稿"
        ] {
            let expected = try XCTUnwrap(WorkIntentParser.parse(input, now: now, calendar: calendar))
            XCTAssertEqual(command(input), expected)
        }
    }

    func testDoesNotCreateFromAmbiguousOrIncompleteText() {
        for input in [
            "", "明天下午三点整理参考图", "如果明天有空就提醒我买票", "提醒我明天",
            "能否提醒我明天去看展", "不要添加待办：买书", "可以把买纸加入待办吗？", "把这个加入待办",
            "我已经把买纸加入待办", "我不希望你把买票加入待办", "提醒我明天会不会下雨",
            "写日记有什么好处", "帮我写一篇日记", "记日记：……", "提醒我：……",
            "添加待办：明天25:00整理相册", "添加待办：买票，并写日记：",
            "写日记：早霞，同时提醒我明天25点出发", "写日记：晚霞，然后写日记：又下雨了"
        ] {
            XCTAssertNil(command(input), input)
        }
    }

    func testProgressQueriesMatchWholeUtterances() {
        for input in [
            "帮我看看当前事项的进度", "这件事进展如何？", "这个项目做到哪一步了",
            "我下一步该做什么", "接下来我应该先做什么？", "下一步呢", "最近完成了什么？", "我最近做完了哪些任务",
            "这周完成了哪些任务", "今天完成了什么？", "本周我完成了多少待办", "刚刚做完了什么"
        ] {
            XCTAssertTrue(WorkIntentParser.progressQuery(input), input)
            XCTAssertNil(command(input), input)
        }
        for input in [
            "", "你好", "如何管理项目进度？", "下一步棋怎么走？", "最近完成了什么科学实验？",
            "不要查当前进度", "我不想知道下一步", "如果有进度就告诉我", "记录日记：今天完成了什么？",
            "提醒我明天查看进度", "帮我看一下天气", "接下来会下雨吗"
        ] {
            XCTAssertFalse(WorkIntentParser.progressQuery(input), input)
        }
    }

    @MainActor
    func testLocalOnlyComposerRequiresUnquotedTextWithoutAttachments() {
        let draft = ChatDraft()
        func canSend(busy: Bool = false) -> Bool {
            ChatComposerBar.canSend(draft: draft, hasKey: false, cloudChatAvailable: false, busy: busy)
        }
        draft.text = "如何管理项目进度？"
        XCTAssertFalse(canSend())
        for input in ["提醒我买纸", "写日记：天气晴朗", "下一步该做什么？"] {
            draft.text = input
            XCTAssertTrue(canSend(), input)
            XCTAssertFalse(canSend(busy: true))
            draft.quote = "引用"
            XCTAssertFalse(canSend())
            draft.quote = nil
        }
        draft.attachments.items.append(ComposedAttachment(
            attachment: ChatAttachment(kind: .text, fileName: "note.txt", relativePath: ""),
            extractedText: "正文", previewImage: nil, visionImageJPEG: nil, pending: false, failureNote: nil
        ))
        XCTAssertFalse(canSend())
        XCTAssertTrue(ChatComposerBar.canSend(draft: draft, hasKey: true, cloudChatAvailable: false, busy: false))
    }
}
