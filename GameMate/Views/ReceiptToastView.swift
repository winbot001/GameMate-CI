import SwiftUI

/// 全站统一的 4 秒写入收据：倒计时 + 撤销；长按收据立即撤销。
/// 轻色深底 / 深色浅底，颜色全部来自 Tundra 的 receipt token。
struct ReceiptToast: View {
    let receipt: ActionReceipt
    let now: Date
    /// 队列里还有几条（含当前这条）：连点完成两件时不会只剩一条撤销
    var queuedCount: Int = 1
    let onUndo: () -> Void

    private var remaining: TimeInterval {
        receipt.undoSecondsRemaining(at: now)
    }

    private var countdown: Int {
        receipt.undoCountdown(at: now)
    }

    private var fraction: CGFloat {
        guard ActionReceipt.undoWindow > 0 else { return 0 }
        return CGFloat(max(0, min(1, remaining / ActionReceipt.undoWindow)))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.m) {
                Image(systemName: receipt.undone ? "arrow.uturn.backward.circle.fill" : "checkmark.circle.fill")
                    .font(.gmIcon(14, weight: .semibold))
                    .foregroundStyle(Theme.receiptUndo)

                Text(receipt.summary)
                    .font(.gmCompactControl)
                    .foregroundStyle(Theme.receiptText)
                    .lineLimit(1)

                Spacer(minLength: Space.m)

                if countdown > 0 {
                    Text("\(countdown)")
                        .font(.gmNumeric(12, weight: .semibold))
                        .foregroundStyle(Theme.receiptText)
                        .monospacedDigit()
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Theme.receiptText.opacity(0.16)))
                }

                if queuedCount > 1 {
                    Text("＋\(queuedCount - 1)")
                        .font(.gmNumeric(11, weight: .semibold))
                        .foregroundStyle(Theme.receiptText.opacity(0.85))
                        .monospacedDigit()
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Theme.receiptText.opacity(0.14)))
                        .accessibilityLabel("还有 \(queuedCount - 1) 条可以撤销")
                }

                Button {
                    onUndo()
                } label: {
                    Text("撤销")
                        .font(.gmControl.weight(.semibold))
                        .foregroundStyle(Theme.receiptUndo)
                        .padding(.horizontal, 10)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("撤销 \(receipt.summary)")
            }
            .padding(.horizontal, Space.l)
            .padding(.top, 4)
            .padding(.bottom, countdown > 0 ? 2 : 4)

            if countdown > 0 {
                GeometryReader { proxy in
                    Capsule()
                        .fill(Theme.receiptUndo.opacity(0.8))
                        .frame(width: proxy.size.width * fraction, height: 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 2)
                .padding(.horizontal, Space.l)
                .padding(.bottom, 8)
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.receiptBg)
        }
        .shadow(color: GlassSoft.softShadow, radius: 8, x: 0, y: 3)
        .shadow(color: GlassSoft.outerShadow, radius: 2, x: 0, y: 1)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onLongPressGesture(minimumDuration: 0.35) {
            onUndo()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(receipt.summary)，\(countdown) 秒内可撤销")
        .accessibilityHint("长按立即撤销")
    }
}
