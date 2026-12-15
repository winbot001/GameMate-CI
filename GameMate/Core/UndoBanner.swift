import SwiftUI

/// 删除后的短提示（收据）：几秒内点「撤销」把东西放回去。
/// 浅色深底浅字 / 深色浅底深字，「撤销」用苔绿的反色强调，两种外观都 ≥ 4.5:1。
struct UndoBanner: View {
    let text: String
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: Space.m) {
            Text(text)
                .font(.gmBody)
                .foregroundStyle(Theme.receiptText)
                .lineLimit(1)

            Spacer(minLength: Space.m)

            Button("撤销") {
                onUndo()
            }
            .font(.gmControl)
            .foregroundStyle(Theme.receiptUndo)
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, 11)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.receiptBg)
        }
        .shadow(color: GlassSoft.softShadow, radius: 8, x: 0, y: 3)
        .shadow(color: GlassSoft.outerShadow, radius: 2, x: 0, y: 1)
        .padding(.horizontal, Space.l)
    }
}