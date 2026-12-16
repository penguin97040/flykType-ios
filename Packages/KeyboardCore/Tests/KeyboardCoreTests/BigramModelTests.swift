import Foundation
import Testing
@testable import KeyboardCore

@Suite struct BigramModelTests {
    let pairs: [BigramWriter.Pair] = [
        .init(nil, "I", probability: 0.16),
        .init(nil, "the", probability: 0.05),
        .init(nil, "kia", probability: 0.001),
        .init("thank", "you", probability: 0.8),
        .init("thank", "goodness", probability: 0.01),
        .init("I", "think", probability: 0.05),
        .init("I", "don't", probability: 0.1),
        .init("I", "am", probability: 0.02),
        .init("kia", "ora", probability: 0.9),
        .init("te", "reo", probability: 0.3),
        .init("reo", "Māori", probability: 0.6),
        .init("covid19", "is", probability: 0.5), // no key form: left out
        .init("I", "4got", probability: 0.5),     // no key form: left out
    ]

    func model() throws -> BigramModel {
        try BigramModel(data: BigramWriter.makeData(pairs: pairs, language: .enNZ))
    }

    @Test func writesTheHeaderAsSpecified() {
        let bytes = [UInt8](BigramWriter.makeData(pairs: pairs, language: .enNZ))
        func u32(_ offset: Int) -> Int {
            Int(bytes[offset]) | Int(bytes[offset + 1]) << 8 | Int(bytes[offset + 2]) << 16 | Int(bytes[offset + 3]) << 24
        }
        #expect(Array(bytes[0..<4]) == Array("FKB1".utf8))
        #expect(u32(4) == 1)
        #expect(u32(8) == 6)   // start, i, kia, reo, te, thank
        #expect(u32(12) == 11) // I, Māori, am, don't, goodness, kia, ora, reo, the, think, you
        #expect(u32(16) == 11)
        #expect(u32(20) == 64)
        #expect(u32(24) == 64 + 6 * 12)
        #expect(u32(28) == u32(24) + u32(12) * 12)
        #expect(u32(32) == u32(28) + 11 * 4)
        #expect(u32(32) + u32(36) == bytes.count)
        #expect(Array(bytes[40..<45]) == Array("en-NZ".utf8))
        #expect(bytes[45..<64].allSatisfy { $0 == 0 })
    }

    @Test func writerOutputIsReproducible() {
        let a = BigramWriter.makeData(pairs: pairs, language: .enNZ)
        let b = BigramWriter.makeData(pairs: pairs.reversed(), language: .enNZ)
        #expect(a == b)
    }

    @Test func predictsNextWordsBestFirst() throws {
        let model = try model()
        #expect(model.locale == "en-NZ")
        #expect(model.language == .enNZ)
        #expect(model.predictions(after: "thank").map(\.word) == ["you", "goodness"])
        #expect(model.predictions(after: "I").map(\.word) == ["don't", "think", "am"])
        #expect(model.predictions(after: "I", limit: 2).map(\.word) == ["don't", "think"])
        #expect(model.predictions(after: "I", limit: 0).isEmpty)
        #expect(model.predictions(after: "reo").first?.word == "Māori")
        #expect(model.predictions(after: "reo").first?.keyForm == "maori")
        let you = try #require(model.predictions(after: "thank").first)
        #expect(abs(you.score - 0.8) < 0.8 * 0.05)
        #expect(model.predictions(after: "zebra").isEmpty)
        #expect(model.predictions(after: "covid19").isEmpty)
        #expect(model.predictions(after: "").isEmpty)
    }

    @Test func predictsTheFirstWordOfASentence() throws {
        let model = try model()
        #expect(model.predictions(after: nil).map(\.word) == ["I", "the", "kia"])
        #expect(try #require(model.score(of: "I", after: nil)) > 0.1)
        #expect(model.score(of: "ora", after: nil) == nil)
    }

