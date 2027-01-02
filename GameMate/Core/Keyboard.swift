import SwiftUI
import UIKit

/// 点空白处收起键盘（和子视图自己的点击不冲突）
func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

extension View {
    func dismissKeyboardOnTap() -> some View {
        simultaneousGesture(TapGesture().onEnded { hideKeyboard() })
    }
}