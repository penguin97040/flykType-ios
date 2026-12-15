import Foundation

/// One emoji from `emoji.json`.
public struct Emoji: Hashable, Sendable, Decodable, Identifiable {
    /// The fully-qualified emoji sequence.
    public var character: String
    /// Emoji version it arrived in, for example "15.1".
    public var version: String
    /// Short name ("grinning face").
    public var name: String
    /// Search keywords per language code ("en", "ru").
    public var keywords: [String: [String]]
    /// Takes skin tones.
    public var takesSkinTones: Bool

    public var id: String { character }

    enum CodingKeys: String, CodingKey {
        case character = "e", version = "v", name = "n", keywords = "k", takesSkinTones = "t"
    }

    public init(character: String, version: String = "", name: String = "", keywords: [String: [String]] = [:], takesSkinTones: Bool = false) {
        self.character = character
        self.version = version
        self.name = name
        self.keywords = keywords
        self.takesSkinTones = takesSkinTones
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        character = try c.decode(String.self, forKey: .character)
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        keywords = try c.decodeIfPresent([String: [String]].self, forKey: .keywords) ?? [:]
        takesSkinTones = try c.decodeIfPresent(Bool.self, forKey: .takesSkinTones) ?? false
    }

    /// The five skin-tone variants, light to dark. Empty if the emoji doesn't take skin tones.
    public var skinToneVariants: [String] {
        guard takesSkinTones else { return [] }
        return SkinTone.allCases.map { $0.apply(to: character) }
    }
}

/// The five skin-tone modifiers (U+1F3FB–U+1F3FF).
public enum SkinTone: Int, CaseIterable, Codable, Sendable {
    case light = 0, mediumLight, medium, mediumDark, dark

    public var modifier: Unicode.Scalar { Unicode.Scalar(0x1F3FB + UInt32(rawValue))! }

    /// Applies this tone to an emoji sequence.
    ///
    /// The modifier goes after each person in the sequence (each part of a ZWJ sequence that
    /// starts with a modifier base, except a handshake joining two people), replacing any
    /// emoji presentation selector there. If no part is recognised as a base, it goes after the
    /// first scalar. Variants the system font can't draw should be hidden with `EmojiSupport`.
    public func apply(to emoji: String) -> String {
        let zwj: Unicode.Scalar = "\u{200D}"
        let vs16: Unicode.Scalar = "\u{FE0F}"
        let modifiers = 0x1F3FB...0x1F3FF
        // Remove any tone already present.
        let scalars = emoji.unicodeScalars.filter { !modifiers.contains(Int($0.value)) }
        var parts: [[Unicode.Scalar]] = [[]]
        for s in scalars {
            if s == zwj { parts.append([]) } else { parts[parts.count - 1].append(s) }
        }
        let handshake: Unicode.Scalar = "\u{1F91D}"
        var applied = false
        for i in parts.indices {
            guard let first = parts[i].first else { continue }
            let isJoiningHandshake = first == handshake && parts.count > 1 && i > 0 && i < parts.count - 1
            if first.properties.isEmojiModifierBase && !isJoiningHandshake {
                var part = [first, modifier]
                part += parts[i].dropFirst().drop { $0 == vs16 }
                parts[i] = part
                applied = true
            }
        }
        if !applied, var part = parts.first, let first = part.first {
            part = [first, modifier] + part.dropFirst().drop { $0 == vs16 }
            parts[0] = part
        }
        var out = String.UnicodeScalarView()
        for (i, part) in parts.enumerated() {
            if i > 0 { out.append(zwj) }
            out.append(contentsOf: part)
        }
        return String(out)
    }
}

/// A named group of emojis ("Smileys & emotion").
public struct EmojiGroup: Hashable, Sendable, Decodable, Identifiable {
    public var id: String
    /// Name per language code.
    public var name: [String: String]
    public var emojis: [Emoji]

    public func name(for language: KeyboardLanguage) -> String {
        name[language.emojiCode] ?? name["en"] ?? id
    }
}

extension KeyboardLanguage {
    /// Language code used in the emoji file.
    public var emojiCode: String {
        switch self {
        case .enNZ: "en"
        case .ruRU: "ru"
        }
    }
}

/// The emoji list from `emoji.json`, with search.
public final class EmojiCatalogue: Sendable {
    public let emojiVersion: String
    public let groups: [EmojiGroup]
    /// Every emoji in file order.
    public let all: [Emoji]
    private let index: [SearchEntry]

    private struct FileContents: Decodable {
        var emojiVersion: String
        var groups: [EmojiGroup]
    }

    private struct SearchEntry: Sendable {
        var position: Int
        var nameWords: [String]
        var name: String
        /// Normalised keywords per language code.
        var keywords: [String: [String]]
    }

    public convenience init(contentsOf url: URL) throws {
        try self.init(data: Data(contentsOf: url))
    }

    public init(data: Data) throws {
        let contents = try JSONDecoder().decode(FileContents.self, from: data)
        emojiVersion = contents.emojiVersion
        groups = contents.groups
        all = contents.groups.flatMap(\.emojis)
        index = all.enumerated().map { position, emoji in
            let name = Self.normalise(emoji.name)
            return SearchEntry(
                position: position,
                nameWords: name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init),
                name: name,
                keywords: emoji.keywords.mapValues { $0.map(Self.normalise) }
            )
        }
    }

    /// Emojis matching `query`, best first. Every word of the query must match the start of a
    /// name word or keyword (in either language); keywords in `language` rank higher.
    public func search(_ query: String, language: KeyboardLanguage, limit: Int = 60) -> [Emoji] {
        let terms = Self.normalise(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return [] }
        let preferred = language.emojiCode
        var scored: [(score: Int, position: Int)] = []
        for entry in index {
            var total = 0
            var matchedAll = true
            for term in terms {
                let score = Self.score(term: term, entry: entry, preferred: preferred)
                if score == 0 { matchedAll = false; break }
                total += score
            }
            if matchedAll {
                if entry.name == terms.joined(separator: " ") { total += 50 }
                scored.append((total, entry.position))
            }
        }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.position < $1.position }
        return scored.prefix(limit).map { all[$0.position] }
    }

    private static func score(term: String, entry: SearchEntry, preferred: String) -> Int {
        var best = 0
        for word in entry.nameWords {
            if word == term { best = max(best, 30) } else if word.hasPrefix(term) { best = max(best, 20) }
        }
        for (code, keywords) in entry.keywords {
            let bonus = code == preferred ? 5 : 0
            for keyword in keywords {
                if keyword == term {
                    best = max(best, 25 + bonus)
                } else if keyword.hasPrefix(term) {
                    best = max(best, 15 + bonus)
                } else if term.count >= 3, keyword.split(separator: " ").contains(where: { $0.hasPrefix(term) }) {
                    best = max(best, 10 + bonus)
                }
            }
        }
        if best == 0, term.count >= 3, entry.name.contains(term) { best = 5 }
        return best
    }

    /// Lowercase with diacritics removed (and ё read as е), for matching.
    static func normalise(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "ё", with: "е")
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
