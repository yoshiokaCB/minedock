import AppKit
import SwiftUI

/// minedock UI 全体で共有するデザイントークン。
internal enum DesignTokens {
    /// セマンティックカラー。ライト/ダークは NSColor dynamicProvider で自動解決。
    internal enum Colors {
        internal static let accent: Color = DesignTokens.dynamicColor(
            name: "MinedockAccent",
            light: NSColor.controlAccentColor,
            dark: NSColor.controlAccentColor
        )
        internal static let accentMuted: Color = DesignTokens.dynamicColor(
            name: "MinedockAccentMuted",
            light: NSColor.controlAccentColor.withAlphaComponent(0.14),
            dark: NSColor.controlAccentColor.withAlphaComponent(0.24)
        )
        internal static let cardBackground: Color = DesignTokens.dynamicColor(
            name: "MinedockCardBackground",
            light: NSColor.controlBackgroundColor,
            dark: NSColor.controlBackgroundColor
        )
        internal static let cardBorder: Color = DesignTokens.dynamicColor(
            name: "MinedockCardBorder",
            light: NSColor.separatorColor,
            dark: NSColor.separatorColor
        )
        internal static let chipNeutralBackground: Color = DesignTokens.dynamicColor(
            name: "MinedockChipNeutralBackground",
            light: NSColor.tertiaryLabelColor.withAlphaComponent(0.16),
            dark: NSColor.tertiaryLabelColor.withAlphaComponent(0.28)
        )
        internal static let textPrimary: Color = DesignTokens.dynamicColor(
            name: "MinedockTextPrimary",
            light: NSColor.labelColor,
            dark: NSColor.labelColor
        )
        internal static let textSecondary: Color = DesignTokens.dynamicColor(
            name: "MinedockTextSecondary",
            light: NSColor.secondaryLabelColor,
            dark: NSColor.secondaryLabelColor
        )
        internal static let warning: Color = DesignTokens.dynamicColor(
            name: "MinedockWarning",
            light: NSColor.systemOrange,
            dark: NSColor.systemOrange
        )
        internal static let danger: Color = DesignTokens.dynamicColor(
            name: "MinedockDanger",
            light: NSColor.systemRed,
            dark: NSColor.systemRed
        )
        internal static let success: Color = DesignTokens.dynamicColor(
            name: "MinedockSuccess",
            light: NSColor.systemGreen,
            dark: NSColor.systemGreen
        )
    }

    /// タイポグラフィスケール（Dynamic Type 対応の Font ベース）。
    internal enum Typography {
        internal static let pageTitle: Font = .title2.bold()
        internal static let sectionHeader: Font = .headline
        internal static let body: Font = .body
        internal static let caption: Font = .caption
        internal static let chipLabel: Font = .caption.weight(.medium)
        internal static let editorBody: Font = .body.monospaced()
    }

    /// スペーシングスケール（pt）。
    internal enum Spacing {
        internal static let xs: CGFloat = 2
        internal static let sm: CGFloat = 4
        internal static let md: CGFloat = 8
        internal static let lg: CGFloat = 12
        internal static let xl: CGFloat = 16
        internal static let xxl: CGFloat = 24
    }

    /// 角丸スケール（pt）。
    internal enum Radius {
        internal static let small: CGFloat = 4
        internal static let medium: CGFloat = 6
        internal static let large: CGFloat = 10
    }

    /// Textile CSS 用パレット（hex / "transparent"）。SwiftUI 側トークンと同一定義から導出。
    internal static func webPalette(for theme: AppTheme) -> WebPalette {
        switch theme {
        case .light:
            return WebPalette(
                background: "transparent",
                fallbackBackground: "#ffffff",
                text: "#1a1a1a",
                heading: "#111111",
                link: "#0b66c3"
            )
        case .dark:
            return WebPalette(
                background: "transparent",
                fallbackBackground: "#1e1e1e",
                text: "#e8e8e8",
                heading: "#f5f5f5",
                link: "#5aa9ff"
            )
        }
    }

    private static func dynamicColor(
        name: String,
        light: @autoclosure @escaping () -> NSColor,
        dark: @autoclosure @escaping () -> NSColor
    ) -> Color {
        Color(nsColor: NSColor(name: NSColor.Name(name)) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark() : light()
        })
    }
}

/// CSS 注入用のカラーパレット値オブジェクト。
internal struct WebPalette: Equatable {
    internal let background: String
    internal let fallbackBackground: String
    internal let text: String
    internal let heading: String
    internal let link: String
}
