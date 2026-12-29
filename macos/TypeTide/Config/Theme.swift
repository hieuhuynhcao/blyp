import AppKit
import SwiftUI

/// The single set of visual tokens for Blyp surfaces.
/// Platform-native controls keep their native appearance; these tokens align
/// brand, spacing, status and custom chrome across the app.
enum Theme {
    static let accent = Color(red: 0x7C / 255, green: 0x5C / 255, blue: 0xFF / 255)
    /// Icon gradient, for small highlights only (translating, selected); never behind text.
    static let brandColors: [Color] = [
        Color(red: 0xFF / 255, green: 0x9A / 255, blue: 0x5A / 255),
        Color(red: 0xF2 / 255, green: 0x5F / 255, blue: 0xB5 / 255),
        accent,
        Color(red: 0x4F / 255, green: 0x9D / 255, blue: 0xFF / 255),
        Color(red: 0x3F / 255, green: 0xE0 / 255, blue: 0xD0 / 255)
    ]
    static let accentSoft = accent.opacity(0.12)

    static let success = Color.green
    static let warning = Color.orange
    static let danger = Color.red

    enum Spacing {
        static let small: CGFloat = 8
        static let medium: CGFloat = 12
        static let large: CGFloat = 16
        static let page: CGFloat = 28
    }

    enum Radius {
        static let control: CGFloat = 8
        static let card: CGFloat = 10
    }

    enum Control {
        static let compactHeight: CGFloat = 28
        static let minimumHitSize: CGFloat = 28
    }

    /// Translation popup and floating icon.
    enum Popup {
        static let cornerRadius: CGFloat = 22
        static let inset: CGFloat = 8
        /// Concentric with the glass frame.
        static let sheetRadius = cornerRadius - inset
        static let headerHeight: CGFloat = 40
        static let footerHeight: CGFloat = 44
        static let profileHeight: CGFloat = 26
        static let warningHeight: CGFloat = 60
        static let textInset = NSSize(width: 12, height: 10)
        static let iconSize: CGFloat = 32
        /// Room for the floating icon to grow while hovering.
        static let iconMargin: CGFloat = 2

        static let motion: TimeInterval = 0.2
        static let translatingBorderWidth: CGFloat = 2.5
        /// Seconds for the gradient to go once around the text.
        static let translatingTurn: TimeInterval = 2.4
        static let fontSizes: ClosedRange<Double> = 12...22
        static let defaultFontSize = 14.0
        /// Below 0.72 the text can drop under 4.5:1 on a worst-case background (see PopupThemeTests).
        static let sheetOpacities: ClosedRange<Double> = 0.72...1
        static let defaultSheetOpacity = 0.88

        /// Solid for Reduce Transparency and Increase Contrast.
        static func sheetOpacity(_ chosen: Double, isSolid: Bool) -> Double {
            isSolid ? 1 : min(max(chosen, sheetOpacities.lowerBound), sheetOpacities.upperBound)
        }

        // Opaque colors, so contrast depends only on the sheet opacity.
        static let sheet = dynamic(light: 1, dark: 0.11)
        static let text = dynamic(light: 0.1, dark: 0.95)
        static let secondaryText = dynamic(light: 0.24, dark: 0.85)

        private static func dynamic(light: CGFloat, dark: CGFloat) -> NSColor {
            NSColor(name: nil) { appearance in
                let white = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
                return NSColor(srgbRed: white, green: white, blue: white, alpha: 1)
            }
        }
    }
}

enum StatusStyle {
    case success
    case warning
    case error
    case neutral

    var color: Color {
        switch self {
        case .success: Theme.success
        case .warning: Theme.warning
        case .error: Theme.danger
        case .neutral: .secondary
        }
    }

    var symbol: String {
        switch self {
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "xmark.octagon.fill"
        case .neutral: "info.circle.fill"
        }
    }
}
