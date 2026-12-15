import XCTest
import UIKit
@testable import GameMate

/// 板块二：长回答产物导出（Markdown 内容格式、来源直链、PDF / 长图落盘）。
final class AnswerExporterTests: XCTestCase {

    private func document(
        question: String = "帮我看下这个仓库值不值得用",
        answer: String = "结论：值得。\n\n1. 维护活跃\n2. 文档完整",
        sources: [ChatSourceLink] = []
    ) -> AnswerExportDocument {
        AnswerExportDocument(
            question: question,
            answer: answer,
            sources: sources,
            date: Date(timeIntervalSince1970: 760_000_000)
        )
    }

    // MARK: - Markdown

    func testMarkdownCarriesTitleQuestionAnswerAndSignature() {
        let md = AnswerExporter.markdown(document())

        XCTAssertTrue(md.hasPrefix("# "))
        XCTAssertTrue(md.contains("> 帮我看下这个仓库值不值得用"))
        XCTAssertTrue(md.contains("结论：值得。"))
        XCTAssertTrue(md.contains("1. 维护活跃"))
        XCTAssertTrue(md.contains("鲸"))
        // 时间是中文 + 24 小时制
        XCTAssertTrue(md.contains(Format.zhDateTime(Date(timeIntervalSince1970: 760_000_000))))
    }

    func testMarkdownListsSourcesWithRealLinks() {
        let sources = [
            ChatSourceLink(title: "Swift 官方文档", url: "https://swift.org/documentation"),
            ChatSourceLink(title: "GitHub", url: "https://github.com/apple/swift")
        ]
        let md = AnswerExporter.markdown(document(sources: sources))

        XCTAssertTrue(md.contains("## 来源"))
        XCTAssertTrue(md.contains("- [Swift 官方文档](https://swift.org/documentation) — swift.org"))
        XCTAssertTrue(md.contains("- [GitHub](https://github.com/apple/swift) — github.com"))
    }

    func testSourceListDeduplicatesAndSkipsNonHTTP() {
        let sources = [
            ChatSourceLink(title: "同一个", url: "https://example.com/a"),
            ChatSourceLink(title: "重复的", url: "https://example.com/a"),
            ChatSourceLink(title: "没有链接", url: ""),
            ChatSourceLink(title: "本地文件", url: "file:///tmp/a.md")
        ]
        let lines = AnswerExporter.sourceList(sources)

        // 重复链接只留一条；没有可点直链的条目退化成纯标题
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines.first, "- [同一个](https://example.com/a) — example.com")
        XCTAssertEqual(lines[1], "- 没有链接")
        XCTAssertEqual(lines.last, "- 本地文件")
    }

    func testPlainSourceLinesUseTwoLineFormat() {
        let sources = [ChatSourceLink(title: "标题", url: "https://example.com/x")]
        let lines = AnswerExporter.plainSourceLines(sources)

        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines.first, "标题 — example.com\nhttps://example.com/x")
    }

    func testEmptyDocumentStillProducesValidMarkdown() {
        let md = AnswerExporter.markdown(AnswerExportDocument(question: "", answer: "只有正文"))
        XCTAssertTrue(md.contains("只有正文"))
        XCTAssertFalse(md.contains("## 来源"))
    }

    // MARK: - 文件名与落盘

    func testFileBaseNameHasNoPathSeparators() {
        let name = AnswerExporter.fileBaseName(document(question: "a/b:c|d 的问题"))
        XCTAssertFalse(name.contains("/"))
        XCTAssertFalse(name.contains(":"))
        XCTAssertFalse(name.contains("|"))
        XCTAssertTrue(name.hasPrefix("鲸-"))
    }

    func testMarkdownFileIsWrittenAsUTF8() throws {
        let url = try XCTUnwrap(AnswerExporter.markdownFileURL(for: document()))
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertEqual(url.pathExtension, "md")
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("结论：值得。"))
    }

    // MARK: - PDF

    func testPDFDataIsARealPDF() {
        let data = AnswerExporter.pdfData(document())

        XCTAssertGreaterThan(data.count, 200)
        XCTAssertEqual(String(data: data.prefix(5), encoding: .utf8), "%PDF-")
    }

    func testLongAnswerProducesMultiPagePDF() {
        let longBody = (0..<400).map { "第 \($0) 行正文，用来把内容撑到好几页。" }.joined(separator: "\n")
        let short = AnswerExporter.pdfData(document(answer: "短"))
        let long = AnswerExporter.pdfData(document(answer: longBody))

        XCTAssertGreaterThan(long.count, short.count)
    }

    func testPDFFileURLIsWritten() throws {
        let url = try XCTUnwrap(AnswerExporter.pdfFileURL(for: document()))
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertEqual(url.pathExtension, "pdf")
        let data = try Data(contentsOf: url)
        XCTAssertEqual(String(data: data.prefix(5), encoding: .utf8), "%PDF-")
    }

    // MARK: - 长图

    func testPNGFileURLIsWrittenForRenderedImage() throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40))
        let image = renderer.image { context in
            UIColor.systemGreen.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        let url = try XCTUnwrap(AnswerExporter.pngFileURL(for: image, document: document()))
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertEqual(url.pathExtension, "png")
        XCTAssertNotNil(UIImage(contentsOfFile: url.path))
    }

    func testDocumentTitleFallsBackWhenQuestionIsEmpty() {
        let doc = AnswerExportDocument(question: "   ", answer: "正文")
        XCTAssertEqual(doc.title, "鲸的回答")
        XCTAssertFalse(doc.isEmpty)
    }
}