import SwiftUI
import UIKit

/// 气泡里的 Markdown 内容。
///
/// 一条回复依旧是**一个气泡**：内部按块渲染，纯文字段落交给
/// `SelectableMessageText`（保留长按拖选），代码块与表格各自横滑 + 一键复制。
/// 段落块支持长按「针对这段追问 / 复制本段」。
struct MarkdownBubbleContent: View {
    let text: String
    let isUser: Bool
    let colorScheme: ColorScheme
    /// 气泡内部可用宽度（已经扣掉内边距）
    let contentMaxWidth: CGFloat
    var onQuote: (String) -> Void = { _ in }
    /// 微信式气泡：15.5pt 字号 / 1.6 行高；默认沿用系统 body
    var font: UIFont? = nil
    var lineSpacing: CGFloat = 2
    /// false = 关闭文本选择与段落右键，点按/长按交给整行气泡菜单
    var isInteractive: Bool = true
    /// 与 isInteractive 正交：即使 isInteractive = false，也可只放行链接点按；默认 true
    var allowsLinkInteraction: Bool = true
    /// 气泡正文 / 链接颜色覆盖（微信式气泡按预览显式取色）
    var textColor: UIColor? = nil
    var linkColor: UIColor? = nil

    private var blocks: [MarkdownBlock] {
        isUser ? [.paragraph(text)] : MarkdownBlockParser.parse(text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .paragraph(let paragraph):
                    paragraphView(paragraph)
                case .code(let language, let code):
                    CodeBlockView(language: language, code: code)
                case .table(let table):
                    MarkdownTableView(table: table)
                }
            }
        }
        // 不加 `maxWidth: .infinity`：短消息的气泡要继续贴着文字收窄，
        // 代码块 / 表格由内部 ScrollView 自己占满可用宽度。
    }

    // MARK: - 段落

    private func paragraphView(_ paragraph: String) -> AnyView {
        let resolvedText: UIColor = textColor ?? (isUser
            ? GlassSoft.bubbleUserTextUIColor(colorScheme)
            : UIColor(Theme.textPrimary))
        let resolvedLink: UIColor = linkColor ?? (isUser
            ? GlassSoft.bubbleUserLinkUIColor(colorScheme)
            : UIColor(Theme.accentText))
        let textView = SelectableMessageText(
            text: paragraph,
            textColor: resolvedText,
            linkColor: resolvedLink,
            maxWidth: contentMaxWidth,
            // 助手回复按 Markdown 排版；用户自己打的字原样显示
            rendersMarkdown: !isUser,
            font: font,
            lineSpacing: lineSpacing,
            isInteractive: isInteractive,
            allowsLinkInteraction: allowsLinkInteraction
        )
        .fixedSize(horizontal: false, vertical: true)

        if isInteractive {
            return AnyView(textView.contextMenu {
                if !isUser, QuoteReference.shouldOffer(paragraph) {
                    Button {
                        Haptics.selection()
                        onQuote(paragraph)
                    } label: {
                        Label("针对这段追问", systemImage: "text.bubble")
                    }
                }
                Button {
                    UIPasteboard.general.string = paragraph
                    Haptics.success()
                } label: {
                    Label("复制本段", systemImage: "doc.on.doc")
                }
            })
        }
        return AnyView(textView)
    }
}

/// 代码块：语言角标 + 44pt 一键复制 + 内部横向顺滑滑动（不截断、不换行折断）
struct CodeBlockView: View {
    let language: String?
    let code: String

    @State private var copied = false

    private var languageLabel: String {
        let trimmed = (language ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "代码" : trimmed.lowercased()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.xs) {
                Text(languageLabel)
                    .font(.gmMicroBadge)
                    .foregroundStyle(Theme.accentText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Theme.accentSoft))

                Spacer(minLength: 0)

                Button {
                    UIPasteboard.general.string = code
                    Haptics.success()
                    withAnimation(.easeOut(duration: 0.16)) { copied = true }
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_600_000_000)
                        withAnimation(.easeOut(duration: 0.16)) { copied = false }
                    }
                } label: {
                    Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.gmCompactControl)
                        .foregroundStyle(copied ? Theme.success : Theme.secondaryText)
                        // 热区 ≥ 44×44pt
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(copied ? "已复制代码" : "复制代码")
            }
            .padding(.leading, Space.s + 2)
            .padding(.trailing, 2)
            .padding(.top, 2)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, Space.s + 2)
                    .padding(.vertical, Space.s)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.surface2.opacity(0.85))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.stroke, lineWidth: 0.5)
        )
    }
}

/// Markdown 表格：表头苔原绿底色 + 斑马纹 + 横向顺滑滑动 + 一键复制整张表
struct MarkdownTableView: View {
    let table: MarkdownTable

    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    headerRow
                    ForEach(Array(table.rows.enumerated()), id: \.offset) { index, row in
                        rowView(row, index: index)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Theme.stroke, lineWidth: 0.5)
                )
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)

            Button {
                UIPasteboard.general.string = table.markdown()
                Haptics.success()
                withAnimation(.easeOut(duration: 0.16)) { copied = true }
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_600_000_000)
                    withAnimation(.easeOut(duration: 0.16)) { copied = false }
                }
            } label: {
                Label(copied ? "已复制表格" : "复制表格", systemImage: copied ? "checkmark" : "tablecells")
                    .font(.gmCompactControl)
                    .foregroundStyle(copied ? Theme.success : Theme.secondaryText)
                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copied ? "已复制表格" : "复制表格")
        }
    }

    private var headerRow: some View {
        HStack(spacing: 0) {
            ForEach(Array(table.header.enumerated()), id: \.offset) { index, cell in
                Text(cell)
                    .font(.gmCompactControl.weight(.semibold))
                    .foregroundStyle(Theme.accentText)
                    .multilineTextAlignment(textAlignment(index))
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: 68, alignment: alignment(index))
                    .padding(.horizontal, Space.s)
                    .padding(.vertical, 8)
            }
        }
        .background(Theme.accentSoft)
    }

    private func rowView(_ row: [String], index: Int) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(row.enumerated()), id: \.offset) { column, cell in
                Text(cell)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.textPrimary)
                    .multilineTextAlignment(textAlignment(column))
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: 68, alignment: alignment(column))
                    .padding(.horizontal, Space.s)
                    .padding(.vertical, 7)
            }
        }
        // 斑马纹：奇数行浅一档，长表也读得清
        .background(index % 2 == 0 ? Color.clear : Theme.surface2.opacity(0.5))
    }

    private func alignment(_ column: Int) -> Alignment {
        switch table.alignment(at: column) {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    private func textAlignment(_ column: Int) -> TextAlignment {
        switch table.alignment(at: column) {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}