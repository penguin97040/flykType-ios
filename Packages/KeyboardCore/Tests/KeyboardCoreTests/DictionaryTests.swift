import CoreGraphics
import Foundation
import Testing
@testable import KeyboardCore

@Suite struct KeyFormTests {
    @Test func foldsEnglishDiacriticsAndDropsApostrophes() {
        #expect(KeyForm.make("whānau", language: .enNZ) == "whanau")
        #expect(KeyForm.make("Māori", language: .enNZ) == "maori")
        #expect(KeyForm.make("don't", language: .enNZ) == "dont")
        #expect(KeyForm.make("don’t", language: .enNZ) == "dont")
        #expect(KeyForm.make("well-known", language: .enNZ) == "wellknown")
        #expect(KeyForm.make("café", language: .enNZ) == "cafe")
        #expect(KeyForm.make("ÀÁÂÄÅĀ", language: .enNZ) == "aaaaaa")
        #expect(KeyForm.make("naïve", language: .enNZ) == "naive")
        #expect(KeyForm.make("Ærø", language: .enNZ) == "aero")
    }

    @Test func rejectsCharactersOffTheLayout() {
        #expect(KeyForm.make("covid19", language: .enNZ) == nil)
        #expect(KeyForm.make("e.g.", language: .enNZ) == nil)
        #expect(KeyForm.make("привет", language: .enNZ) == nil)
        #expect(KeyForm.make("hello", language: .ruRU) == nil)
        #expect(KeyForm.make("'", language: .enNZ) == nil)
        #expect(KeyForm.make("", language: .enNZ) == nil)
    }

    @Test func foldsRussianYoAndHardSign() {
        #expect(KeyForm.make("ёлка", language: .ruRU) == "елка")
        #expect(KeyForm.make("Объявление", language: .ruRU) == "обьявление")
        #expect(KeyForm.make("какой-то", language: .ruRU) == "какойто")
        // й is its own key and must not lose its breve.
        #expect(KeyForm.make("мой", language: .ruRU) == "мой")
        #expect(KeyForm.make("ЙОД", language: .ruRU) == "йод")
    }

    @Test func alphabetsFollowTheLayout() {
        #expect(String(KeyForm.alphabet(for: .enNZ)) == "qwertyuiopasdfghjklzxcvbnm")
        #expect(KeyForm.alphabet(for: .ruRU).count == 31)
        #expect(!KeyForm.alphabet(for: .ruRU).contains("ё"))
    }
}

@Suite struct WordDictionaryTests {
    let words: [DictionaryWriter.Word] = [
        .init("the", frequency: 255),
        .init("dont", frequency: 90),
        .init("don't", frequency: 200),
        .init("Māori", frequency: 150, flags: 4),
        .init("a", frequency: 250),
        .init("I", frequency: 240),
        .init("hello", frequency: 180),
        .init("help", frequency: 180),
        .init("bad1", frequency: 10),
        .init("damn", frequency: 60, flags: 2),
    ]

    @Test func writesTheHeaderAsSpecified() throws {
        let data = DictionaryWriter.makeData(words: words, language: .enNZ)
        let bytes = [UInt8](data)
        func u32(_ offset: Int) -> Int {
            Int(bytes[offset]) | Int(bytes[offset + 1]) << 8 | Int(bytes[offset + 2]) << 16 | Int(bytes[offset + 3]) << 24
        }
        #expect(Array(bytes[0..<4]) == Array("FKD1".utf8))
        #expect(u32(4) == 1)
        #expect(u32(8) == 9) // "bad1" has no key form
        #expect(u32(12) == 5)
        #expect(u32(16) == 64)
        #expect(u32(20) == 64 + 6 * 8)
        #expect(u32(24) == u32(20) + 9 * 12)
        #expect(u32(28) == u32(24) + 9 * 4)
        #expect(u32(28) + u32(32) == bytes.count)
        #expect(Array(bytes[36..<41]) == Array("en-NZ".utf8))
        #expect(bytes[41..<64].allSatisfy { $0 == 0 })
    }

    @Test func writerOutputIsReproducible() {
        let a = DictionaryWriter.makeData(words: words, language: .enNZ)
        let b = DictionaryWriter.makeData(words: words.reversed(), language: .enNZ)
        #expect(a == b)
    }

