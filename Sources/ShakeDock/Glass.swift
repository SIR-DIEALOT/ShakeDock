import SwiftUI

extension View {
    /// Liquid Glass on macOS 26 and later; a frosted material with a hairline edge on older systems.
    /// `tint` colours the glass (used to show what you're pointing at).
    @ViewBuilder
    func glass<S: InsettableShape>(_ shape: S, tint: Color? = nil) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            if let tint = tint {
                self.glassEffect(.regular.tint(tint), in: shape)
                    .overlay(shape.stroke(Color.primary.opacity(0.06), lineWidth: 0.5))
            } else {
                self.glassEffect(.regular, in: shape)
                    .overlay(shape.stroke(Color.primary.opacity(0.06), lineWidth: 0.5))
            }
        } else {
            legacyGlass(shape, tint: tint)
        }
        #else
        legacyGlass(shape, tint: tint)
        #endif
    }

    private func legacyGlass<S: InsettableShape>(_ shape: S, tint: Color?) -> some View {
        self
            .background(shape.fill(.regularMaterial))
            .background(shape.fill(tint ?? Color.clear))
            .overlay(shape.strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5))
    }
}
