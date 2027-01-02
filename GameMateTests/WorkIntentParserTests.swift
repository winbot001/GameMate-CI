import XCTest
@testable import GameMate

final class WorkIntentParserTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        return calendar
    }

    // 2026 年 12 月 31 日是星期四，跨年和下周一都能确定复现。
    private func parse(_ text: String) -> WorkIntent? {
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 12))!
        return WorkIntentParser.parse(text, now: now, calendar: calendar)
    }

    private func january(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date? {
        calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute))
    }

    func testScheduledActionAndDiary() {
        XCTAssertEqual(parse("明天下午3点整理海面参考图，并记一篇日记：海面要留白"),
                       WorkIntent(task: "整理海面参考图", due: january(1, 15), journal: "海面要留白"))
    }

    func testExplicitTaskWithoutDueDate() {
        XCTAssertEqual(parse("帮我把整理参考图加入待办，同时写日记：海面要留白，近景不要太满。"),
                       WorkIntent(task: "整理参考图", due: nil, journal: "海面要留白，近景不要太满。"))
    }

    func testJournalFirstPreservesContentAndParsesWeekday() {
        XCTAssertEqual(parse("请写日记：风停了，云还在；然后提醒我下周一上午九点半提交草稿"),
                       WorkIntent(task: "提交草稿", due: january(4, 9, 30), journal: "风停了，云还在"))
        XCTAssertEqual(parse("记一篇日记：今晚有月亮。再把买画纸加入待办"),
                       WorkIntent(task: "买画纸", due: nil, journal: "今晚有月亮"))
    }

    func testDateAndClockOnlyComeFromTask() {
        XCTAssertEqual(parse("添加待办：后天 14:05 看展\n写日记: 今天 12:00 下雨了"),
                       WorkIntent(task: "看展", due: january(2, 14, 5), journal: "今天 12:00 下雨了"))
        XCTAssertEqual(parse("明晚八点提醒我给妈妈打电话并写日记：想家了"),
                       WorkIntent(task: "给妈妈打电话", due: january(1, 20), journal: "想家了"))
        XCTAssertEqual(parse("新建一个任务：明天寄快递，顺便记日记：包裹已打好"),
                       WorkIntent(task: "寄快递", due: january(1, 9), journal: "包裹已打好"))
    }

    func testSingleIntentAndQuestionsFallThrough() {
        for text in [
            "", "帮我把整理参考图加入待办", "明天下午三点整理海面参考图",
            "写日记：我已经整理好参考图了", "提醒我明天写日记：观察光影",
            "可以帮我把整理参考图加入待办，同时写日记：天晴了吗？",
            "查看明天的待办，同时写日记：看到了", "怎么添加待办：买票，并写日记：坐火车",
            "不要添加待办：买书，并写日记：计划有变", "添加待办：买书，不要写日记：计划有变",
            "不想把买书加入待办，同时写日记：暂时不买",
            "如果明天下午3点整理海面参考图，并记一篇日记：海面要留白"
        ] {
            XCTAssertNil(parse(text), text)
        }
    }

    func testIncompleteAmbiguousAndInvalidInputsFallThrough() {
        for text in [
            "整理参考图，并写日记：海面要留白", "明天下午三点可能去看展，并写日记：看看再说",
            "明天下午三点天气晴朗，并写日记：去公园", "把这个加入待办，并写日记：下次再说",
            "添加待办：，同时写日记：天晴了", "添加待办：买票，并写日记：  ",
            "添加待办：买票，并写日记：……", "提醒我明天二十五点读书，同时写日记：继续读",
            "添加待办：明天25:00整理相册，并写日记：明天继续",
            "提醒我明天晚上八点70分读书，同时写日记：继续读",
            "添加待办：画海面，并写日记：远景，然后添加待办：画海鸥"
        ] {
            XCTAssertNil(parse(text), text)
        }
    }
}