    @Test func previousWordIgnoresCaseAccentsAndApostrophes() throws {
        let model = try model()
        let expected = model.predictions(after: "thank")
        #expect(!expected.isEmpty)
        #expect(model.predictions(after: "Thank") == expected)
        #expect(model.predictions(after: "THANK") == expected)
        #expect(model.predictions(after: "i") == model.predictions(after: "I"))
        #expect(model.predictions(after: "Kia") == model.predictions(after: "kia"))
        #expect(model.predictions(after: "rēo") == model.predictions(after: "reo"))
    }

    @Test func scoresPairsByDisplayOrKeyForm() throws {
        let model = try model()
        let you = try #require(model.score(of: "you", after: "thank"))
        #expect(abs(you - 0.8) < 0.8 * 0.05)
        #expect(model.score(of: "You", after: "Thank") == you)
        #expect(model.score(of: "don't", after: "I") == model.score(of: "dont", after: "i"))
        #expect(model.score(of: "DON'T", after: "I") != nil)
        #expect(model.score(of: "maori", after: "reo") == model.score(of: "Māori", after: "reo"))
        #expect(try #require(model.score(of: "you", after: "thank")) > (model.score(of: "goodness", after: "thank") ?? 1))
        #expect(model.score(of: "me", after: "thank") == nil)
        #expect(model.score(of: "you", after: "zebra") == nil)
        #expect(model.score(of: "4got", after: "I") == nil)
    }

    @Test func scoresRoundTripThroughTheLogScale() {
        #expect(BigramModel.score(forProbability: 1) == 255)
        #expect(BigramModel.score(forProbability: 0.1) == 204)
        #expect(BigramModel.score(forProbability: 0) == 1)
        #expect(BigramModel.score(forProbability: 1e-9) == 1)
        #expect(BigramModel.probability(forScore: 255) == 1)
        for probability in [0.9, 0.5, 0.123, 0.01, 0.0005] {
            let back = BigramModel.probability(forScore: BigramModel.score(forProbability: probability))
            #expect(abs(back - probability) / probability < 0.025)
        }
    }

    @Test func russianFoldsYoAndHardSign() throws {
        let data = BigramWriter.makeData(pairs: [
            .init("ещё", "раз", probability: 0.1),
            .init("подъезд", "дома", probability: 0.2),
            .init("доброе", "утро", probability: 0.5),
            .init(nil, "Я", probability: 0.2),
        ], language: .ruRU)
        let model = try BigramModel(data: data)
        #expect(model.language == .ruRU)
        #expect(model.predictions(after: "еще").map(\.word) == ["раз"])
        #expect(model.predictions(after: "ЕЩЁ").map(\.word) == ["раз"])
        #expect(model.predictions(after: "подьезд").map(\.word) == ["дома"])
        #expect(model.score(of: "УТРО", after: "Доброе") != nil)
        #expect(model.predictions(after: nil).map(\.word) == ["Я"])
    }

    @Test func opensAMemoryMappedFile() throws {
        let url = Fixtures.temporaryFolder().appendingPathComponent("en-NZ.fkb")
        try BigramWriter.write(pairs: pairs, language: .enNZ, to: url)
        let model = try BigramModel(contentsOf: url)
        #expect(model.predictions(after: "kia").map(\.word) == ["ora"])
    }

    @Test func emptyModelStillMakesAValidFile() throws {
        let model = try BigramModel(data: BigramWriter.makeData(pairs: [], language: .enNZ))
        #expect(model.contextCount == 0)
        #expect(model.predictions(after: nil).isEmpty)
        #expect(model.score(of: "a", after: "the") == nil)
    }

