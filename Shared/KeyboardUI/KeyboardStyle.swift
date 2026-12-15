import CoreText
import KeyboardCore
import UIKit

/// Loads the bundled Geist fonts. They are listed in `UIAppFonts`, but if a process didn't pick
/// them up (keyboard extensions have been unreliable about this), they are registered from the
/// bundle by hand. Falls back to the system font if neither works.
@MainActor
enum KeyboardFonts {
    private static var didEnsureRegistered = false
    private static let fileNames = [
        "Geist-Regular", "Geist-Medium", "Geist-SemiBold",
        "GeistMono-Regular", "GeistMono-Medium", "GeistMono-SemiBold",
    ]

    /// Registers the font files with Core Text if `UIFont(name:size:)` can't find them.
    static func ensureRegistered() {
        guard !didEnsureRegistered else { return }
        didEnsureRegistered = true
        guard UIFont(name: KeyboardFont.geistSans.postScriptName(weight: .regular), size: 12) == nil else { return }
        for name in fileNames {
            let url = Bundle.main.url(forResource: name, withExtension: "ttf", subdirectory: "Assets/Fonts")
                ?? Bundle.main.url(forResource: name, withExtension: "ttf")
            guard let url else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    static func font(_ family: KeyboardFont, weight: KeyboardFont.Weight, size: CGFloat) -> UIFont {
        ensureRegistered()
        if let font = UIFont(name: family.postScriptName(weight: weight), size: size) { return font }
        let systemWeight: UIFont.Weight = switch weight {
        case .regular: .regular
        case .medium: .medium
        case .semiBold: .semibold
        }
        return family == .geistMono
            ? .monospacedSystemFont(ofSize: size, weight: systemWeight)
            : .systemFont(ofSize: size, weight: systemWeight)
    }

    /// True when the Geist files can be used by name (for checks in the playground).
    static var geistIsAvailable: Bool {
        ensureRegistered()
        return UIFont(name: KeyboardFont.geistSans.postScriptName(weight: .medium), size: 12) != nil
            && UIFont(name: KeyboardFont.geistMono.postScriptName(weight: .medium), size: 12) != nil
    }
}

extension HexColour {
    var uiColor: UIColor {
        let c = components
        return UIColor(red: c.red, green: c.green, blue: c.blue, alpha: c.alpha)
    }
}

/// Everything the keyboard draws with, resolved for one appearance.
@MainActor
struct KeyboardStyle {
    var board: UIColor
    var key: UIColor
    var functionKey: UIColor
    var text: UIColor
    var accent: UIColor
    var onAccent: UIColor
    /// The thin edge under each key.
    var keyEdge: UIColor
    /// A pressed letter key.
    var keyPressed: UIColor
    /// A pressed function key.
    var functionKeyPressed: UIColor
    var isDark: Bool
    var font: KeyboardFont

    init(settings: KeyboardSettings, isDark: Bool) {
        let palette = settings.theme.palette(dark: isDark)
        board = palette.board.uiColor
        key = palette.key.uiColor
        functionKey = palette.functionKey.uiColor
        text = palette.text.uiColor
        accent = palette.accent.uiColor
        onAccent = palette.onAccent.uiColor
        keyEdge = UIColor.black.withAlphaComponent(isDark ? 0.45 : 0.22)
        keyPressed = Self.blend(palette.key.uiColor, with: palette.functionKey.uiColor, amount: 0.75)
        functionKeyPressed = Self.blend(palette.functionKey.uiColor, with: palette.key.uiColor, amount: 0.75)
        self.isDark = isDark
        font = settings.font
    }

    /// Whether to use the dark palette, given the setting and what the host asks for.
    static func isDark(_ appearance: AppearanceMode, hostIsDark: Bool) -> Bool {
        switch appearance {
        case .system: hostIsDark
        case .light: false
        case .dark: true
        }
    }

    func font(_ weight: KeyboardFont.Weight, _ size: CGFloat) -> UIFont {
        KeyboardFonts.font(font, weight: weight, size: size)
    }

    static func blend(_ a: UIColor, with b: UIColor, amount: CGFloat) -> UIColor {
        var (r1, g1, b1, a1): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var (r2, g2, b2, a2): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(
            red: r1 + (r2 - r1) * amount,
            green: g1 + (g2 - g1) * amount,
            blue: b1 + (b2 - b1) * amount,
            alpha: a1 + (a2 - a1) * amount
        )
    }
}

/// Sizes shared by the keyboard's parts.
enum KeyboardMetrics {
    static func stripHeight(landscape: Bool) -> CGFloat { landscape ? 36 : 44 }
    static func rowPitch(landscape: Bool) -> CGFloat { landscape ? 40 : 54 }
    static let keyCornerRadius: CGFloat = 7

    /// Layout spacing for the key area. Landscape keys sit closer together.
    static func layoutMetrics(landscape: Bool) -> LayoutMetrics {
        landscape
            ? LayoutMetrics(horizontalGap: 6, verticalGap: 7, edgeInsets: 3, topInset: 4, bottomInset: 3)
            : LayoutMetrics(horizontalGap: 6, verticalGap: 10, edgeInsets: 3, topInset: 6, bottomInset: 4)
    }

    /// Height of the key area for this many rows.
    static func keyAreaHeight(rows: Int, landscape: Bool) -> CGFloat {
        let m = layoutMetrics(landscape: landscape)
        return CGFloat(rows) * rowPitch(landscape: landscape) + m.topInset + m.bottomInset
    }
}
