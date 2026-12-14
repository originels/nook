import SwiftUI

/// Centralized Obsidian Dark Option A design tokens shared across the Notch, Popouts, and Coucou Hub.
enum MarkTheme {
    // MARK: Surfaces (pure #000000 matching physical MacBook notch bezel)
    static let windowBase     = Color.black
    static let panelSurface   = Color.black
    static let cardSurface    = Color.black
    static let controlSurface = Color(hex: "#0D0D0F")
    static let notchSurface   = Color.black

    // MARK: Hairlines & Borders
    static let hairline       = Color.white.opacity(0.07)
    static let hairlineStrong = Color.white.opacity(0.14)

    // MARK: Text Hierarchy
    static let textPrimary    = Color(hex: "#F5F6F8")
    static let textBody       = Color(hex: "#E1E3E6")
    static let textSecondary  = Color(hex: "#8E939C")
    static let textMuted      = Color(hex: "#6B7079")

    // MARK: Semantic Accents
    static let success = Color(hex: "#34D399")
    static let warning = Color(hex: "#F59E0B")
    static let danger  = Color(hex: "#FF453A")
    static let info    = Color(hex: "#38BDF8")
    static let violet  = Color(hex: "#A78BFA")
    static let cyan    = Color(hex: "#22D3EE")

    /// Dynamic user-selected Mochi accent color (fallback Coucou warm orange).
    @MainActor
    static var accent: Color {
        Color(hex: FeatureConfigManager.shared.avatarAccentHex)
    }

    // MARK: Radii & Spacing
    static let radiusControl: CGFloat = 8
    static let radiusTile: CGFloat    = 12
    static let radiusCard: CGFloat    = 18
    static let radiusShell: CGFloat   = 22

    static let spaceXS: CGFloat = 4
    static let spaceSM: CGFloat = 8
    static let spaceMD: CGFloat = 12
    static let spaceLG: CGFloat = 16
    static let spaceXL: CGFloat = 24

    // MARK: Standardized Notch Templates (compact visual templates)
    enum NotchTemplate {
        static let compactHeight: CGFloat  = 150
        static let standardHeight: CGFloat = 236
        static let atelierHeight: CGFloat  = 278
    }
}
