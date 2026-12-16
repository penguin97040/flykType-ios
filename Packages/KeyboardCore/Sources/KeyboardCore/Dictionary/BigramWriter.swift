import Foundation

/// Writes word pairs in the `.fkb` format. Used by tests and fixtures; the bundled models come from
/// `Tools/build_bigrams.py`, which follows the same rules, so both give the same bytes.
///
/// Ordering rules (the format leaves ties open, so these keep the output reproducible):
/// - A previous word is stored by its key form; nil is the start of a sentence (the empty key).
///   Pairs whose previous or next word has no key form on the language's layout are left out, as
///   are words whose display or key form is longer than 255 UTF-8 bytes.
/// - The same next word (by display form) after the same previous word keeps its highest score.
/// - Previous words: key-form bytes ascending. Each keeps at most 255 next words.
/// - Pairs of one previous word: score descending, then display bytes ascending.
/// - Next words (the word table): display bytes ascending, each display form once.
/// - String pool: each previous word's key form in order, then each next word's display form and
///   key form in order, each string written once and shared by every later use.
public enum BigramWriter {
    /// One input pair.
    public struct Pair: Hashable, Sendable {
        /// The previous word in any form, or nil for the start of a sentence.
        public var previous: String?
        /// The next word's display form.
        public var next: String
        /// The stored score, 1–255 (see `BigramModel.probability(forScore:)`).
        public var score: UInt8

        public init(_ previous: String?, _ next: String, score: UInt8) {
            self.previous = previous
            self.next = next
            self.score = score
        }

        public init(_ previous: String?, _ next: String, probability: Double) {
            self.init(previous, next, score: BigramModel.score(forProbability: probability))
        }
    }

    /// Builds the file bytes for `pairs` in `language`.
    public static func makeData(pairs: [Pair], language: KeyboardLanguage) -> Data {
        // Group by previous key form, keeping the best score per display form.
        var grouped: [[UInt8]: [[UInt8]: UInt8]] = [:]
        var keysOfWords: [[UInt8]: [UInt8]] = [:]
        for pair in pairs {
            let contextKey: [UInt8]
            if let previous = pair.previous {
                guard let key = KeyForm.make(previous, language: language) else { continue }
                contextKey = Array(key.utf8)
            } else {
                contextKey = []
            }
            guard contextKey.count <= 255, let nextKey = KeyForm.make(pair.next, language: language) else { continue }
            let display = Array(pair.next.utf8)
            let key = Array(nextKey.utf8)
            guard display.count <= 255, key.count <= 255 else { continue }
            keysOfWords[display] = key
            grouped[contextKey, default: [:]][display] = max(grouped[contextKey]?[display] ?? 0, max(pair.score, 1))
        }

        let contexts = grouped.keys.sorted { $0.lexicographicallyPrecedes($1) }
        var lists: [[([UInt8], UInt8)]] = []
        for context in contexts {
            let items = grouped[context]!.map { ($0.key, $0.value) }.sorted { a, b in
                if a.1 != b.1 { return a.1 > b.1 }
                return a.0.lexicographicallyPrecedes(b.0)
            }
            lists.append(Array(items.prefix(255)))
        }
        let words = Set(lists.flatMap { $0.map(\.0) }).sorted { $0.lexicographicallyPrecedes($1) }
        var wordIndex: [[UInt8]: Int] = [:]
        for (i, word) in words.enumerated() { wordIndex[word] = i }

        var pool: [UInt8] = []
        var poolOffsets: [[UInt8]: UInt32] = [:]
        func intern(_ bytes: [UInt8]) -> UInt32 {
            if let offset = poolOffsets[bytes] { return offset }
            let offset = UInt32(pool.count)
            pool.append(contentsOf: bytes)
            poolOffsets[bytes] = offset
            return offset
        }

        var contextTable: [UInt8] = []
        var pairTable: [UInt8] = []
        var wordTable: [UInt8] = []
        var pairCount = 0
        for (context, items) in zip(contexts, lists) {
            append(intern(context), to: &contextTable)
            contextTable.append(UInt8(context.count))
            contextTable.append(UInt8(items.count))
            contextTable += [0, 0]
            append(UInt32(pairCount), to: &contextTable)
            for (display, score) in items {
                append(UInt32(wordIndex[display]!) | UInt32(score) << 24, to: &pairTable)
                pairCount += 1
            }
        }
        for display in words {
            let key = keysOfWords[display]!
            append(intern(display), to: &wordTable)
            append(intern(key), to: &wordTable)
            wordTable.append(UInt8(display.count))
            wordTable.append(UInt8(key.count))
            wordTable += [0, 0]
        }

        let contextsOffset = FKB.headerSize
        let wordsOffset = contextsOffset + contextTable.count
        let pairsOffset = wordsOffset + wordTable.count
        let stringPoolOffset = pairsOffset + pairTable.count

        var out: [UInt8] = []
        out.reserveCapacity(stringPoolOffset + pool.count)
        out += FKB.magic
        for value in [Int(FKB.version), contexts.count, words.count, pairCount, contextsOffset, wordsOffset,
                      pairsOffset, stringPoolOffset, pool.count] {
            append(UInt32(value), to: &out)
        }
        var localeBytes = Array(language.rawValue.utf8.prefix(FKB.localeSize))
        localeBytes += [UInt8](repeating: 0, count: FKB.localeSize - localeBytes.count)
        out += localeBytes
        out += [UInt8](repeating: 0, count: FKB.headerSize - out.count)
        out += contextTable
        out += wordTable
        out += pairTable
        out += pool
        return Data(out)
    }

    /// Writes the file for `pairs` to `url`.
    public static func write(pairs: [Pair], language: KeyboardLanguage, to url: URL) throws {
        try makeData(pairs: pairs, language: language).write(to: url, options: .atomic)
    }

    private static func append(_ value: UInt32, to bytes: inout [UInt8]) {
        bytes.append(UInt8(value & 0xFF))
        bytes.append(UInt8((value >> 8) & 0xFF))
        bytes.append(UInt8((value >> 16) & 0xFF))
        bytes.append(UInt8((value >> 24) & 0xFF))
    }
}
