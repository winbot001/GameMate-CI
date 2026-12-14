// 导出分工（两套并存，不合并）：
// - 本文件 `DeepTaskReportExporter`：深度任务报告，导出 HTML / PDF；
//   PDF 优先用 WKWebView，失败时复用 `AnswerExporter` 的 A4 分页兜底。
// - `AnswerExporter`：聊天里的单条 AI 回答，导出长图 / Markdown / A4 PDF。
import Foundation
import UIKit
import WebKit

/// 报告导出：HTML 分享 / 高清 PDF。
///
/// PDF 优先走原生 `WKWebView.createPDF(configuration:)`（渲染的就是阅读页那份 HTML，
/// SVG 图表与表格一比一还原）；WKWebView 不可用或返回空时，兜底用
/// `UIGraphicsPDFRenderer`（复用 `AnswerExporter` 的 A4 分页）把同一份内容排成 PDF，
/// 保证任何情况下「导出 PDF」都有产物。
@MainActor
enum DeepTaskReportExporter {
    // MARK: - 文件

    static func htmlFileURL(html: String, title: String, date: Date = Date()) -> URL? {
        guard let data = html.data(using: .utf8) else { return nil }
        return writeTemporaryFile(data, fileName: fileBaseName(title: title, date: date) + ".html")
    }

    static func pdfFileURL(data: Data, title: String, date: Date = Date()) -> URL? {
        writeTemporaryFile(data, fileName: fileBaseName(title: title, date: date) + ".pdf")
    }

    static func writeTemporaryFile(_ data: Data, fileName: String) -> URL? {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("deep_task_exports", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(fileName)
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            AppLog.error("深度任务导出写盘失败：\(error.localizedDescription)")
            return nil
        }
    }

    /// `鲸-深度任务-标题-20261217-2130`
    static func fileBaseName(title: String, date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyyMMdd-HHmm"
        let stamp = formatter.string(from: date)

        let cleaned = title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "|", with: "-")
            .replacingOccurrences(of: "\n", with: " ")
        let clipped = cleaned.count > 40 ? String(cleaned.prefix(40)) : cleaned
        return "鲸-深度任务-" + (clipped.isEmpty ? "报告" : clipped) + "-" + stamp
    }

    // MARK: - PDF

    static func pdfData(
        html: String,
        payload: DeepTaskReportPayload,
        context: DeepTaskHTMLContext
    ) async -> Data? {
        if let data = await DeepTaskPDFWebLoader.render(html: html), data.count > 0 {
            return data
        }
        return fallbackPDF(payload: payload, context: context)
    }

    /// 兜底：`AnswerExporter` 内部就是 `UIGraphicsPDFRenderer`，A4 分页、中文断行、页码都现成
    static func fallbackPDF(payload: DeepTaskReportPayload, context: DeepTaskHTMLContext) -> Data? {
        let document = AnswerExportDocument(
            question: context.goal,
            answer: plainText(payload: payload, context: context),
            sources: payload.validSources,
            date: payload.generatedAt
        )
        let data = AnswerExporter.pdfData(document)
        return data.isEmpty ? nil : data
    }

    /// 兜底 PDF 用的纯文本：不带 Markdown 记号，排版干净
    static func plainText(payload: DeepTaskReportPayload, context: DeepTaskHTMLContext) -> String {
        var lines: [String] = []
        lines.append(payload.title.isEmpty ? "深度任务报告" : payload.title)
        lines.append("")
        lines.append("目标：" + context.goal)
        lines.append("生成时间：" + Format.zhDateTimeWithYear(context.generatedAt))
        lines.append("进度：\(context.doneCount)/\(context.stepCount) 步完成" +
            (context.degradedCount > 0 ? "，\(context.degradedCount) 步降级" : ""))
        lines.append("")

        let summary = payload.executiveSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !summary.isEmpty {
            lines.append("执行摘要")
            lines.append(summary)
            lines.append("")
        }

        if !payload.comparisonHeaders.isEmpty, !payload.comparisonRows.isEmpty {
            lines.append("参数对比")
            lines.append(payload.comparisonHeaders.joined(separator: "    "))
            for row in payload.comparisonRows {
                let padded = DeepTaskReportPayload.paddedRow(row, headerCount: payload.comparisonHeaders.count)
                lines.append(padded.joined(separator: "    "))
            }
            lines.append("")
        }

        for series in payload.drawableSeries {
            lines.append(series.title + (series.unit.isEmpty ? "" : "（\(series.unit)）"))
            for bar in series.bars {
                var line = "· " + bar.label + "：" + DeepTaskHTMLBuilder.valueLabel(bar.value, unit: series.unit)
                if !bar.note.isEmpty { line += "（" + bar.note + "）" }
                lines.append(line)
            }
            lines.append("")
        }

        for section in payload.sections {
            lines.append(section.heading)
            for bullet in section.bullets {
                lines.append("· " + bullet)
            }
            lines.append("")
        }

        if !context.userGuidance.isEmpty {
            lines.append("执行中补充的指令")
            for item in context.userGuidance { lines.append("· " + item) }
            lines.append("")
        }

        if !payload.dataGaps.isEmpty {
            lines.append("数据缺口")
            for gap in payload.dataGaps { lines.append("· " + gap) }
            lines.append("")
        }

        if !payload.actionItems.isEmpty {
            lines.append("行动清单")
            for (index, item) in payload.actionItems.enumerated() {
                lines.append("\(index + 1). " + item)
            }
            lines.append("")
        }

        let sources = payload.validSources
        if !sources.isEmpty {
            lines.append("来源")
            for source in sources {
                guard let link = source.link else { continue }
                let title = source.title.isEmpty ? source.domain : source.title
                lines.append("· " + title + "  " + link.absoluteString)
            }
        }

        return lines.joined(separator: "\n")
    }
}

