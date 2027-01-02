import SwiftUI
import UIKit

/// 长回答的导出面板：苔原绿长图 / Markdown / PDF。
///
/// 长图**只在用户点下去的那一刻**才用 `ImageRenderer` 渲染一次，
/// 绝不在 `body` 里自动渲染——长回答渲染一张 2x 长图很贵，进页面就渲染会直接拖慢滚动。
struct AnswerExportSheet: View {
    let document: AnswerExportDocument

    @Environment(\.dismiss) private var dismiss
    @State private var isWorking = false
    @State private var status: String?
    @State private var shareItems: [Any] = []
    @State private var isSharing = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Space.m) {
                    previewCard

                    optionButton(
                        title: "导出苔原绿长图",
                        detail: "提问 + 完整回答 + 时间与落款，一张竖长图",
                        icon: "photo.on.rectangle.angled"
                    ) {
                        exportImage()
                    }

                    optionButton(
                        title: "导出 Markdown（.md）",
                        detail: "干净的 UTF-8 文本，附来源直链列表",
                        icon: "doc.plaintext"
                    ) {
                        exportMarkdown()
                    }

                    optionButton(
                        title: "导出 PDF（.pdf）",
                        detail: "A4 分页，适合存档与打印",
                        icon: "doc.richtext"
                    ) {
                        exportPDF()
                    }

                    if let status {
                        Text(status)
                            .font(.gmMeta)
                            .foregroundStyle(Theme.warning)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Space.xs)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if isWorking {
                        HStack(spacing: Space.s) {
                            ProgressView().controlSize(.small)
                            Text("正在生成…")
                                .font(.gmMeta)
                                .foregroundStyle(Theme.secondaryText)
                            Spacer(minLength: 0)
                        }
                        .padding(.top, Space.xs)
                    }
                }
                .padding(Space.l)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("导出这条回答")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                        .font(.gmControl)
                }
            }
            .sheet(isPresented: $isSharing) {
                ActivityShareView(items: shareItems) {
                    isSharing = false
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    // MARK: - 预览

    private var previewCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(document.title)
                .font(.gmCardTitle)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            Text(document.answer)
                .font(.gmMeta)
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(3)
                .multilineTextAlignment(.leading)

            HStack(spacing: Space.xs) {
                Text(Format.zhDateTime(document.date))
                    .font(.gmMicroBadge)
                    .foregroundStyle(Theme.tertiaryText)

                if !document.sources.isEmpty {
                    Text("· \(document.sources.count) 个来源")
                        .font(.gmMicroBadge)
                        .foregroundStyle(Theme.tertiaryText)
                }

                Spacer(minLength: 0)
            }
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    // MARK: - 选项

    private func optionButton(
        title: String,
        detail: String,
        icon: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: Space.m) {
                Image(systemName: icon)
                    .font(.gmIcon(17, weight: .semibold))
                    .foregroundStyle(Theme.accentText)
                    .frame(width: 30, height: 30)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.gmControl)
                        .foregroundStyle(Theme.textPrimary)
                    Text(detail)
                        .font(.gmMeta)
                        .foregroundStyle(Theme.secondaryText)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.gmIcon(11, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryText)
            }
            .padding(.horizontal, Space.m)
            // 热区 ≥ 44pt
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background {
                Color.clear.softControl(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isWorking)
        .accessibilityLabel(title)
    }

    // MARK: - 三种导出

    private func exportImage() {
        guard !isWorking else { return }
        isWorking = true
        status = nil

        // 只在点击时渲染一次；离屏渲染按 2x 出图，长图放大也清晰
        let renderer = ImageRenderer(content: AnswerExportLongImage(document: document))
        renderer.scale = 2
        renderer.isOpaque = true

        let image = renderer.uiImage
        isWorking = false

        guard let image else {
            status = "长图没渲染出来，可以先导出 Markdown 或 PDF。"
            return
        }
        Haptics.success()
        shareItems = [image]
        isSharing = true
    }

    private func exportMarkdown() {
        guard !isWorking else { return }
        isWorking = true
        status = nil
        defer { isWorking = false }

        guard let url = AnswerExporter.markdownFileURL(for: document) else {
            status = "Markdown 写盘失败，再试一次。"
            return
        }
        Haptics.success()
        shareItems = [url]
        isSharing = true
    }

    private func exportPDF() {
        guard !isWorking else { return }
        isWorking = true
        status = nil
        defer { isWorking = false }

        guard let url = AnswerExporter.pdfFileURL(for: document) else {
            status = "PDF 写盘失败，再试一次。"
            return
        }
        Haptics.success()
        shareItems = [url]
        isSharing = true
    }
}

