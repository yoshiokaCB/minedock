import SwiftUI

/// 背景・境界線・角丸・余白を統一したカードコンテナ。
internal struct Card<Content: View>: View {
    internal let content: Content

    internal init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    internal var body: some View {
        content.cardStyle()
    }
}

/// カード面スタイル（背景・境界線・角丸・余白）。
internal struct CardSurfaceStyle: ViewModifier {
    internal let padding: CGFloat = DesignTokens.Spacing.xl
    internal let cornerRadius: CGFloat = DesignTokens.Radius.large

    internal func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(DesignTokens.Colors.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(DesignTokens.Colors.cardBorder)
            )
    }
}

internal extension View {
    /// カード面スタイル（背景・境界線・角丸・余白）を適用する。
    func cardStyle() -> some View {
        modifier(CardSurfaceStyle())
    }
}
