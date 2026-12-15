import Foundation

/// A colour stored as hex so it can live in shared settings and be used by UIKit or SwiftUI.
public struct HexColour: Hashable, Codable, Sendable, ExpressibleByStringLiteral {
    public var hex: String

    public init(_ hex: String) { self.hex = hex.uppercased() }
    public init(stringLiteral value: String) { self.init(value) }

    /// Red, green, blue and alpha in 0...1. Accepts #RRGGBB or #RRGGBBAA.
    public var components: (red: Double, green: Double, blue: Double, alpha: Double) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard let value = UInt64(s, radix: 16), s.count == 6 || s.count == 8 else { return (0, 0, 0, 1) }
        if s.count == 6 {
            return (Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255, 1)
        }
        return (Double((value >> 24) & 0xFF) / 255, Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
    }
}

/// The colours for one appearance (light or dark).
public struct KeyboardPalette: Hashable, Codable, Sendable {
    /// Behind the keys.
    public var board: HexColour
    /// Letter key caps.
    public var key: HexColour
    /// Shift, backspace, 123, return and similar.
    public var functionKey: HexColour
    /// Key labels and suggestion text.
    public var text: HexColour
    /// Selected suggestion, active shift and the key-press bubble outline.
    public var accent: HexColour
    /// Text drawn on top of the accent colour.
    public var onAccent: HexColour

    public init(board: HexColour, key: HexColour, functionKey: HexColour, text: HexColour, accent: HexColour, onAccent: HexColour) {
        self.board = board
        self.key = key
        self.functionKey = functionKey
        self.text = text
        self.accent = accent
        self.onAccent = onAccent
    }
}

public enum KeyboardFont: String, Codable, CaseIterable, Sendable {
    case geistSans
    case geistMono

    public var displayName: String {
        switch self {
        case .geistSans: "Geist Sans"
        case .geistMono: "Geist Mono"
        }
    }

    /// PostScript names of the bundled font files.
    public func postScriptName(weight: Weight) -> String {
        let family = self == .geistSans ? "Geist" : "GeistMono"
        return "\(family)-\(weight.rawValue)"
    }

    public enum Weight: String, Sendable {
        case regular = "Regular"
        case medium = "Medium"
        case semiBold = "SemiBold"
    }
}

/// A named colour scheme with a light and a dark palette.
public struct KeyboardTheme: Hashable, Codable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var light: KeyboardPalette
    public var dark: KeyboardPalette

    public init(id: String, name: String, light: KeyboardPalette, dark: KeyboardPalette) {
        self.id = id
        self.name = name
        self.light = light
        self.dark = dark
    }

    public func palette(dark isDark: Bool) -> KeyboardPalette { isDark ? dark : light }

    /// Presets. Slate keys with one accent, named after New Zealand things.
    public static let presets: [KeyboardTheme] = [
        preset(id: "kowhai", name: "Kōwhai", lightAccent: "#B88A00", darkAccent: "#F2C230", darkOnAccent: "#1E1A08"),
        preset(id: "pohutukawa", name: "Pōhutukawa", lightAccent: "#C21F35", darkAccent: "#FF5A6E", darkOnAccent: "#2A0910"),
        preset(id: "harbour", name: "Harbour", lightAccent: "#1F6FC4", darkAccent: "#5AA9FF", darkOnAccent: "#08182A"),
        preset(id: "ponga", name: "Ponga", lightAccent: "#2E7D43", darkAccent: "#6BCB7E", darkOnAccent: "#0A2111"),
        preset(id: "pounamu", name: "Pounamu", lightAccent: "#0F7A6C", darkAccent: "#3FD1BC", darkOnAccent: "#062420"),
        KeyboardTheme(
            id: "greywacke", name: "Greywacke",
            light: KeyboardPalette(board: "#D5D8DD", key: "#FFFFFF", functionKey: "#B7BCC4", text: "#15171B", accent: "#15171B", onAccent: "#FFFFFF"),
            dark: KeyboardPalette(board: "#1A1C21", key: "#2E323A", functionKey: "#23262C", text: "#EEF0F3", accent: "#EEF0F3", onAccent: "#1A1C21")
        ),
    ]

    public static let defaultTheme = presets[0]

    static func preset(id: String, name: String, lightAccent: HexColour, darkAccent: HexColour, darkOnAccent: HexColour) -> KeyboardTheme {
        KeyboardTheme(
            id: id, name: name,
            light: KeyboardPalette(board: "#D5D8DD", key: "#FFFFFF", functionKey: "#B7BCC4", text: "#15171B", accent: lightAccent, onAccent: "#FFFFFF"),
            dark: KeyboardPalette(board: "#1A1C21", key: "#2E323A", functionKey: "#23262C", text: "#EEF0F3", accent: darkAccent, onAccent: darkOnAccent)
        )
    }
}
