import SwiftUI
import UIKit
import WebKit

/// 全屏阅读离线报告：原生 `WKWebView` 加载单文件 HTML，
/// 点外部引用链接交给系统打开（绝不在 WebView 里跑偏），
/// 顶栏可以导出 PDF / 分享 HTML。
struct DeepTaskReportReaderView: View {
    let record: DeepTaskRecord
    let payload: DeepTaskReportPayload

    @Environment(DeepTaskCenter.self) private var center
    @Environment(\.dismiss) private var dismiss

    @State private var html = ""
    @State private var isRendering = true
    @State private var isExporting = false
    @State private var shareItems: [Any] = []
    @State private var isSharing = false
    @State private var note: String?

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()

                if html.isEmpty {
                    VStack(spacing: Space.s) {
                        ProgressView()
                        Text("正在准备报告…")
                            .font(.gmMeta)
                            .foregroundStyle(Theme.secondaryText)
                    }
                } else {
                    DeepTaskReportWebView(
                        html: html,
                        onFinish: { isRendering = false },
                        onOpenExternal: { url in
                            UIApplication.shared.open(url)
                        }
                    )
                    .ignoresSafeArea(edges: .bottom)

                    if isRendering {
                        VStack(spacing: Space.s) {
                            ProgressView()
                            Text("排版中…")
                                .font(.gmMeta)
                                .foregroundStyle(Theme.secondaryText)
                        }
                        .padding(Space.l)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
            }
            .navigationTitle(payload.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                        .font(.gmControl.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: Space.xs) {
                        Button {
                            exportPDF()
                        } label: {
                            if isExporting {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "doc.richtext")
                                    .font(.gmIcon(16, weight: .semibold))
                            }
                        }
                        .frame(width: 44, height: 44)
                        .disabled(isExporting)
                        .accessibilityLabel("导出 PDF")

                        Button {
                            shareHTML()
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .font(.gmIcon(16, weight: .semibold))
                        }
                        .frame(width: 44, height: 44)
                        .accessibilityLabel("分享 HTML")
                    }
                    .foregroundStyle(Theme.accentText)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let note {
                    Text(note)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.secondaryText)
                        .frame(maxWidth: .infinity)
                        .padding(Space.s)
                        .background(.ultraThinMaterial)
                }
            }
            .sheet(isPresented: $isSharing) {
                ActivityShareView(items: shareItems) {
                    isSharing = false
                }
            }
            .task {
                guard html.isEmpty else { return }
                html = center.reportHTML(for: record) ?? DeepTaskHTMLBuilder.build(record: record)
            }
        }
    }

    // MARK: - 导出

    private var context: DeepTaskHTMLContext {
        DeepTaskHTMLContext(
            goal: record.goal,
            stepCount: record.totalSteps,
            doneCount: record.doneCount,
            degradedCount: record.degradedCount,
            sourceCount: payload.validSources.count,
            userGuidance: record.userGuidance,
            generatedAt: payload.generatedAt
        )
    }

    private func shareHTML() {
        guard !html.isEmpty else {
            note = "报告还没准备好"
            return
        }
        guard let url = DeepTaskReportExporter.htmlFileURL(
            html: html,
            title: payload.title,
            date: payload.generatedAt
        ) else {
            note = "HTML 写盘失败，再试一次"
            return
        }
        Haptics.success()
        shareItems = [url]
        isSharing = true
    }

    private func exportPDF() {
        guard !isExporting, !html.isEmpty else { return }
        isExporting = true
        note = nil

        Task { @MainActor in
            defer { isExporting = false }
            guard let data = await DeepTaskReportExporter.pdfData(
                html: html,
                payload: payload,
                context: context
            ) else {
                note = "PDF 没生成出来，可以先用「分享 HTML」"
                return
            }
            guard let url = DeepTaskReportExporter.pdfFileURL(
                data: data,
                title: payload.title,
                date: payload.generatedAt
            ) else {
                note = "PDF 写盘失败，再试一次"
                return
            }
            Haptics.success()
            shareItems = [url]
            isSharing = true
        }
    }
}

/// 极薄的 WKWebView 包装：只加载离线 HTML，禁止外部导航，
/// 外链一律回调给系统浏览器。
struct DeepTaskReportWebView: UIViewRepresentable {
    let html: String
    let onFinish: () -> Void
    let onOpenExternal: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish, onOpenExternal: onOpenExternal, initialHTML: html)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // 报告是纯静态 HTML：脚本直接关掉，减少攻击面
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.loadHTMLString(html, baseURL: nil)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onOpenExternal = onOpenExternal
        guard context.coordinator.loadedHTML != html else { return }
        context.coordinator.loadedHTML = html
        webView.loadHTMLString(html, baseURL: nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var onFinish: () -> Void
        var onOpenExternal: (URL) -> Void
        var loadedHTML: String?

        init(onFinish: @escaping () -> Void, onOpenExternal: @escaping (URL) -> Void, initialHTML: String) {
            self.onFinish = onFinish
            self.onOpenExternal = onOpenExternal
            self.loadedHTML = initialHTML
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            onFinish()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            onFinish()
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            onFinish()
        }

        /// 外部引用链接调用系统打开；其余（初始 about:blank）放行
        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }
            let scheme = url.scheme?.lowercased() ?? ""

            if scheme == "http" || scheme == "https" {
                if navigationAction.navigationType == .linkActivated {
                    onOpenExternal(url)
                    decisionHandler(.cancel)
                    return
                }
                decisionHandler(.allow)
                return
            }

            if scheme == "about" || scheme == "file" || scheme == "data" || scheme.isEmpty {
                decisionHandler(.allow)
                return
            }

            // 别的 scheme（tel/mailto/gamemate://）也交给系统
            onOpenExternal(url)
            decisionHandler(.cancel)
        }
    }
}