import SwiftUI

/// One surface per floating group. Leave readable content on opaque cards.
private struct WhaleGlass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    let radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if reduceTransparency || contrast == .increased {
            content.background(Theme.surface, in: shape)
                .overlay(shape.strokeBorder(Theme.secondaryText, lineWidth: 1).allowsHitTesting(false))
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                content.glassEffect(.regular, in: shape)
            } else {
                material(content, in: shape)
            }
            #else
            material(content, in: shape)
            #endif
        }
    }

    private func material(_ content: Content, in shape: RoundedRectangle) -> some View {
        content.background(.regularMaterial, in: shape)
            .overlay(shape.strokeBorder(Theme.line, lineWidth: 1).allowsHitTesting(false))
            .shadow(color: GlassSoft.softShadow, radius: 8, y: 3)
    }
}

extension View {
    func whaleGlass(radius: CGFloat) -> some View {
        modifier(WhaleGlass(radius: radius))
    }
}