/// 离屏 WKWebView 渲染 HTML → PDF。加载最多等 8 秒，等不到就直接交回 nil 走兜底。
///
/// 这里刻意**不加** `@MainActor`：`WKNavigationDelegate` 的回调是系统线程调进来的，
/// 与主线程隔离的类做协议实现会在并发检查里打架。改成锁保护 continuation：
/// 谁先到（加载完成 / 失败 / 超时）都只 resume 一次。
private final class DeepTaskPDFWebLoader: NSObject, WKNavigationDelegate {
    private let lock = NSLock()
    private var loadContinuation: CheckedContinuation<Void, Never>?
    private var didResumeLoad = false
    private var webView: WKWebView?

    @MainActor
    static func render(html: String) async -> Data? {
        let loader = DeepTaskPDFWebLoader()
        return await loader.run(html: html)
    }

    @MainActor
    private func run(html: String) async -> Data? {
        let paper = CGSize(width: 794, height: 1123)
        let configuration = WKWebViewConfiguration()
        let webView = WKWebView(frame: CGRect(origin: .zero, size: paper), configuration: configuration)
        webView.navigationDelegate = self
        webView.isOpaque = false
        self.webView = webView

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            store(continuation)
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                self?.finishLoad()
            }
            webView.loadHTMLString(html, baseURL: nil)
        }

        // 等一次排版稳定，避免 createPDF 抓到还没画完的 SVG
        try? await Task.sleep(nanoseconds: 250_000_000)

        return await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            let pdfConfiguration = WKPDFConfiguration()
            webView.createPDF(configuration: pdfConfiguration) { result in
                switch result {
                case .success(let data):
                    continuation.resume(returning: data)
                case .failure:
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func store(_ continuation: CheckedContinuation<Void, Never>) {
        lock.lock()
        loadContinuation = continuation
        didResumeLoad = false
        lock.unlock()
    }

    private func finishLoad() {
        lock.lock()
        let continuation = didResumeLoad ? nil : loadContinuation
        didResumeLoad = true
        loadContinuation = nil
        lock.unlock()
        continuation?.resume()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishLoad()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finishLoad()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finishLoad()
    }
}