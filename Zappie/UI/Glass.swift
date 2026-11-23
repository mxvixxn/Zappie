import SwiftUI

/// The one place Zappie draws Liquid Glass. macOS 26+ gets the real clear glass; below that the
/// same shapes get today's solid card fill and border, so layout and the active-only tint rule
/// stay the same everywhere. (The `< 26` branch is compile-checked only: no macOS 14 machine.)
extension View {
    /// - Parameter tint: the part's accent while it is working; `nil` keeps the glass clear.
    func glassSurface<S: Shape>(_ shape: S, tint: Tint? = nil) -> some View {
        modifier(GlassSurface(shape: shape, tint: tint))
    }
}

private struct GlassSurface<S: Shape>: ViewModifier {
    let shape: S
    let tint: Tint?

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffect(.clear.tint(tint.map { Theme.color($0).opacity(Theme.glassTint) }), in: shape)
        } else {
            content
                .background {
                    shape.fill(Theme.card)
                    if let tint { shape.fill(Theme.color(tint).opacity(0.12)) }
                }
                .overlay(shape.stroke(Theme.border))
        }
    }
}

/// Lets neighbouring glass panels blend and refract each other on macOS 26+.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat? = nil
    @ViewBuilder let content: Content

    var body: some View {
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

extension Theme {
    /// Opacity of a lit part's color inside clear glass.
    static let glassTint = 0.18
    /// Height of the floating title / range pills.
    static let pillHeight: CGFloat = 44
}