    @Test func rejectsBadFiles() throws {
        let good = BigramWriter.makeData(pairs: pairs, language: .enNZ)
        func u32(_ data: Data, _ offset: Int) -> Int {
            Int(data[offset]) | Int(data[offset + 1]) << 8 | Int(data[offset + 2]) << 16 | Int(data[offset + 3]) << 24
        }
        func setU32(_ data: inout Data, _ offset: Int, _ value: UInt32) {
            for i in 0..<4 { data[offset + i] = UInt8((value >> (8 * UInt32(i))) & 0xFF) }
        }
        #expect(throws: Never.self) { try BigramModel(data: good) }
        #expect(throws: DictionaryError.tooSmall) { try BigramModel(data: Data([1, 2, 3])) }
        #expect(throws: DictionaryError.tooSmall) { try BigramModel(data: good.prefix(63)) }

        var badMagic = good
        badMagic[3] = UInt8(ascii: "D")
        #expect(throws: DictionaryError.badMagic) { try BigramModel(data: badMagic) }
        // A dictionary is not a word-pair file.
        #expect(throws: DictionaryError.badMagic) {
            try BigramModel(data: DictionaryWriter.makeData(words: [.init("the", frequency: 1)], language: .enNZ))
        }
        var badVersion = good
        badVersion[4] = 2
        #expect(throws: DictionaryError.unsupportedVersion(2)) { try BigramModel(data: badVersion) }
        var badLocale = good
        badLocale[40] = UInt8(ascii: "x")
        #expect(throws: DictionaryError.self) { try BigramModel(data: badLocale) }

        // Truncated anywhere after the header.
        for cut in stride(from: 64, to: good.count, by: 7) {
            #expect(throws: DictionaryError.self) { try BigramModel(data: good.prefix(cut)) }
        }

        // Counts and offsets that run off the end.
        for (field, value) in [(8, UInt32(1000)), (12, 1000), (16, 1000), (20, 0xFFFF_FFF0), (24, 3), (28, UInt32(good.count)), (32, 0xFFFF_FFFF), (36, 100_000)] {
            var bad = good
            setU32(&bad, field, value)
            #expect(throws: DictionaryError.self, "header field \(field)") { try BigramModel(data: bad) }
        }

        let contexts = u32(good, 20)
        let words = u32(good, 24)
        let pairsAt = u32(good, 28)

        // A previous word whose string runs out of the pool.
        var badContextString = good
        setU32(&badContextString, contexts + 12, 0xFFFF_FF00)
        #expect(throws: DictionaryError.self) { try BigramModel(data: badContextString) }
        // A previous word whose pairs run past the pair table.
        var badPairRange = good
        setU32(&badPairRange, contexts + 12 + 8, 10)
        #expect(throws: DictionaryError.self) { try BigramModel(data: badPairRange) }
        var noPairs = good
        noPairs[contexts + 5] = 0
        #expect(throws: DictionaryError.self) { try BigramModel(data: noPairs) }
        // Previous words out of order (swap the first two key references).
        var unordered = good
        for i in 0..<8 { unordered.swapAt(contexts + i, contexts + 12 + i) }
        #expect(throws: DictionaryError.self) { try BigramModel(data: unordered) }
        // A next word outside the pool.
        var badWord = good
        setU32(&badWord, words, 0x7FFF_FFFF)
        #expect(throws: DictionaryError.self) { try BigramModel(data: badWord) }
        // A pair naming a word that doesn't exist.
        var badPair = good
        setU32(&badPair, pairsAt, 0xFF00_0000 | 0x00FF_FFFF)
        #expect(throws: DictionaryError.self) { try BigramModel(data: badPair) }

