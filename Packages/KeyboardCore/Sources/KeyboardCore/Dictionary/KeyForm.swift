import Foundation

/// Builds the "key form" of a word: the letters you would tap to type it.
///
/// The key form is lowercased, has diacritics folded onto the base key
/// (`ā → a`, `é → e`, `ё → е`, `ъ → ь`) and drops apostrophes and hyphens
/// (`don't → dont`). Every remaining character must be a letter key on the
/// language's layout, otherwise the word has no key form.
public enum KeyForm {
    /// Characters dropped from words before matching (apostrophes and hyphens).
    public static let droppedCharacters: Set<Character> = ["'", "\u{2019}", "\u{02BC}", "\u{2018}", "-", "\u{2010}", "\u{2011}"]

    /// Letters that do not decompose under Unicode normalisation but still belong on a base key.
    static let specialFolds: [Character: String] = [
        "æ": "ae", "œ": "oe", "ß": "ss", "ø": "o", "ł": "l", "đ": "d", "ı": "i",
        "ё": "е", "ъ": "ь",
    ]

    /// The letter keys of a language in layout order (top row first, left to right).
    public static func alphabet(for language: KeyboardLanguage) -> [Character] {
        Cache.alphabets[language] ?? []
    }

    /// The key form of `word`, or nil if it contains anything other than letters on the layout.
    public static func make(_ word: String, language: KeyboardLanguage) -> String? {
        let letters = Cache.letterSets[language] ?? []
        var result = ""
        result.reserveCapacity(word.utf8.count)
        for character in word.lowercased() {
            if droppedCharacters.contains(character) { continue }
            if letters.contains(character) {
                result.append(character)
                continue
            }
            if let folded = specialFolds[character], folded.allSatisfy(letters.contains) {
                result += folded
                continue
            }
            // Strip combining marks: "ā" is "a" plus a macron once decomposed.
            let base = String(character).decomposedStringWithCanonicalMapping.unicodeScalars
                .filter { !$0.properties.isDiacriticOrCombining }
            let baseString = String(String.UnicodeScalarView(base))
            guard !baseString.isEmpty else { continue }
            for b in baseString {
                if letters.contains(b) {
                    result.append(b)
                } else if let folded = specialFolds[b], folded.allSatisfy(letters.contains) {
                    result += folded
                } else {
                    return nil
                }
            }
        }
        return result.isEmpty ? nil : result
    }

    /// Folds one typed letter onto its key, for example `ā → a`. Nil if it isn't on the layout.
    public static func keyLetter(for character: Character, language: KeyboardLanguage) -> Character? {
        guard let form = make(String(character), language: language), form.count == 1 else { return nil }
        return form.first
    }

    private enum Cache {
        static let alphabets: [KeyboardLanguage: [Character]] = {
            var result: [KeyboardLanguage: [Character]] = [:]
            for language in KeyboardLanguage.allCases {
                var letters: [Character] = []
                for row in LayoutProvider.letterRows(language) {
                    for key in row.keys where key.isLetter {
                        if case .character(let c) = key.kind, let ch = c.first, !letters.contains(ch) {
                            letters.append(ch)
                        }
                    }
                }
                result[language] = letters
            }
            return result
        }()

        static let letterSets: [KeyboardLanguage: Set<Character>] = alphabets.mapValues(Set.init)
    }
}

extension Unicode.Scalar.Properties {
    /// True for combining marks (accents, macrons, breves and similar).
    var isDiacriticOrCombining: Bool {
        switch generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: true
        default: false
        }
    }
}