    @Test func readsEntriesGroupedByLengthMostFrequentFirst() throws {
        let dictionary = try WordDictionary(data: DictionaryWriter.makeData(words: words, language: .enNZ))
        #expect(dictionary.locale == "en-NZ")
        #expect(dictionary.wordCount == 9)
        #expect(dictionary.maxKeyLength == 5)
        #expect(dictionary.entries(withKeyLength: 1).map(\.display) == ["a", "I"])
        #expect(dictionary.entries(withKeyLength: 4).map(\.display) == ["don't", "help", "dont", "damn"])
        #expect(dictionary.entries(withKeyLength: 0).isEmpty)
        #expect(dictionary.entries(withKeyLength: 99).isEmpty)
        let maori = try #require(dictionary.entries(forKeyForm: "maori").first)
        #expect(maori.display == "Māori")
        #expect(maori.flags.contains(.hasCapitals))
        #expect(maori.flags.contains(.nzSpecific))
        #expect(dictionary.entries(forKeyForm: "damn").first?.flags.contains(.offensive) == true)
        #expect(dictionary.entry(at: dictionary.entryRange(forKeyLength: 1).upperBound - 1).flags.contains(.hasCapitals))
    }

    @Test func exactLookupFindsEveryFormSharingAKey() throws {
        let dictionary = try WordDictionary(data: DictionaryWriter.makeData(words: words, language: .enNZ))
        #expect(dictionary.entries(forKeyForm: "dont").map(\.display) == ["don't", "dont"])
        #expect(dictionary.entries(forKeyForm: "the").map(\.display) == ["the"])
        #expect(dictionary.entries(forKeyForm: "th").isEmpty)
        #expect(dictionary.entries(forKeyForm: "zzz").isEmpty)
        #expect(dictionary.entries(forKeyForm: "").isEmpty)
        #expect(dictionary.contains(keyForm: "hello"))
        #expect(dictionary.entries(matching: "maori", language: .enNZ).isEmpty)
        #expect(dictionary.entries(matching: "MĀORI", language: .enNZ).map(\.display) == ["Māori"])
    }

    @Test func mergesDuplicateDisplayForms() throws {
        let data = DictionaryWriter.makeData(words: [.init("kia", frequency: 10), .init("kia", frequency: 90, flags: 4)], language: .enNZ)
        let dictionary = try WordDictionary(data: data)
        #expect(dictionary.wordCount == 1)
        #expect(dictionary.entry(at: 0).frequency == 90)
        #expect(dictionary.entry(at: 0).flags == .nzSpecific)
    }

    @Test func opensAMemoryMappedFile() throws {
        let url = Fixtures.temporaryFolder().appendingPathComponent("ru-RU.fkd")
        try DictionaryWriter.write(words: Fixtures.dictionaryWords(for: .ruRU), language: .ruRU, to: url)
        let dictionary = try WordDictionary(contentsOf: url)
        #expect(dictionary.locale == "ru-RU")
        #expect(dictionary.entries(forKeyForm: "елка").map(\.display) == ["ёлка"])
        #expect(dictionary.entries(forKeyForm: "москва").map(\.display) == ["Москва"])
    }

