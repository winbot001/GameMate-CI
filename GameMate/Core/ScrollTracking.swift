import SwiftUI

extension View {
    /// 持续报告「内容底部是否就在眼前」。iOS 18 才有滚动几何，
    /// 更早的系统上保持默认值（相当于总在底部），不会误判。
    @ViewBuilder
    func trackNearBottom(_ binding: Binding<Bool>, threshold: CGFloat = 120) -> some View {
        if #available(iOS 18.0, *) {
            self.onScrollGeometryChange(for: Bool.self) { geometry in
                let remaining = geometry.contentSize.height
                    - geometry.contentOffset.y
                    - geometry.containerSize.height
                return remaining < threshold
            } action: { _, isNear in
                binding.wrappedValue = isNear
            }
        } else {
            self
        }
    }
}
