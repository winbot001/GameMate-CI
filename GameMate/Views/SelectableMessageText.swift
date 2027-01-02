import SwiftUI
import UIKit

/// 只放行「落在带 .link 属性字符上」的触摸；其余触摸返回 nil 穿透给整行气泡手势。
/// 微信式气泡 isInteractive = false 时仍需点开回答里的链接，用它替代默认 UITextView。
final class LinkAwareTextView: UITextView {
    /// true = 只放行链接字符区域，禁止文本选择与第一响应者
    var linkOnlyMode: Bool = true
    /// linkOnlyMode 下由本控件自己处理点按，直接交给 SwiftUI 的 openURL
    var onLinkTap: ((URL) -> Void)?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard linkOnlyMode else { return super.hitTest(point, with: event) }
        guard isUserInteractionEnabled, !isHidden, alpha > 0.01 else { return nil }
        guard linkURL(near: characterIndex(at: point)) != nil else { return nil }
        return self
    }

    override var canBecomeFirstResponder: Bool {
        linkOnlyMode ? false : super.canBecomeFirstResponder
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard linkOnlyMode, let touch = touches.first else {
            super.touchesEnded(touches, with: event)
            return
        }
        if let url = linkURL(near: characterIndex(at: touch.location(in: self))) {
            onLinkTap?(url)
            return
        }
        super.touchesEnded(touches, with: event)
    }

    private func characterIndex(at point: CGPoint) -> Int {
        let layoutManager = self.layoutManager
        let inset = textContainerInset
        let containerPoint = CGPoint(x: point.x - inset.left, y: point.y - inset.top)
        let glyphIndex = layoutManager.glyphIndex(for: containerPoint, in: textContainer)
        guard glyphIndex >= 0, glyphIndex < layoutManager.numberOfGlyphs else { return NSNotFound }
        return layoutManager.characterIndexForGlyph(at: glyphIndex)
    }

    /// ±1 字符容差：按在链接字形边缘 / 字距处也能命中
    private func linkURL(near index: Int) -> URL? {
        guard index != NSNotFound, let attr = attributedText, attr.length > 0 else { return nil }
        for candidate in [index, index - 1, index + 1] {
            guard candidate >= 0, candidate < attr.length else { continue }
            if let url = attr.attribute(.link, at: candidate, effectiveRange: nil) as? URL {
                return url
            }
        }
        return nil
    }
}

/// 聊天气泡里的文字用 UITextView 承载：长按就能像系统文本一样自由拖选、复制。
/// SwiftUI 的 `Text.textSelection` 在 ScrollView / 手势环境里经常选不动，这里直接用原生控件。
///
/// 助手回复默认按 Markdown 渲染（标题 / 列表 / 代码块 / 引用 / 加粗 / 链接），
/// 整段文字在**一个气泡**里连续排版——分段、分点、示例都留在原位，不再切成碎气泡。
struct SelectableMessageText: UIViewRepresentable {
    let text: String
    let textColor: UIColor
    /// 链接色单独传：气泡底色上用苔绿强调文字色（浅 #2E6B4E / 深 #8FD3B2），保证 ≥ 4.5:1
    var linkColor: UIColor = UIColor(Theme.accentText)
    var maxWidth: CGFloat = 320
    /// 用户自己打的字不做 Markdown 解析，避免把 `*`、`_` 当语法吃掉
    var rendersMarkdown: Bool = true
    /// 气泡正文可用自定义字号（按 Dynamic Type 缩放后的 UIFont）；nil 用系统 body
    var font: UIFont? = nil
    var lineSpacing: CGFloat = 2
    /// 文本选择与段落右键菜单开关；false = 点按/长按交给整行气泡菜单
    var isInteractive: Bool = true
    /// 与 isInteractive 正交：false 时连链接也不放行；默认 true
    var allowsLinkInteraction: Bool = true

    /// isInteractive = false 且允许链接时进入「仅链接」模式
    private var linkOnlyMode: Bool { !isInteractive && allowsLinkInteraction }
    private var wantsLinkInteraction: Bool { isInteractive || allowsLinkInteraction }

    @Environment(\.openURL) private var openURL

