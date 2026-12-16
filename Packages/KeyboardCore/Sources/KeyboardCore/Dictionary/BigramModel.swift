import Foundation

/// Fixed numbers of the `.fkb` format (see docs/ARCHITECTURE.md, "Word-pair file").
enum FKB {
    static let magic: [UInt8] = Array("FKB1".utf8)
    static let version: UInt32 = 1
    static let headerSize = 64
    static let contextSize = 12
    static let wordSize = 12
    static let pairSize = 4
    static let localeOffset = 40
    static let localeSize = 16
    /// Scores are log10(probability) in steps of 1/51 of a power of ten; 255 is certain.
    static let stepsPerDecade = 51.0
    /// Word numbers use the low 24 bits of a pair; the score is the top 8.
    static let maxWords = 1 << 24
}

/// A likely next word, from the word-pair model.
public struct BigramPrediction: Hashable, Sendable {
    /// The word as shown to the user ("I", "don't", "Māori").
    public var word: String
    /// The folded form that is matched against taps ("i", "dont", "maori").
    public var keyForm: String
    /// How often this word followed the previous word in the corpus, from 0 to 1.
    /// Stored on a logarithmic scale, so it is accurate to about 5%.
    public var score: Double
}

/// The bundled word-pair (bigram) model for one language, in the `.fkb` format, opened without
/// parsing.
///
/// For each previous word (by key form, so case, accents and apostrophes don't matter) it holds
/// the few words most likely to come next, best first, with how likely each one is. The empty
/// previous word stands for the start of a sentence.
public final class BigramModel: @unchecked Sendable {
    let storage: DictionaryStorage
    /// Locale written in the header, for example "en-NZ".
    public let locale: String
    public let language: KeyboardLanguage
    /// Number of previous words (including the start of a sentence, if present).
    public let contextCount: Int
    /// Number of different next words.
    public let wordCount: Int
    public let pairCount: Int
    let contextsOffset: Int
    let wordsOffset: Int
    let pairsOffset: Int
    let stringPoolOffset: Int
    let stringPoolSize: Int

    /// Opens a word-pair file by memory-mapping it.
    public convenience init(contentsOf url: URL) throws {
        try self.init(storage: DictionaryStorage(mapping: url))
    }

    /// Opens a word-pair file held in memory.
    public convenience init(data: Data) throws {
        try self.init(storage: DictionaryStorage(copying: data))
    }