/// 苔原绿排版长图。宽度固定 720（2x 后 1440），高度随内容自然增长。
///
/// 这张图只在 `AnswerExportSheet` 的按钮里被 `ImageRenderer` 用一次，
/// 不是常驻视图，所以这里的排版可以尽情做重（阴影、留白、卡片）。
struct AnswerExportLongImage: View {
    let document: AnswerExportDocument
    /// 固定画布宽度，保证不同回复导出的图一样宽
    var width: CGFloat = 720

    private var palette: Tundra.Palette { Tundra.light }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            VStack(alignment: .leading, spacing: 18) {
                if !document.question.isEmpty {
                    questionCard
                }

                answerBody

                if !document.sources.isEmpty {
                    sourcesCard
                }
            }
            .padding(.horizontal, 44)
            .padding(.top, 32)

            Spacer(minLength: 24)

            footer
                .padding(.horizontal, 44)
                .padding(.bottom, 36)
                .padding(.top, 18)
        }
        .frame(width: width, alignment: .leading)
        .background(palette.bg)
    }

    // MARK: - 段落

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(palette.accentSoft)
                        .frame(width: 40, height: 40)
                    Image(systemName: "waveform")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(palette.accentText)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("鲸")
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .foregroundStyle(palette.textPrimary)
                    Text(document.title)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 44)
        .padding(.top, 44)
        .padding(.bottom, 26)
        .frame(width: width, alignment: .leading)
        .background(
            LinearGradient(
                colors: [palette.accentSoft, palette.bg],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private var questionCard: some View {
        HStack(alignment: .top, spacing: 10) {
            Rectangle()
                .fill(palette.accent)
                .frame(width: 3)
                .clipShape(Capsule())

            Text(document.question)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(palette.textPrimary)
                .lineSpacing(4)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: width - 88, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(palette.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(palette.glassBorder, lineWidth: 0.5)
                )
        )
    }

    private var answerBody: some View {
        Text(answerAttributed)
            .font(.system(size: 16))
            .lineSpacing(6)
            .foregroundStyle(palette.textPrimary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width - 88, alignment: .leading)
    }

    /// 复用 `ChatMarkdown` 的解析结果，长图里的排版和气泡里保持一致
    private var answerAttributed: AttributedString {
        let style = ChatMarkdown.Style(
            font: UIFont.systemFont(ofSize: 16),
            textColor: UIColor(palette.textPrimary),
            secondaryTextColor: UIColor(palette.textSecondary),
            linkColor: UIColor(palette.accentText),
            codeFont: UIFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        )
        let attributed = ChatMarkdown.attributed(document.answer, style: style)
        if let converted = try? AttributedString(attributed, including: \.uiKit) {
            return converted
        }
        return AttributedString(document.answer)
    }

    private var sourcesCard: some View {
        let lines = AnswerExporter.plainSourceLines(document.sources)
        return VStack(alignment: .leading, spacing: 8) {
            Text("来源")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.accentText)

            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.textSecondary)
                    .lineSpacing(3)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(width: width - 88, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(palette.surface2)
        )
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Rectangle()
                .fill(palette.hair)
                .frame(height: 1)

            HStack(spacing: 6) {
                Text(Format.zhDateTime(document.date))
                    .font(.system(size: 11))
                    .foregroundStyle(palette.textTertiary)

                Spacer(minLength: 0)

                Text("由「鲸」整理")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.accentText)
            }
        }
    }
}

/// 系统分享面板：Markdown / PDF 传文件 URL，长图传 `UIImage`
/// （`UIImage` 在分享面板里自带「存储图像」，用户想存相册直接点就行）。
struct ActivityShareView: UIViewControllerRepresentable {
    let items: [Any]
    let onFinish: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in
            onFinish()
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}