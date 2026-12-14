// 导出分工（两套并存，不合并）：
// - 本文件 `AnswerExporter`：聊天里的单条 AI 回答，导出长图 / Markdown / A4 PDF。
// - `DeepTaskReportExporter`：深度任务报告，导出 HTML / PDF；PDF 失败时复用本文件的 A4 分页。
import Foundation
import UIKit
import SwiftUI
import CoreText

/// 一条 AI 回复的可导出文档。
///
/// 三种导出（长图 / Markdown / PDF）共用这一份结构，
/// 所以「提问标题 + 完整回复 + 来源直链 + 时间与落款」在三种格式里永远一致。
struct AnswerExportDocument: Equatable {
    /// 这条回答对应的提问（同一轮里上一条 user 消息）
    var question: String
    /// 完整回复正文，一字不删
    var answer: String
    /// 这一轮查证到的可点击来源
    var sources: [ChatSourceLink]
    /// 回答时间
    var date: Date

    init(question: String, answer: String, sources: [ChatSourceLink] = [], date: Date = Date()) {
        self.question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        self.answer = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sources = sources
        self.date = date
    }

    /// 分享 / 存盘用的标题：提问的第一句，太长就截断
    var title: String {
        let firstLine = question
            .components(separatedBy: .newlines)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }?
            .trimmingCharacters(in: .whitespaces) ?? ""
        if firstLine.isEmpty { return "鲸的回答" }
        return firstLine.count > 24 ? String(firstLine.prefix(24)) + "…" : firstLine
    }

    var isEmpty: Bool { answer.isEmpty }
}

/// 长回答的产物导出：Markdown / PDF 走纯函数，长图交给 SwiftUI `ImageRenderer`（按需渲染）。
enum AnswerExporter {
    /// 落款统一用「鲸」
    static let signature = "鲸"

    // MARK: - Markdown

    /// 干净的 UTF-8 Markdown：标题、提问、完整回复、来源直链、底部时间与落款
    static func markdown(_ document: AnswerExportDocument) -> String {
        var lines: [String] = []
        lines.append("# " + document.title)
        lines.append("")

        if !document.question.isEmpty {
            lines.append("> " + document.question.replacingOccurrences(of: "\n", with: "\n> "))
            lines.append("")
        }

        lines.append(document.answer)
        lines.append("")

        let sources = sourceList(document.sources)
        if !sources.isEmpty {
            lines.append("## 来源")
            lines.append("")
            lines.append(contentsOf: sources)
            lines.append("")
        }

        lines.append("---")
        lines.append("")
        lines.append(Format.zhDateTime(document.date) + " · " + signature)
        lines.append("")
        return lines.joined(separator: "\n")
    }

    /// 来源列表：`- [标题](链接) — 域名`；没有链接的条目只留标题，绝不编链接
    static func sourceList(_ sources: [ChatSourceLink]) -> [String] {
        var seen = Set<String>()
        var lines: [String] = []
        for source in sources {
            let title = source.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let raw = source.url.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = raw.isEmpty ? title : raw
            guard !key.isEmpty, !seen.contains(key) else { continue }
            seen.insert(key)

            if let link = source.link {
                var line = "- [" + (title.isEmpty ? source.domain : title) + "](" + link.absoluteString + ")"
                if !source.domain.isEmpty {
                    line += " — " + source.domain
                }
                lines.append(line)
            } else if !title.isEmpty {
                lines.append("- " + title)
            }
        }
        return lines
    }

    // MARK: - 文件名 / 落盘

    /// 长图里读起来干净的来源行：第一行「标题 — 域名」，第二行链接本身。
    /// 纯文本排版，不塞 Markdown 记号。
    static func plainSourceLines(_ sources: [ChatSourceLink]) -> [String] {
        var seen = Set<String>()
        var lines: [String] = []
        for source in sources {
            let title = source.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let raw = source.url.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = raw.isEmpty ? title : raw
            guard !key.isEmpty, !seen.contains(key) else { continue }
            seen.insert(key)

            let name = title.isEmpty ? (source.domain.isEmpty ? raw : source.domain) : title
            if let link = source.link {
                let head = source.domain.isEmpty ? name : name + " — " + source.domain
                lines.append(head + "\n" + link.absoluteString)
            } else if !name.isEmpty {
                lines.append(name)
            }
        }
        return lines
    }