        #expect(throws: DictionaryError.self) {
            try BigramModel(contentsOf: URL(fileURLWithPath: "/nonexistent/flyk.fkb"))
        }
    }

    /// Random damage to a valid file must never crash: it either opens or is rejected.
    @Test func survivesRandomDamage() {
        let good = BigramWriter.makeData(pairs: pairs, language: .enNZ)
        var random = SeededRandom(seed: 7)
        for _ in 0..<2000 {
            var bad = good
            for _ in 0..<Int.random(in: 1...4, using: &random) {
                bad[Int.random(in: 0..<bad.count, using: &random)] = UInt8.random(in: 0...255, using: &random)
            }
            guard let model = try? BigramModel(data: bad) else { continue }
            for previous in [nil, "thank", "I", "kia", "reo", "te", "zebra"] as [String?] {
                for prediction in model.predictions(after: previous, limit: 300) {
                    _ = model.score(of: prediction.word, after: previous)
                }
                _ = model.score(of: "you", after: previous)
            }
        }
    }

    // MARK: - Bundled files

    static let bigramFolder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Assets/Bigrams")

    /// Checks the bundled models if they have been generated: they open, the Swift writer agrees
    /// with the Python tool byte for byte, and every next word is in the dictionary and not
    /// offensive.
    @Test func bundledModelsOpenAndMatchTheWriter() throws {
        let dictionaries = Self.bigramFolder.deletingLastPathComponent().appendingPathComponent("Dictionaries")
        for language in KeyboardLanguage.allCases {
            let url = Self.bigramFolder.appendingPathComponent("\(language.rawValue).fkb")
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let original = try Data(contentsOf: url)
            let model = try BigramModel(contentsOf: url)
            #expect(model.language == language)
            #expect(model.contextCount > 1000)
            #expect(original.count < 3 * 1024 * 1024)

            let dictionary = try WordDictionary(contentsOf: dictionaries.appendingPathComponent("\(language.rawValue).fkd"))
            var rebuilt: [BigramWriter.Pair] = []
            var problems: [String] = []
            for context in 0..<model.contextCount {
                let key = model.contextKey(context)
                let (first, count) = model.pairRange(ofContext: context)
                #expect(count <= 8)
                for pair in first..<(first + count) {
                    let word = model.display(ofWord: model.word(atPair: pair))
                    rebuilt.append(.init(key.isEmpty ? nil : key, word, score: model.score(atPair: pair)))
                    let entry = dictionary.entries(matching: word, language: language).first { $0.display == word }
                    if problems.count < 5, entry == nil || entry!.flags.contains(.offensive) {
                        problems.append(word)
                    }
                }
            }
            #expect(problems.isEmpty, "\(language): \(problems)")
            #expect(BigramWriter.makeData(pairs: rebuilt, language: language) == original, "\(language) rewrite differs")
        }
    }

    @Test func bundledEnglishPredictsSensibly() throws {
        let url = Self.bigramFolder.appendingPathComponent("en-NZ.fkb")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let model = try BigramModel(contentsOf: url)
        #expect(model.predictions(after: "thank", limit: 1).first?.word == "you")
        #expect(try #require(model.score(of: "you", after: "thank")) > 0.5)
        let afterI = model.predictions(after: "I").map(\.word)
        #expect(afterI.contains("think") || afterI.contains("am") || afterI.contains("don't"), "\(afterI)")
        #expect(model.predictions(after: "i") == model.predictions(after: "I"))
        #expect(model.predictions(after: "going", limit: 1).first?.word == "to")
        #expect(model.predictions(after: "dont").map(\.word).contains("know"))
        #expect(model.predictions(after: "don't") == model.predictions(after: "dont"))
        let start = model.predictions(after: nil).map(\.word)
        #expect(start.contains("I"), "\(start)")
        #expect(!start.contains("Tom"))
        #expect(model.score(of: "to", after: "want")! > model.score(of: "the", after: "want") ?? 0)
    }

    @Test func bundledRussianPredictsSensibly() throws {
        let url = Self.bigramFolder.appendingPathComponent("ru-RU.fkb")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let model = try BigramModel(contentsOf: url)
        #expect(model.predictions(after: "у").map(\.word).contains("меня"))
        #expect(model.predictions(after: "доброе", limit: 1).first?.word == "утро")
        #expect(model.predictions(after: "ещё") == model.predictions(after: "еще"))
        #expect(model.predictions(after: nil).map(\.word).contains("я"))
        #expect(!model.predictions(after: nil).map(\.word).contains("Том"))
    }
}