    func makeUIView(context: Context) -> UITextView {
        let view = LinkAwareTextView()
        view.linkOnlyMode = linkOnlyMode
        view.onLinkTap = { url in context.coordinator.openURL(url) }
        view.isEditable = false
        view.isSelectable = isInteractive
        view.isUserInteractionEnabled = wantsLinkInteraction
        view.textAlignment = .left
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.textContainer.widthTracksTextView = true
        view.adjustsFontForContentSizeCategory = true
        view.delegate = context.coordinator
        view.dataDetectorTypes = wantsLinkInteraction ? [.link] : []
        view.linkTextAttributes = [
            .foregroundColor: linkColor,
            .underlineStyle: 0
        ]
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.openURL = openURL
        if let linkView = view as? LinkAwareTextView {
            linkView.linkOnlyMode = linkOnlyMode
            linkView.onLinkTap = { url in context.coordinator.openURL(url) }
        }
        view.isSelectable = isInteractive
        view.isUserInteractionEnabled = wantsLinkInteraction
        view.dataDetectorTypes = wantsLinkInteraction ? [.link] : []
        // 链接色随气泡主题变化：每次更新都重设，UIView 内部只保留一份属性
        view.linkTextAttributes = [
            .foregroundColor: linkColor,
            .underlineStyle: 0
        ]
        // 内容没变就别重设，避免用户正在拖选时被刷新打断
        if view.attributedText.length != 0,
           context.coordinator.matches(
               text: text,
               color: textColor,
               linkColor: linkColor,
               rendersMarkdown: rendersMarkdown,
               font: resolvedFont,
               lineSpacing: lineSpacing
           ) {
            return
        }
        context.coordinator.store(
            text: text,
            color: textColor,
            linkColor: linkColor,
            rendersMarkdown: rendersMarkdown,
            font: resolvedFont,
            lineSpacing: lineSpacing
        )
        view.attributedText = attributed(coordinator: context.coordinator)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let available = min(proposal.width ?? maxWidth, maxWidth)
        guard available > 0 else { return nil }

        let attr = attributed(coordinator: context.coordinator)

        // 单行能放下就用文字的自然宽度，别把短消息撑成整行
        let singleLine: CGSize
        if let cached = context.coordinator.cachedSingleLine {
            singleLine = cached
        } else {
            let size = attr.size()
            context.coordinator.cachedSingleLine = size
            singleLine = size
        }
        // 多段 / 列表 / 代码块的回复直接按可用宽度铺满，别按单行宽度撑
        if !text.contains("\n"), ceil(singleLine.width) <= available {
            return CGSize(width: ceil(singleLine.width) + 1, height: ceil(singleLine.height) + 1)
        }

        if let hit = context.coordinator.cachedWrapped[available] {
            return hit
        }

        let bounds = attr.boundingRect(
            with: CGSize(width: available, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        let result = CGSize(width: available, height: ceil(bounds.height) + 1)
        if context.coordinator.cachedWrapped.count > 8 {
            context.coordinator.cachedWrapped.removeAll()
        }
        context.coordinator.cachedWrapped[available] = result
        return result
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(openURL: openURL)
    }

    private var resolvedFont: UIFont {
        font ?? UIFont.preferredFont(forTextStyle: .body)
    }

    func attributed(coordinator: Coordinator) -> NSAttributedString {
        let font = resolvedFont
        if coordinator.cachedAttributedText == text,
           coordinator.cachedFont == font,
           coordinator.cachedFontSize == font.pointSize,
           coordinator.cachedLineSpacing == lineSpacing,
           coordinator.cachedColor == textColor,
           coordinator.cachedLinkColor == linkColor,
           coordinator.cachedRendersMarkdown == rendersMarkdown,
           let cached = coordinator.cachedAttributed {
            return cached
        }

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        paragraph.paragraphSpacing = 4

        let result: NSAttributedString
        if rendersMarkdown {
            result = ChatMarkdown.attributed(
                text,
                style: ChatMarkdown.Style(
                    font: font,
                    textColor: textColor,
                    secondaryTextColor: secondaryTextColor(for: textColor),
                    linkColor: linkColor,
                    lineSpacing: lineSpacing
                )
            )
        } else {
            result = NSAttributedString(
                string: text,
                attributes: [
                    .font: font,
                    .foregroundColor: textColor,
                    .paragraphStyle: paragraph
                ]
            )
        }

        coordinator.cachedFont = font
        coordinator.cachedFontSize = font.pointSize
        coordinator.cachedLineSpacing = lineSpacing
        coordinator.cachedAttributedText = text
        coordinator.cachedAttributed = result
        coordinator.cachedSingleLine = nil
        coordinator.cachedWrapped.removeAll()
        return result
    }

    private func secondaryTextColor(for color: UIColor) -> UIColor {
        color.withAlphaComponent(0.72)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var openURL: OpenURLAction
        var color: UIColor?
        var cachedText: String?
        var cachedColor: UIColor?
        var cachedLinkColor: UIColor?
        var cachedRendersMarkdown: Bool?
        var cachedFontSize: CGFloat?
        var cachedFont: UIFont?
        var cachedLineSpacing: CGFloat?
        var cachedAttributedText: String?
        var cachedAttributed: NSAttributedString?
        var cachedSingleLine: CGSize?
        var cachedWrapped: [CGFloat: CGSize] = [:]

        init(openURL: OpenURLAction) {
            self.openURL = openURL
        }

        func matches(
            text: String,
            color: UIColor,
            linkColor: UIColor,
            rendersMarkdown: Bool,
            font: UIFont,
            lineSpacing: CGFloat
        ) -> Bool {
            cachedText == text
                && cachedColor == color
                && cachedLinkColor == linkColor
                && cachedRendersMarkdown == rendersMarkdown
                && cachedFont == font
                && cachedLineSpacing == lineSpacing
                && cachedAttributed != nil
        }

        func store(
            text: String,
            color: UIColor,
            linkColor: UIColor,
            rendersMarkdown: Bool,
            font: UIFont,
            lineSpacing: CGFloat
        ) {
            cachedText = text
            cachedColor = color
            cachedLinkColor = linkColor
            cachedRendersMarkdown = rendersMarkdown
            cachedFont = font
            cachedLineSpacing = lineSpacing
        }

        func textView(
            _ textView: UITextView,
            shouldInteractWith URL: URL,
            in characterRange: NSRange,
            interaction: UITextItemInteraction
        ) -> Bool {
            // 只放行点按（默认打开动作）；长按预览 / 弹出操作表交给整行气泡菜单
            guard interaction == .invokeDefaultAction else { return false }
            if let linkView = textView as? LinkAwareTextView, linkView.linkOnlyMode {
                // 仅链接模式下由 LinkAwareTextView.touchesEnded 统一开链，避免重复调用
                return false
            }
            openURL(URL)
            return false
        }
    }
}