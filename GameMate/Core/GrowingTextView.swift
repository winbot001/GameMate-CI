import SwiftUI
import UIKit

/// 聊天输入框：看起来像 SwiftUI 的多行输入，但回车直接发送、不换行。
/// UITextView 自己会随内容长高，超过上限后改为内部滚动。
struct GrowingTextView: UIViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    /// 由外部读取的实际高度，用来约束 SwiftUI 布局，避免它把整屏撑满
    @Binding var height: CGFloat
    var isEditable: Bool = true
    var minHeight: CGFloat = 40
    var maxHeight: CGFloat = 104
    var onSubmit: () -> Void

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.font = UIFont.preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.textContainerInset = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        view.textContainer.lineFragmentPadding = 0
        view.returnKeyType = .send
        view.enablesReturnKeyAutomatically = true
        view.tintColor = UIColor(Theme.accentText)
        view.textColor = UIColor(Theme.textPrimary)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        if view.text != text {
            view.text = text
            view.invalidateIntrinsicContentSize()
        }
        view.isEditable = isEditable
        view.isSelectable = isEditable

        if isFocused, !view.isFirstResponder {
            DispatchQueue.main.async { view.becomeFirstResponder() }
        } else if !isFocused, view.isFirstResponder {
            view.resignFirstResponder()
        }

        DispatchQueue.main.async {
            recalculateHeight(view)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    private func recalculateHeight(_ view: UITextView) {
        let width = view.bounds.width
        guard width > 1 else { return }

        view.isScrollEnabled = false
        let fitting = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        view.isScrollEnabled = fitting > maxHeight
        let capped = min(maxHeight, max(minHeight, ceil(fitting)))

        if abs(height - capped) > 0.5 {
            height = capped
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: GrowingTextView

        init(parent: GrowingTextView) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
            textView.invalidateIntrinsicContentSize()
            // 让 SwiftUI 按新内容高度重排
            DispatchQueue.main.async {
                let width = textView.bounds.width
                guard width > 1 else { return }
                textView.isScrollEnabled = false
                let fitting = textView.sizeThatFits(
                    CGSize(width: width, height: .greatestFiniteMagnitude)
                ).height
                textView.isScrollEnabled = fitting > self.parent.maxHeight
                let capped = min(self.parent.maxHeight, max(self.parent.minHeight, ceil(fitting)))
                if abs(self.parent.height - capped) > 0.5 {
                    self.parent.height = capped
                }
            }
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            if !parent.isFocused {
                parent.isFocused = true
            }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            if parent.isFocused {
                parent.isFocused = false
            }
        }

        func textView(
            _ textView: UITextView,
            shouldChangeTextIn range: NSRange,
            replacementText text: String
        ) -> Bool {
            if text == "\n" {
                parent.onSubmit()
                return false
            }
            return true
        }
    }
}
