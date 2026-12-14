import XCTest
@testable import GameMate

final class StockTrendTests: XCTestCase {

    /// 新浪返回的是 jsonp，外面包着一层 var _t=(...)
    func testParsesClosesFromJSONP() {
        let text = """
        /*<script>location.href='//sina.com';</script>*/
        var _t=([{"day":"2026-11-27 14:25:00","open":"1474.480","close":"1475.920"},{"day":"2026-11-27 14:30:00","close":"1477.880"}]);
        """

        XCTAssertEqual(StockService.parseTrend(text), [1475.92, 1477.88])
    }

    func testSkipsRowsWithoutClose() {
        let text = "var _t=([{\"day\":\"x\"},{\"close\":\"12.5\"}]);"

        XCTAssertEqual(StockService.parseTrend(text), [12.5])
    }

    /// 拿不到数据就返回空数组，卡片自然不画线，不影响报价
    func testGarbageReturnsEmpty() {
        XCTAssertEqual(StockService.parseTrend("not json"), [])
        XCTAssertEqual(StockService.parseTrend(""), [])
    }
}