    init(storage: DictionaryStorage) throws {
        self.storage = storage
        let size = storage.bytes.count
        guard size >= FKB.headerSize else { throw DictionaryError.tooSmall }
        guard Array(storage.bytes[0..<4]) == FKB.magic else { throw DictionaryError.badMagic }
        let version = storage.u32(4)
        guard version == FKB.version else { throw DictionaryError.unsupportedVersion(version) }

        contextCount = Int(storage.u32(8))
        wordCount = Int(storage.u32(12))
        pairCount = Int(storage.u32(16))
        contextsOffset = Int(storage.u32(20))
        wordsOffset = Int(storage.u32(24))
        pairsOffset = Int(storage.u32(28))
        stringPoolOffset = Int(storage.u32(32))
        stringPoolSize = Int(storage.u32(36))

        let localeBytes = storage.bytes[FKB.localeOffset..<(FKB.localeOffset + FKB.localeSize)].prefix { $0 != 0 }
        locale = String(decoding: localeBytes, as: UTF8.self)
        guard let language = KeyboardLanguage(rawValue: locale) else {
            throw DictionaryError.corrupt("unknown language \(locale)")
        }
        self.language = language

        func check(_ offset: Int, _ length: Int, _ what: String) throws {
            guard offset >= FKB.headerSize, length >= 0, offset <= size, length <= size - offset else {
                throw DictionaryError.corrupt("\(what) is outside the file")
            }
        }
        guard contextCount < 50_000_000, wordCount < FKB.maxWords, pairCount < 50_000_000 else {
            throw DictionaryError.corrupt("header values out of range")
        }
        try check(contextsOffset, contextCount * FKB.contextSize, "context table")
        try check(wordsOffset, wordCount * FKB.wordSize, "word table")
        try check(pairsOffset, pairCount * FKB.pairSize, "pair table")
        try check(stringPoolOffset, stringPoolSize, "string pool")

        // Every string must sit inside the pool, every pair range inside the pair table, and the
        // previous words must be in strictly increasing byte order for the binary search.
        var previousKey: UnsafeRawBufferPointer?
        for i in 0..<contextCount {
            let base = contextsOffset + i * FKB.contextSize
            let keyOffset = Int(storage.u32(base))
            let keyLength = Int(storage.u8(base + 4))
            let count = Int(storage.u8(base + 5))
            let first = Int(storage.u32(base + 8))
            guard keyOffset + keyLength <= stringPoolSize else {
                throw DictionaryError.corrupt("previous word \(i) points outside the string pool")
            }
            guard count > 0, first <= pairCount, count <= pairCount - first else {
                throw DictionaryError.corrupt("previous word \(i) has pairs outside the pair table")
            }
            let start = stringPoolOffset + keyOffset
            let key = UnsafeRawBufferPointer(rebasing: storage.bytes[start..<(start + keyLength)])
            if let previousKey, Self.compare(previousKey, key) >= 0 {
                throw DictionaryError.corrupt("previous words are out of order at \(i)")
            }
            previousKey = key
        }
        for i in 0..<wordCount {
            let base = wordsOffset + i * FKB.wordSize
            let displayOffset = Int(storage.u32(base))
            let keyOffset = Int(storage.u32(base + 4))
            let displayLength = Int(storage.u8(base + 8))
            let keyLength = Int(storage.u8(base + 9))
            guard displayOffset + displayLength <= stringPoolSize, keyOffset + keyLength <= stringPoolSize,
                  displayLength > 0, keyLength > 0 else {
                throw DictionaryError.corrupt("next word \(i) points outside the string pool")
            }
        }
        for i in 0..<pairCount {
            guard Int(storage.u32(pairsOffset + i * FKB.pairSize) & 0xFF_FFFF) < wordCount else {
                throw DictionaryError.corrupt("pair \(i) names a word that doesn't exist")
            }
        }
    }

    /// The likely next words after `previous`, best first.
    ///
    /// - Parameters:
    ///   - previous: the word before the one being typed, in any case, with or without accents
    ///     and apostrophes ("I", "don't", "dont", "Māori"). Nil means the start of a sentence.
    ///     Strip punctuation first: a word with characters off the layout has no predictions.
    ///   - limit: the most words to return.
    public func predictions(after previous: String?, limit: Int = 8) -> [BigramPrediction] {
        guard limit > 0, let context = contextIndex(for: previous) else { return [] }
        let (first, count) = pairRange(ofContext: context)
        return (first..<(first + min(count, limit))).map(prediction(atPair:))
    }

    /// How likely `next` is to follow `previous` (nil for the start of a sentence), from 0 to 1,
    /// or nil if the model doesn't have the pair.
    ///
    /// `next` is matched against the display forms ignoring case ("i" finds "I"). If no display
    /// form matches, it is taken as a key form, so "dont" finds "don't" and "maori" finds "Māori".
    public func score(of next: String, after previous: String?) -> Double? {
        guard let context = contextIndex(for: previous) else { return nil }
        let (first, count) = pairRange(ofContext: context)
        let lowered = next.lowercased()
        for pair in first..<(first + count) where display(ofWord: word(atPair: pair)).lowercased() == lowered {
            return Self.probability(forScore: score(atPair: pair))
        }
        guard let key = KeyForm.make(next, language: language) else { return nil }
        let target = Array(key.utf8)
        for pair in first..<(first + count) where Self.compare(keyBytes(ofWord: word(atPair: pair)), target) == 0 {
            return Self.probability(forScore: score(atPair: pair))
        }
        return nil
    }