    @Test func rejectsBadFiles() throws {
        let good = DictionaryWriter.makeData(words: words, language: .enNZ)
        #expect(throws: DictionaryError.tooSmall) { try WordDictionary(data: Data([1, 2, 3])) }
        var badMagic = good
        badMagic[0] = UInt8(ascii: "X")
        #expect(throws: DictionaryError.badMagic) { try WordDictionary(data: badMagic) }
        var badVersion = good
        badVersion[4] = 2
        #expect(throws: DictionaryError.unsupportedVersion(2)) { try WordDictionary(data: badVersion) }
        #expect(throws: DictionaryError.self) { try WordDictionary(data: good.prefix(good.count - 10)) }
        var badCount = good
        badCount[8] = 200
        #expect(throws: DictionaryError.self) { try WordDictionary(data: badCount) }
        var badEntry = good
        let entries = Int(good[20]) | Int(good[21]) << 8
        badEntry[entries] = 0xFF
        badEntry[entries + 1] = 0xFF
        #expect(throws: DictionaryError.self) { try WordDictionary(data: badEntry) }
        #expect(throws: DictionaryError.self) {
            try WordDictionary(contentsOf: URL(fileURLWithPath: "/nonexistent/flyk.fkd"))
        }
    }

    @Test func emptyWordListStillMakesAValidFile() throws {
        let dictionary = try WordDictionary(data: DictionaryWriter.makeData(words: [], language: .enNZ))
        #expect(dictionary.wordCount == 0)
        #expect(dictionary.entries(forKeyForm: "a").isEmpty)
    }

    /// Checks the bundled dictionaries if they have been generated.
    @Test func bundledDictionariesOpenIfPresent() throws {
        let assets = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Assets/Dictionaries")
        for language in KeyboardLanguage.allCases {
            let url = assets.appendingPathComponent("\(language.rawValue).fkd")
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let original = try Data(contentsOf: url)
            let dictionary = try WordDictionary(contentsOf: url)
            #expect(dictionary.locale == language.rawValue)
            #expect(dictionary.wordCount > 1000)

            // The Swift writer must agree byte for byte with the tool that made the file,
            // and the Swift key forms must match the file's.
            var words: [DictionaryWriter.Word] = []
            var keyFormMismatches: [String] = []
            for i in 0..<dictionary.wordCount {
                let entry = dictionary.entry(at: i)
                words.append(.init(entry.display, frequency: entry.frequency, flags: entry.flags.rawValue))
                if KeyForm.make(entry.display, language: language) != entry.keyForm, keyFormMismatches.count < 5 {
                    keyFormMismatches.append(entry.display)
                }
            }
            #expect(keyFormMismatches.isEmpty, "\(language): \(keyFormMismatches)")
            #expect(DictionaryWriter.makeData(words: words, language: language) == original, "\(language) rewrite differs")

            // Noisy taps on a sample of common words find the most frequent form of the word.
            let decoder = SpatialDecoder(dictionary: dictionary, language: language)
            let frames = Fixtures.frames(language)
            let pitch = SpatialDecoderTests.pitch(frames)
            var random = SeededRandom(seed: 3)
            var sample: [(String, String)] = []
            var seen = Set<String>()
            // Common words of 3 to 10 letters: every 23rd of the 230 most frequent at each length.
            for length in 3...10 {
                let range = dictionary.entryRange(forKeyLength: length)
                for index in stride(from: range.lowerBound, to: min(range.upperBound, range.lowerBound + 230), by: 23) {
                    let entry = dictionary.entry(at: index)
                    guard entry.flags.isEmpty, seen.insert(entry.keyForm).inserted else { continue }
                    sample.append((entry.keyForm, dictionary.entries(forKeyForm: entry.keyForm)[0].display))
                }
            }
            var hits = 0
            for (key, intended) in sample {
                let taps = key.map { c -> DecoderInput in
                    let p = Fixtures.centre(of: c, in: frames)!
                    return .point(CGPoint(x: p.x + random.gaussian(sigma: Double(pitch.width) * 0.25), y: p.y + random.gaussian(sigma: Double(pitch.height) * 0.2)))
                }
                if decoder.decode(taps, keyFrames: frames, maxResults: 3).first?.word == intended { hits += 1 }
            }
            let rate = Double(hits) / Double(max(1, sample.count))
            print("Bundled \(language): \(dictionary.wordCount) words, noisy top-1 \(String(format: "%.3f", rate)) over \(sample.count)")
            #expect(rate >= 0.9, "\(language) noisy top-1 \(rate)")
        }
    }

    /// Dropping one letter of a doubled pair is the most common slip; the word should still be offered.
    @Test func doubledLetterSlipsAreOfferedWithTheBundledDictionary() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Assets/Dictionaries/en-NZ.fkd")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let decoder = SpatialDecoder(dictionary: try WordDictionary(contentsOf: url), language: .enNZ)
        let frames = Fixtures.frames(.enNZ)
        for (typed, intended) in [("helo", "hello"), ("leter", "letter"), ("aple", "apple"), ("ofice", "office"), ("tomorow", "tomorrow")] {
            let words = decoder.decode(SpatialDecoderTests.taps(typed, frames: frames), keyFrames: frames, maxResults: 4).map(\.word)
            #expect(words.contains(intended), "\(typed) gave \(words)")
        }
    }
}
