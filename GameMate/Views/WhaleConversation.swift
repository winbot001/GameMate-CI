import SwiftUI

/// 消息展示与模型提示词分开。历史记录依然使用原有的原文引用格式。
enum WhaleReplyInteraction {
    static let example = "明天下午3点整理海面参考图，并记一篇日记：海面要留白"

    static func qualifies(_ translation: CGSize) -> Bool {
        translation.width >= 58 && translation.width > abs(translation.height) * 1.6
    }

    static func quotedQuestion(_ text: String) -> (quote: String, question: String)? {
        let prefix = "针对下面这一段（只回答这一段里的内容，别扩到整条历史）：\n"
        guard text.hasPrefix(prefix), let divider = text.range(of: "\n\n追问：", options: .backwards),
              divider.lowerBound > text.index(text.startIndex, offsetBy: prefix.count) else { return nil }
        let quote = String(text[..<divider.lowerBound].dropFirst(prefix.count))
        let question = String(text[divider.upperBound...])
        guard !question.isEmpty else { return nil }
        return (quote, question)
    }

    static func referencedID(for snippet: String, in messages: [ChatMessage], before id: UUID?) -> UUID? {
        let end = id.flatMap { target in messages.firstIndex { $0.id == target } } ?? messages.endIndex
        let normalized = QuoteReference.normalized(snippet)
        guard !normalized.isEmpty else { return nil }
        return messages[..<end].last(where: {
            $0.role == .assistant && QuoteReference.normalized($0.text) == normalized
        })?.id
    }
}

/// 仅右向水平拖动超出阈值才引用。同步识别让纵向滚动与链接仍可用。
struct WhaleSwipeToReply: ViewModifier {
    let enabled: Bool
    let reply: () -> Void
    @GestureState private var distance: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .offset(x: reduceMotion ? 0 : distance)
            .overlay(alignment: .leading) {
                if distance > 10 {
                    Image(systemName: "arrowshape.turn.up.left.fill")
                        .font(.footnote).foregroundStyle(Color.accentColor)
                        .opacity(Double(min(1, distance / 30)))
                        .allowsHitTesting(false)
                }
            }
            .simultaneousGesture(DragGesture(minimumDistance: 22)
                .updating($distance) { value, state, _ in
                    let delta = value.translation
                    guard enabled, delta.width > abs(delta.height) * 1.6 else { return }
                    state = min(34, delta.width * 0.55)
                }
                .onEnded { value in
                    guard enabled, WhaleReplyInteraction.qualifies(value.translation) else { return }
                    Haptics.selection()
                    reply()
                }, including: enabled ? .all : .subviews)
    }
}

struct WhaleConversationMark: View {
    let size: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.235, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: 0.18, green: 0.74, blue: 1), Color(red: 0.02, green: 0.42, blue: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay {
                WhaleConversationTail().fill(.white).padding(size * 0.11)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private struct WhaleConversationTail: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width / 24, y: rect.minY + y * rect.height / 24)
        }
        var tail = Path()
        tail.move(to: point(12, 9.1))
        tail.addCurve(to: point(1.8, 4.23), control1: point(9, 5.75), control2: point(5.2, 5.94))
        tail.addCurve(to: point(0.82, 4.92), control1: point(1.23, 3.96), control2: point(0.74, 4.26))
        tail.addCurve(to: point(8.05, 14.19), control1: point(1.34, 10.13), control2: point(4.31, 12.85))
        tail.addCurve(to: point(10.93, 19.15), control1: point(9.8, 14.8), control2: point(10.5, 16.7))
        tail.addCurve(to: point(13.07, 19.15), control1: point(11.1, 20.1), control2: point(12.9, 20.1))
        tail.addCurve(to: point(15.95, 14.19), control1: point(13.5, 16.7), control2: point(14.2, 14.8))
        tail.addCurve(to: point(23.18, 4.92), control1: point(19.69, 12.85), control2: point(22.66, 10.13))
        tail.addCurve(to: point(22.2, 4.23), control1: point(23.26, 4.26), control2: point(22.77, 3.96))
        tail.addCurve(to: point(12, 9.1), control1: point(18.8, 5.94), control2: point(15, 5.75))
        return tail
    }
}
