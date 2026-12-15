import Foundation

/// A keyboard language. Each one has its own letter layout and dictionary.
public enum KeyboardLanguage: String, CaseIterable, Codable, Sendable {
    case enNZ = "en-NZ"
    case ruRU = "ru-RU"

    /// Name shown on the space bar and in settings, in the language itself.
    public var displayName: String {
        switch self {
        case .enNZ: "English (NZ)"
        case .ruRU: "Русский"
        }
    }

    /// Short label for the space bar.
    public var shortName: String {
        switch self {
        case .enNZ: "EN"
        case .ruRU: "RU"
        }
    }

    /// File name (without extension) of the bundled dictionary.
    public var dictionaryResourceName: String { rawValue }

    public var locale: Locale { Locale(identifier: rawValue) }
}

/// Which set of keys is on screen.
public enum KeyboardPage: String, Codable, Sendable, Hashable {
    case letters
    case symbols
    case moreSymbols
}

/// One key on the keyboard.
public struct KeyDefinition: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// Types its text. Letter keys take part in the spatial autocorrect.
        case character(String)
        case shift
        case backspace
        case space
        case returnKey
        /// The full stop key; it has URL-aware behaviour and punctuation alternates.
        case period
        case page(KeyboardPage)
        case emoji
        /// Only shown when iOS says the keyboard must supply its own globe key.
        case nextKeyboard
    }

    public var kind: Kind
    /// Text drawn on the key. Empty for keys drawn with a symbol.
    public var label: String
    /// Width in key units; a standard letter key is 1.
    public var width: Double
    /// Characters offered on long-press, in display order.
    public var alternates: [String]

    public init(_ kind: Kind, label: String = "", width: Double = 1, alternates: [String] = []) {
        self.kind = kind
        self.label = label
        self.width = width
        self.alternates = alternates
    }

    public static func char(_ c: String, alternates: [String] = []) -> KeyDefinition {
        KeyDefinition(.character(c), label: c, width: 1, alternates: alternates)
    }

    /// True for keys whose tap position feeds the spatial autocorrect.
    public var isLetter: Bool {
        if case .character(let c) = kind { return c.count == 1 && c.first!.isLetter }
        return false
    }
}

public struct KeyboardRow: Hashable, Sendable {
    public var keys: [KeyDefinition]
    public init(_ keys: [KeyDefinition]) { self.keys = keys }
    public var units: Double { keys.reduce(0) { $0 + $1.width } }
}

/// A full page of keys, top row first.
public struct KeyboardLayout: Hashable, Sendable {
    public var language: KeyboardLanguage
    public var page: KeyboardPage
    public var rows: [KeyboardRow]

    /// Width of the widest row in key units. Rows narrower than this are centred.
    public var unitsWide: Double { rows.map(\.units).max() ?? 10 }

    public init(language: KeyboardLanguage, page: KeyboardPage, rows: [KeyboardRow]) {
        self.language = language
        self.page = page
        self.rows = rows
    }
}

/// Context that changes which keys are shown.
public struct LayoutOptions: Hashable, Sendable {
    public var showNumberRow: Bool
    /// iOS asks for a globe key on devices without a system one.
    public var needsNextKeyboardKey: Bool
    /// The text field wants a URL or email address.
    public var isURLOrEmailField: Bool

    public init(showNumberRow: Bool = false, needsNextKeyboardKey: Bool = false, isURLOrEmailField: Bool = false) {
        self.showNumberRow = showNumberRow
        self.needsNextKeyboardKey = needsNextKeyboardKey
        self.isURLOrEmailField = isURLOrEmailField
    }
}

public enum LayoutProvider {
    static let periodAlternates = [",", "?", "!", "'", "\"", "-", ":", ";", "/", "@"]
    static let urlPeriodAlternates = ["/", ".co.nz", ".nz", ".com", ".org", ".net", "-", "_", "@", ":"]

    public static func layout(for language: KeyboardLanguage, page: KeyboardPage, options: LayoutOptions = LayoutOptions()) -> KeyboardLayout {
        var rows: [KeyboardRow]
        switch page {
        case .letters: rows = letterRows(language)
        case .symbols: rows = symbolRows(language)
        case .moreSymbols: rows = moreSymbolRows(language)
        }
        if page == .letters && options.showNumberRow {
            rows.insert(numberRow(), at: 0)
        }
        rows.append(bottomRow(language: language, page: page, options: options, unitsWide: unitsWide(for: language)))
        return KeyboardLayout(language: language, page: page, rows: rows)
    }

    static func unitsWide(for language: KeyboardLanguage) -> Double {
        switch language {
        case .enNZ: 10
        case .ruRU: 11
        }
    }

    static func numberRow() -> KeyboardRow {
        KeyboardRow("1234567890".map { .char(String($0)) })
    }

