import XCTest
@testable import GameMate

final class AssistantTraceTests: XCTestCase {

    func testEmptyIsNil() {
        XCTAssertNil(AssistantTrace.line([], placeName: nil, sourceCount: 0))
    }

    func testLabelsJoinInOrder() {
        let line = AssistantTrace.line(
            [.label("查了天气"), .label("看了行情"), .label("记了待办")],
            placeName: nil,
            sourceCount: 0
        )

        XCTAssertEqual(line, "查了天气 · 看了行情 · 记了待办")
    }

    /// 有地点名就说地点名，没有就说得含糊一点，不编
    func testPlaceUsesNameWhenKnown() {
        XCTAssertEqual(
            AssistantTrace.line([.place], placeName: "星巴克（网商路店）", sourceCount: 0),
            "定位到「星巴克（网商路店）」"
        )
        XCTAssertEqual(AssistantTrace.line([.place], placeName: nil, sourceCount: 0), "定了位")
    }

    func testSearchUsesSourceCount() {
        XCTAssertEqual(AssistantTrace.line([.search], placeName: nil, sourceCount: 3), "搜索了 3 个来源")
        XCTAssertEqual(AssistantTrace.line([.search], placeName: nil, sourceCount: 0), "联网搜了")
    }

    func testDuplicatesCollapse() {
        XCTAssertEqual(
            AssistantTrace.line([.label("查了天气"), .label("查了天气")], placeName: nil, sourceCount: 0),
            "查了天气"
        )
        XCTAssertEqual(
            AssistantTrace.line([.search, .search], placeName: nil, sourceCount: 2),
            "搜索了 2 个来源"
        )
    }

    /// 一轮里干太多事时只留前三段，剩下的说清还有几项
    func testLongTurnsAreCapped() {
        let line = AssistantTrace.line(
            [.label("查了天气"), .label("看了行情"), .label("记了待办"), .label("写了日记"), .label("调了音乐")],
            placeName: nil,
            sourceCount: 0
        )

        XCTAssertEqual(line, "查了天气 · 看了行情 · 记了待办 · 还有 2 项")
    }
}