    /// The probability a stored score stands for: 255 is 1, and each step down is 1/51 of a power
    /// of ten (so 1 is about 0.00001).
    public static func probability(forScore score: UInt8) -> Double {
        pow(10, (Double(score) - 255) / FKB.stepsPerDecade)
    }

    /// The stored score for a probability (the inverse of `probability(forScore:)`), from 1 to 255.
    public static func score(forProbability probability: Double) -> UInt8 {
        guard probability > 0, probability.isFinite else { return 1 }
        let value = (255 + FKB.stepsPerDecade * log10(probability)).rounded()
        return UInt8(max(1, min(255, value)))
    }

    // MARK: - Reading the tables

    /// The context number for `previous`, or nil if the model has no pairs after it.
    func contextIndex(for previous: String?) -> Int? {
        let key: String
        if let previous {
            guard let made = KeyForm.make(previous, language: language) else { return nil }
            key = made
        } else {
            key = ""
        }
        let target = Array(key.utf8)
        var low = 0
        var high = contextCount
        while low < high {
            let mid = (low + high) / 2
            let order = Self.compare(contextKeyBytes(mid), target)
            if order == 0 { return mid }
            if order < 0 { low = mid + 1 } else { high = mid }
        }
        return nil
    }

    func contextKeyBytes(_ index: Int) -> UnsafeRawBufferPointer {
        let base = contextsOffset + index * FKB.contextSize
        let start = stringPoolOffset + Int(storage.u32(base))
        return UnsafeRawBufferPointer(rebasing: storage.bytes[start..<(start + Int(storage.u8(base + 4)))])
    }

    /// The key form of a previous word ("" for the start of a sentence).
    func contextKey(_ index: Int) -> String {
        String(decoding: contextKeyBytes(index), as: UTF8.self)
    }

    func pairRange(ofContext index: Int) -> (first: Int, count: Int) {
        let base = contextsOffset + index * FKB.contextSize
        return (Int(storage.u32(base + 8)), Int(storage.u8(base + 5)))
    }

    func word(atPair pair: Int) -> Int {
        Int(storage.u32(pairsOffset + pair * FKB.pairSize) & 0xFF_FFFF)
    }

    func score(atPair pair: Int) -> UInt8 {
        UInt8(storage.u32(pairsOffset + pair * FKB.pairSize) >> 24)
    }

    func prediction(atPair pair: Int) -> BigramPrediction {
        let word = word(atPair: pair)
        return BigramPrediction(word: display(ofWord: word), keyForm: String(decoding: keyBytes(ofWord: word), as: UTF8.self),
                                score: Self.probability(forScore: score(atPair: pair)))
    }

    func display(ofWord index: Int) -> String {
        let base = wordsOffset + index * FKB.wordSize
        let start = stringPoolOffset + Int(storage.u32(base))
        return String(decoding: UnsafeRawBufferPointer(rebasing: storage.bytes[start..<(start + Int(storage.u8(base + 8)))]), as: UTF8.self)
    }

    func keyBytes(ofWord index: Int) -> UnsafeRawBufferPointer {
        let base = wordsOffset + index * FKB.wordSize
        let start = stringPoolOffset + Int(storage.u32(base + 4))
        return UnsafeRawBufferPointer(rebasing: storage.bytes[start..<(start + Int(storage.u8(base + 9)))])
    }

    /// Byte-wise comparison: negative, zero or positive.
    static func compare<A: Collection<UInt8>, B: Collection<UInt8>>(_ a: A, _ b: B) -> Int {
        var i = a.makeIterator()
        var j = b.makeIterator()
        while true {
            switch (i.next(), j.next()) {
            case (nil, nil): return 0
            case (nil, _): return -1
            case (_, nil): return 1
            case let (x?, y?) where x != y: return x < y ? -1 : 1
            default: continue
            }
        }
    }
}