    /// 文件主名：`鲸-提问标题-20260102-2130`，不含路径分隔符与冒号
    static func fileBaseName(_ document: AnswerExportDocument) -> String {
        let stamp = fileNameDateFormatter.string(from: document.date)
        var base = "鲸-" + document.title + "-" + stamp
        base = base.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "|", with: "-")
        return base.count > 80 ? String(base.prefix(80)) : base
    }

    /// 写到临时目录并返回文件 URL；失败返回 nil，界面据此给一句实话
    static func writeToTemporaryFile(_ data: Data, fileName: String) -> URL? {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("answer_exports", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(fileName)
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// Markdown 落盘
    static func markdownFileURL(for document: AnswerExportDocument) -> URL? {
        let text = markdown(document)
        guard let data = text.data(using: .utf8) else { return nil }
        return writeToTemporaryFile(data, fileName: fileBaseName(document) + ".md")
    }

    /// PDF 落盘
    static func pdfFileURL(for document: AnswerExportDocument) -> URL? {
        writeToTemporaryFile(pdfData(document), fileName: fileBaseName(document) + ".pdf")
    }

    /// 长图落盘（PNG）
    static func pngFileURL(for image: UIImage, document: AnswerExportDocument) -> URL? {
        guard let data = image.pngData() else { return nil }
        return writeToTemporaryFile(data, fileName: fileBaseName(document) + ".png")
    }

    // MARK: - PDF

    /// A4、分页输出：提问标题在首页顶部，正文按页顺延，每页底部有页码
    static func pdfData(
        _ document: AnswerExportDocument,
        pageSize: CGSize = CGSize(width: 595, height: 842)
    ) -> Data {
        let bounds = CGRect(origin: .zero, size: pageSize)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        let attributed = pdfAttributedString(document)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)

        let margin: CGFloat = 44
        let footerHeight: CGFloat = 26
        let textRect = CGRect(
            x: margin,
            y: margin,
            width: pageSize.width - margin * 2,
            height: pageSize.height - margin * 2 - footerHeight
        )

        // 先分页拿到每一页的行范围，页脚才知道「第几页 / 共几页」
        let pages = pageRanges(framesetter: framesetter, rect: textRect, length: attributed.length)

        return renderer.pdfData { context in
            for (index, range) in pages.enumerated() {
                context.beginPage()
                drawAccentBar(in: context.cgContext, bounds: bounds)

                let frame = CTFramesetterCreateFrame(framesetter, range, CGPath(rect: textRect, transform: nil), nil)
                let cgContext = context.cgContext
                cgContext.saveGState()
                cgContext.textMatrix = .identity
                cgContext.translateBy(x: 0, y: pageSize.height)
                cgContext.scaleBy(x: 1, y: -1)
                CTFrameDraw(frame, cgContext)
                cgContext.restoreGState()

                drawFooter(
                    in: cgContext,
                    bounds: bounds,
                    page: index + 1,
                    total: pages.count,
                    document: document
                )
            }
        }
    }

    /// 按行范围把整段正文切成一页页；一页一个字都放不下时立刻收尾，绝不进死循环
    private static func pageRanges(
        framesetter: CTFramesetter,
        rect: CGRect,
        length: Int
    ) -> [CFRange] {
        guard length > 0 else { return [CFRange(location: 0, length: 0)] }

        var result: [CFRange] = []
        var location = 0
        let path = CGPath(rect: rect, transform: nil)

        while location < length {
            let frame = CTFramesetterCreateFrame(
                framesetter,
                CFRange(location: location, length: 0),
                path,
                nil
            )
            let visible = CTFrameGetVisibleStringRange(frame)
            if visible.length <= 0 {
                // 放不下（字号异常 / 单字符超宽）：剩下的内容留在最后一页，别丢
                result.append(CFRange(location: location, length: length - location))
                break
            }
            result.append(CFRange(location: location, length: visible.length))
            location += visible.length
            // 安全阀：理论上走不到，走到这里说明分页逻辑坏了，直接收
            if result.count > 400 { break }
        }
        return result.isEmpty ? [CFRange(location: 0, length: 0)] : result
    }

    /// PDF 用的正文：标题 + 提问 + 完整回复 + 来源 + 落款
    static func pdfAttributedString(_ document: AnswerExportDocument) -> NSAttributedString {
        let output = NSMutableAttributedString()

        let titleStyle = NSMutableParagraphStyle()
        titleStyle.paragraphSpacing = 10
        titleStyle.lineSpacing = 2
        output.append(NSAttributedString(
            string: document.title + "\n",
            attributes: [
                .font: UIFont.systemFont(ofSize: 20, weight: .bold),
                .foregroundColor: UIColor(Theme.textPrimary),
                .paragraphStyle: titleStyle
            ]
        ))

        if !document.question.isEmpty {
            let quoteStyle = NSMutableParagraphStyle()
            quoteStyle.paragraphSpacing = 12
            quoteStyle.headIndent = 12
            quoteStyle.firstLineHeadIndent = 12
            quoteStyle.lineSpacing = 2
            output.append(NSAttributedString(
                string: document.question + "\n",
                attributes: [
                    .font: UIFont.systemFont(ofSize: 12),
                    .foregroundColor: UIColor(Theme.secondaryText),
                    .paragraphStyle: quoteStyle
                ]
            ))
        }

        let bodyStyle = NSMutableParagraphStyle()
        bodyStyle.lineSpacing = 4
        bodyStyle.paragraphSpacing = 8
        output.append(NSAttributedString(
            string: document.answer + "\n",
            attributes: [
                .font: UIFont.systemFont(ofSize: 12.5),
                .foregroundColor: UIColor(Theme.textPrimary),
                .paragraphStyle: bodyStyle
            ]
        ))

        let sources = sourceList(document.sources)
        if !sources.isEmpty {
            let sourceStyle = NSMutableParagraphStyle()
            sourceStyle.lineSpacing = 3
            sourceStyle.paragraphSpacing = 4
            output.append(NSAttributedString(
                string: "\n来源\n" + sources.joined(separator: "\n") + "\n",
                attributes: [
                    .font: UIFont.systemFont(ofSize: 11),
                    .foregroundColor: UIColor(Theme.secondaryText),
                    .paragraphStyle: sourceStyle
                ]
            ))
        }

        return output
    }

    // MARK: - 内部绘制

    private static func drawAccentBar(in cgContext: CGContext, bounds: CGRect) {
        cgContext.saveGState()
        cgContext.setFillColor(UIColor(Theme.accent).cgColor)
        cgContext.fill(CGRect(x: 0, y: 0, width: bounds.width, height: 6))
        cgContext.restoreGState()
    }

    /// 页脚：时间 · 鲸 · 第 N/M 页。
    /// `UIGraphicsPDFRenderer` 的上下文已经带着 UIKit 的翻转坐标系，
    /// 所以这里直接用 `NSString.draw`，不再自己改 CTM。
    private static func drawFooter(
        in cgContext: CGContext,
        bounds: CGRect,
        page: Int,
        total: Int,
        document: AnswerExportDocument
    ) {
        let text = Format.zhDateTime(document.date)
            + " · "
            + signature
            + " · 第 \(page)/\(total) 页"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 9),
            .foregroundColor: UIColor(Theme.tertiaryText)
        ]
        let size = (text as NSString).size(withAttributes: attributes)
        let origin = CGPoint(
            x: (bounds.width - size.width) / 2,
            y: bounds.height - size.height - 14
        )

        cgContext.saveGState()
        (text as NSString).draw(at: origin, withAttributes: attributes)
        cgContext.restoreGState()
    }

    private static let fileNameDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return formatter
    }()
}