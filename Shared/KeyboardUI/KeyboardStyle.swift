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
struct KeyboardStyle: Equatable {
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
    var keyStyle: KeyStyle
    /// Every other row of keys sits on a slightly lighter (dark) or darker (light) band.
    var shadesAlternateRows: Bool
    /// The key scale in use, after any cap for the screen height (see `KeyboardMetrics`).
    /// Labels and symbols are sized by it.
    var keyScale: CGFloat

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
        keyStyle = settings.keyStyle
        shadesAlternateRows = settings.shadeAlternateRows
        keyScale = CGFloat(settings.keyScale)
    }

    /// The hairlines between the strip's rows and between the strip and the keys: the text
    /// colour, faint, so they suit every theme.
    var divider: UIColor { text.withAlphaComponent(isDark ? 0.16 : 0.14) }

    /// The band behind a shaded row: the board moved a little towards the text colour, so
    /// it is lighter on a dark board and darker on a light one.
    var rowShade: UIColor { Self.blend(board, with: text, amount: isDark ? 0.07 : 0.05) }

    /// A key cap in a shaded row (joined keys cover the band, so the caps carry it).
    func shaded(_ colour: UIColor) -> UIColor { Self.blend(colour, with: text, amount: isDark ? 0.06 : 0.045) }

    /// A letter label's point size.
    var letterSize: CGFloat { 23 * keyScale }

    /// Sizes for function-key symbols and small labels, which grow more gently than letters.
    func functionSize(_ base: CGFloat) -> CGFloat { base * (1 + (keyScale - 1) * 0.6) }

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
    /// The height the suggestion strip takes above the keys: the prediction row. The corrections
    /// row hangs below it, over the top of the first row of keys.
    static func stripHeight(landscape: Bool) -> CGFloat { landscape ? 30 : 34 }
    /// The corrections row, drawn over the top of the key area. It ignores touches, so taps
    /// there reach the keys.
    static func correctionRowHeight(landscape: Bool) -> CGFloat { landscape ? 20 : 22 }
    /// Where key caps start below the top of the key area: just under the corrections row, so
    /// its capsule never touches them.
    static func correctionClearance(landscape: Bool) -> CGFloat { correctionRowHeight(landscape: landscape) + 2 }
    /// Row height (key plus the gap below it) at a key scale of 1.
    static func baseRowPitch(landscape: Bool) -> CGFloat { landscape ? 40 : 54 }
    static let keyCornerRadius: CGFloat = 7
    /// The most of the screen's height the whole keyboard may take.
    static func maximumHeightFraction(landscape: Bool) -> CGFloat { landscape ? 0.55 : 0.48 }

    /// Layout spacing for the key area. Landscape keys sit closer together; joined keys have
    /// no gaps at all. Touch areas tile the key area in every case.
    static func layoutMetrics(landscape: Bool, style: KeyStyle = .separate) -> LayoutMetrics {
        // Caps (separate and joined) start just under the corrections row, so its words and
        // capsule sit on the board with room above and below. Separate caps already sit half a
        // gap below their row's top. Without outlines there are no caps to clash with, and the
        // corrections lie over the top of the first row as Fleksy's do.
        let clearance = correctionClearance(landscape: landscape)
        if style == .joined {
            return LayoutMetrics(horizontalGap: 0, verticalGap: 0, edgeInsets: 0, topInset: clearance, bottomInset: 0)
        }
        let clearsCorrections = style == .separate
        let gap: CGFloat = landscape ? 7 : 10
        return landscape
            ? LayoutMetrics(horizontalGap: 6, verticalGap: gap, edgeInsets: 3, topInset: clearsCorrections ? clearance - gap / 2 : 4, bottomInset: 3)
            : LayoutMetrics(horizontalGap: 6, verticalGap: gap, edgeInsets: 3, topInset: clearsCorrections ? clearance - gap / 2 : 6, bottomInset: 4)
    }

    /// The key scale to draw with: the user's setting, reduced if the keyboard would otherwise
    /// be taller than its share of the screen. With no screen height known, the setting as is.
    static func effectiveKeyScale(_ scale: Double, rows: Int, landscape: Bool, style: KeyStyle, screenHeight: CGFloat?) -> CGFloat {
        let requested = CGFloat(KeyboardSettings.clampedKeyScale(scale))
        guard let screenHeight, screenHeight > 0, rows > 0 else { return requested }
        let m = layoutMetrics(landscape: landscape, style: style)
        let limit = screenHeight * maximumHeightFraction(landscape: landscape)
        let forRows = limit - stripHeight(landscape: landscape) - m.topInset - m.bottomInset
        let largest = forRows / (CGFloat(rows) * baseRowPitch(landscape: landscape))
        return max(0.5, min(requested, largest))
    }

    /// Height of the key area for this many rows at an (effective) key scale.
    static func keyAreaHeight(rows: Int, landscape: Bool, style: KeyStyle, scale: CGFloat) -> CGFloat {
        let m = layoutMetrics(landscape: landscape, style: style)
        // Whole points, so rows don't drift onto half pixels as the scale changes.
        return (CGFloat(rows) * baseRowPitch(landscape: landscape) * scale).rounded() + m.topInset + m.bottomInset
    }
}