    static func letterRows(_ language: KeyboardLanguage) -> [KeyboardRow] {
        switch language {
        case .enNZ:
            let vowelAlternates: [String: [String]] = [
                "a": ["ā", "á", "à", "â", "ä", "å", "æ"],
                "e": ["ē", "é", "è", "ê", "ë"],
                "i": ["ī", "í", "ì", "î", "ï"],
                "o": ["ō", "ó", "ò", "ô", "ö", "ø", "œ"],
                "u": ["ū", "ú", "ù", "û", "ü"],
                "c": ["ç"], "n": ["ñ"], "s": ["ß"], "y": ["ÿ"],
            ]
            func row(_ s: String) -> [KeyDefinition] {
                s.map { c in .char(String(c), alternates: vowelAlternates[String(c)] ?? []) }
            }
            return [
                KeyboardRow(row("qwertyuiop")),
                KeyboardRow(row("asdfghjkl")),
                KeyboardRow([KeyDefinition(.shift, width: 1.5)] + row("zxcvbnm") + [KeyDefinition(.backspace, width: 1.5)]),
            ]
        case .ruRU:
            // Compact ЙЦУКЕН: rows of 11, 11 and 9 letters. Ё sits on long-press of Е, Ъ on Ь.
            let alternates: [String: [String]] = ["е": ["ё"], "ь": ["ъ"]]
            func row(_ s: String) -> [KeyDefinition] {
                s.map { c in .char(String(c), alternates: alternates[String(c)] ?? []) }
            }
            return [
                KeyboardRow(row("йцукенгшщзх")),
                KeyboardRow(row("фывапролджэ")),
                KeyboardRow([KeyDefinition(.shift, width: 1)] + row("ячсмитьбю") + [KeyDefinition(.backspace, width: 1)]),
            ]
        }
    }

    static func symbolRows(_ language: KeyboardLanguage) -> [KeyboardRow] {
        let wide = unitsWide(for: language)
        let side = (wide - 7) / 2
        return [
            KeyboardRow("1234567890".map { .char(String($0)) }),
            KeyboardRow(["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""].map { .char($0) }),
            KeyboardRow(
                [KeyDefinition(.page(.moreSymbols), label: "#+=", width: side)]
                + [".", ",", "?", "!", "'"].map { KeyDefinition(.character($0), label: $0, width: 1.4) }
                + [KeyDefinition(.backspace, width: side)]
            ),
        ]
    }

    static func moreSymbolRows(_ language: KeyboardLanguage) -> [KeyboardRow] {
        let wide = unitsWide(for: language)
        let side = (wide - 7) / 2
        let currency = language == .ruRU ? ["€", "£", "₽", "•"] : ["€", "£", "¥", "•"]
        return [
            KeyboardRow(["[", "]", "{", "}", "#", "%", "^", "*", "+", "="].map { .char($0) }),
            KeyboardRow((["_", "\\", "|", "~", "<", ">"] + currency).map { .char($0) }),
            KeyboardRow(
                [KeyDefinition(.page(.symbols), label: "123", width: side)]
                + [".", ",", "?", "!", "'"].map { KeyDefinition(.character($0), label: $0, width: 1.4) }
                + [KeyDefinition(.backspace, width: side)]
            ),
        ]
    }

    /// The bottom row, built on the letter row above it: the page key sits under shift, the emoji
    /// key under the first letter, the space bar spans whole letter keys, the full stop sits
    /// under the last letter and return under backspace. Every edge lines up with an edge in the
    /// row above (for every page, so the row doesn't move when the page changes).
    static func bottomRow(language: KeyboardLanguage, page: KeyboardPage, options: LayoutOptions, unitsWide: Double) -> KeyboardRow {
        // The width of shift and backspace on the letters page.
        let side: Double = language == .ruRU ? 1 : 1.5
        let pageKey: KeyDefinition = page == .letters
            ? KeyDefinition(.page(.symbols), label: "123", width: side)
            : KeyDefinition(.page(.letters), label: language == .ruRU ? "АБВ" : "ABC", width: side)
        let period = KeyDefinition(
            .period, label: ".", width: 1,
            alternates: options.isURLOrEmailField ? urlPeriodAlternates : periodAlternates
        )
        var keys: [KeyDefinition] = [pageKey]
        if options.needsNextKeyboardKey {
            keys.append(KeyDefinition(.nextKeyboard, width: 1))
        }
        keys.append(KeyDefinition(.emoji, width: 1))
        let used = keys.reduce(0) { $0 + $1.width } + period.width + side
        keys.append(KeyDefinition(.space, label: language.displayName, width: max(3, unitsWide - used)))
        keys.append(period)
        keys.append(KeyDefinition(.returnKey, width: side))
        return KeyboardRow(keys)
    }
}
