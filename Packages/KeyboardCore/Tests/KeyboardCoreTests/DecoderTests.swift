import CoreGraphics
import Foundation
import Testing
@testable import KeyboardCore

@Suite struct SpatialDecoderTests {
    static func taps(_ word: String, frames: [KeyFrame], offsets: [CGVector] = []) -> [DecoderInput] {
        word.enumerated().map { i, c in
            let centre = Fixtures.centre(of: c, in: frames)!
            let o = i < offsets.count ? offsets[i] : .zero
            return .point(CGPoint(x: centre.x + o.dx, y: centre.y + o.dy))
        }
    }

    static func pitch(_ frames: [KeyFrame]) -> CGSize {
        let row = frames.filter { $0.key.isLetter && $0.row == 0 }.sorted { $0.centre.x < $1.centre.x }
        let rows = Set(frames.filter(\.key.isLetter).map(\.centre.y)).sorted()
        return CGSize(width: row[1].centre.x - row[0].centre.x, height: rows[1] - rows[0])
    }

    @Test func exactTapsFindTheWord() {
        let decoder = SpatialDecoder(dictionary: Fixtures.dictionary(.enNZ), language: .enNZ)
        let frames = Fixtures.frames(.enNZ)
        for word in ["the", "hello", "keyboard", "morning", "whanau", "tomorrow"] {
            let result = decoder.decode(Self.taps(word, frames: frames), keyFrames: frames)
            let expected = word == "whanau" ? "whānau" : word
            #expect(result.first?.word == expected, "\(word): \(result.map(\.word))")
        }
    }

    @Test func typingCostMeasuresHowFarTheTapsAreFromTheWord() throws {
        let decoder = SpatialDecoder(dictionary: Fixtures.dictionary(.enNZ), language: .enNZ)
        let frames = Fixtures.frames(.enNZ)
        func cost(_ typed: String, _ word: String) throws -> Double {
            let candidates = decoder.decode(Self.taps(typed, frames: frames), keyFrames: frames, maxResults: 20)
            return try #require(candidates.first { $0.word == word }, "\(typed): \(candidates.map(\.word))").typingCost
        }
        #expect(try cost("the", "the") == 0)
        // One tap on the centre of the next key along costs 2; a swap costs its penalty.
        #expect(abs(try cost("tge", "the") - 2) < 0.01)
        #expect(abs(try cost("teh", "the") - 3) < 0.01)
        // A missed letter or a stray tap costs its penalty.
        #expect(abs(try cost("helo", "hello") - 1.5) < 0.01)
        #expect(abs(try cost("thhe", "the") - 5) < 0.01)
        // Frequency and the user's boosts play no part.
        let user = UserDictionary(folder: Fixtures.temporaryFolder(), language: .enNZ)
        user.add("the")
        decoder.applyUserDictionary(user.snapshot)
        #expect(abs(try cost("tge", "the") - 2) < 0.01)
    }

    @Test func neighbouringKeyErrorsAreCorrected() {
        let decoder = SpatialDecoder(dictionary: Fixtures.dictionary(.enNZ), language: .enNZ)
        let frames = Fixtures.frames(.enNZ)
        // "tge" is one key off "the"; "helo" is missing a letter; "heello" has an extra tap.
        #expect(decoder.decode(Self.taps("tge", frames: frames), keyFrames: frames).first?.word == "the")
        #expect(decoder.decode(Self.taps("keyboaed", frames: frames), keyFrames: frames).first?.word == "keyboard")
        #expect(decoder.decode(Self.taps("mornign", frames: frames), keyFrames: frames).prefix(3).map(\.word).contains("morning"))
        #expect(decoder.decode(Self.taps("helo", frames: frames), keyFrames: frames).prefix(3).map(\.word).contains("hello"))
        #expect(decoder.decode(Self.taps("tomorow", frames: frames), keyFrames: frames).first?.word == "tomorrow")
        #expect(decoder.decode(Self.taps("keyboarrd", frames: frames), keyFrames: frames).first?.word == "keyboard")
    }

    @Test func sharedKeyFormsReturnEveryDisplayForm() {
        let decoder = SpatialDecoder(dictionary: Fixtures.dictionary(.enNZ), language: .enNZ)
        let frames = Fixtures.frames(.enNZ)
        let words = decoder.decode(Self.taps("dont", frames: frames), keyFrames: frames).map(\.word)
        #expect(words.first == "don't")
        let maori = decoder.decode(Self.taps("maori", frames: frames), keyFrames: frames)
        #expect(maori.first?.word == "Māori")
        #expect(maori.first?.isExactMatch == true)
    }

    @Test func russianWordsDecode() {
        let decoder = SpatialDecoder(dictionary: Fixtures.dictionary(.ruRU), language: .ruRU)
        let frames = Fixtures.frames(.ruRU)
        #expect(decoder.decode(Self.taps("привет", frames: frames), keyFrames: frames).first?.word == "привет")
        #expect(decoder.decode(Self.taps("елка", frames: frames), keyFrames: frames).first?.word == "ёлка")
        #expect(decoder.decode(Self.taps("обьявление", frames: frames), keyFrames: frames).first?.word == "объявление")
        #expect(decoder.decode(Self.taps("спасиьо", frames: frames), keyFrames: frames).first?.word == "спасибо")
    }

    @Test func offensiveWordsOnlyOnAnExactMatch() {
        let dictionary = Fixtures.dictionary(.enNZ, extra: [.init("shot", frequency: 40), .init("shit", frequency: 200, flags: 2)])
        let decoder = SpatialDecoder(dictionary: dictionary, language: .enNZ)
        let frames = Fixtures.frames(.enNZ)
        let near = decoder.decode(Self.taps("shot", frames: frames), keyFrames: frames).map(\.word)
        #expect(!near.contains("shit"))
        let exact = decoder.decode(Self.taps("shit", frames: frames), keyFrames: frames).map(\.word)
        #expect(exact.first == "shit")
    }

    @Test func userDictionaryAddsBoostsAndBlocks() {
        let decoder = SpatialDecoder(dictionary: Fixtures.dictionary(.enNZ), language: .enNZ)
        let frames = Fixtures.frames(.enNZ)
        let user = UserDictionary(folder: Fixtures.temporaryFolder(), language: .enNZ)

        // Not in the dictionary until added.
        #expect(decoder.decode(Self.taps("ponga", frames: frames), keyFrames: frames).first?.word != "ponga")
        user.add("ponga")
        decoder.applyUserDictionary(user.snapshot)
        let added = decoder.decode(Self.taps("ponga", frames: frames), keyFrames: frames)
        #expect(added.first?.word == "ponga")
        #expect(added.first?.isUserWord == true)

        // Blocked words never appear.
        user.block("the")
        decoder.applyUserDictionary(user.snapshot)
        #expect(!decoder.decode(Self.taps("the", frames: frames), keyFrames: frames).map(\.word).contains("the"))
        user.unblock("the")
        decoder.applyUserDictionary(user.snapshot)
        #expect(decoder.decode(Self.taps("the", frames: frames), keyFrames: frames).first?.word == "the")

        // A word used a lot beats a more common neighbour for an ambiguous tap.
        let p = Self.pitch(frames)
        let between = [CGVector(dx: 0, dy: 0), CGVector(dx: p.width / 2, dy: 0), CGVector(dx: 0, dy: 0)]
        let before = decoder.decode(Self.taps("tap", frames: frames, offsets: between), keyFrames: frames).map(\.word)
        #expect(before.first != "tsp")
        for _ in 0..<30 { user.recordUse("tsp") }
        user.add("tsp")
        decoder.applyUserDictionary(user.snapshot)
        let after = decoder.decode(Self.taps("tap", frames: frames, offsets: between), keyFrames: frames).map(\.word)
        #expect(after.first == "tsp")
    }

    @Test func useLiftsAWordAtMostToAnAddedWordsLevel() throws {
        let dictionary = Fixtures.dictionary(.enNZ, extra: [DictionaryWriter.Word("zonk", frequency: 150)])
        let decoder = SpatialDecoder(dictionary: dictionary, language: .enNZ)
        let frames = Fixtures.frames(.enNZ)
        let user = UserDictionary(folder: Fixtures.temporaryFolder(), language: .enNZ)
        func score(_ word: String) throws -> Double {
            decoder.applyUserDictionary(user.snapshot)
            return try #require(decoder.decode(Self.taps(word, frames: frames), keyFrames: frames).first { $0.word == word }).score
        }
        // A common word gains nothing from use, however often.
        let know = try #require(dictionary.entries(matching: "know", language: .enNZ).first)
        #expect(know.frequency >= decoder.tuning.userAddedFrequency)
        let knowBefore = try score("know")
        for _ in 0..<50 { user.recordUse("know") }
        #expect(try score("know") == knowBefore)
        // A rarer one gains up to the frequency of an added word, and no more.
        let zonkBefore = try score("zonk")
        for _ in 0..<50 { user.recordUse("zonk") }
        let gain = try score("zonk") - zonkBefore
        #expect(abs(gain - decoder.tuning.frequencyWeight * Double(200 - 150)) < 0.001)
        #expect(Float(gain) < SpatialDecoder.useBoost(50))
    }

    @Test func learnedWordsNeedRepeatedUse() {
        let decoder = SpatialDecoder(dictionary: Fixtures.dictionary(.enNZ), language: .enNZ)
        let frames = Fixtures.frames(.enNZ)
        let user = UserDictionary(folder: Fixtures.temporaryFolder(), language: .enNZ)
        #expect(decoder.tuning.learnedWordMinimumUses == 3)
        // Typed twice isn't enough: junk typed twice isn't learned.
        user.recordUse("zxcv")
        user.recordUse("zxcv")
        decoder.applyUserDictionary(user.snapshot)
        #expect(!decoder.decode(Self.taps("zxcv", frames: frames), keyFrames: frames).map(\.word).contains("zxcv"))
        user.recordUse("zxcv")
        decoder.applyUserDictionary(user.snapshot)
        #expect(decoder.decode(Self.taps("zxcv", frames: frames), keyFrames: frames).first?.word == "zxcv")
    }

    @Test func alternateLettersAreExact() {
        let decoder = SpatialDecoder(dictionary: Fixtures.dictionary(.enNZ), language: .enNZ)
        let frames = Fixtures.frames(.enNZ)
        var inputs = Self.taps("wh", frames: frames)
        inputs.append(.letter("ā"))
        inputs += Self.taps("nau", frames: frames)
        #expect(decoder.decode(inputs, keyFrames: frames).first?.word == "whānau")
    }

    @Test func noisyTapsRankTheIntendedWordFirst() {
        for language in KeyboardLanguage.allCases {
            for size in [Fixtures.proSize, Fixtures.proMaxSize] {
                let decoder = SpatialDecoder(dictionary: Fixtures.dictionary(language), language: language)
                let frames = Fixtures.frames(language, size: size)
                let p = Self.pitch(frames)
                var random = SeededRandom(seed: language == .enNZ ? 7 : 11)
                let candidates = Fixtures.words(for: language).filter { $0.count >= 3 && KeyForm.make($0, language: language) == $0.lowercased() && $0 == $0.lowercased() }
                var unique: [String] = []
                for w in candidates where !unique.contains(w) { unique.append(w) }
                var hits = 0
                var top3 = 0
                var misses: [String] = []
                for word in unique {
                    let offsets = word.map { _ in CGVector(dx: random.gaussian(sigma: Double(p.width) * 0.28), dy: random.gaussian(sigma: Double(p.height) * 0.22)) }
                    let result = decoder.decode(Self.taps(word, frames: frames, offsets: offsets), keyFrames: frames).map(\.word)
                    if result.first == word { hits += 1 } else { misses.append("\(word)→\(result.first ?? "-")") }
                    if result.prefix(3).contains(word) { top3 += 1 }
                }
                let rate = Double(hits) / Double(unique.count)
                let rate3 = Double(top3) / Double(unique.count)
                print("Accuracy \(language) \(Int(size.width)) pt: top-1 \(String(format: "%.3f", rate)), top-3 \(String(format: "%.3f", rate3)) over \(unique.count) words")
                #expect(rate >= 0.85, "\(language) \(size.width): top-1 \(rate), misses \(misses)")
                #expect(rate3 >= 0.95, "\(language) \(size.width): top-3 \(rate3)")
            }
        }
    }

    @Test func swappedLettersAreCorrected() {
        let decoder = SpatialDecoder(dictionary: Fixtures.dictionary(.enNZ), language: .enNZ)
        let frames = Fixtures.frames(.enNZ)
        #expect(decoder.decode(Self.taps("teh", frames: frames), keyFrames: frames).first?.word == "the")
        #expect(decoder.decode(Self.taps("mornign", frames: frames), keyFrames: frames).first?.word == "morning")
        #expect(decoder.decode(Self.taps("becuase", frames: frames), keyFrames: frames).first?.word == "because")
        // A word typed exactly is not swapped for a more common anagram.
        let words = Fixtures.dictionary(.enNZ, extra: [.init("form", frequency: 150)])
        let withForm = SpatialDecoder(dictionary: words, language: .enNZ)
        #expect(withForm.decode(Self.taps("form", frames: frames), keyFrames: frames).first?.word == "form")
    }

    @Test func capitalisedFormsAreListedOnce() {
        let dictionary = Fixtures.dictionary(.enNZ, extra: [.init("In", frequency: 200, flags: 1), .init("IN", frequency: 200, flags: 1)])
        let decoder = SpatialDecoder(dictionary: dictionary, language: .enNZ)
        let frames = Fixtures.frames(.enNZ)
        let words = decoder.decode(Self.taps("in", frames: frames), keyFrames: frames).map(\.word)
        #expect(words.first == "in")
        #expect(words.filter { $0.lowercased() == "in" }.count == 1, "\(words)")
    }

    @Test func namesLoseTiesWithOrdinaryWords() {
        // The last tap is halfway between t and y, so "bat" and "Bay" match equally well.
        // No exact-match bonus, so rounding can't hand it to either word.
        let dictionary = Fixtures.dictionary(.enNZ, extra: [.init("bat", frequency: 150), .init("Bay", frequency: 150, flags: 1)])
        var tuning = DecoderTuning()
        tuning.exactMatchBonus = 0
        let decoder = SpatialDecoder(dictionary: dictionary, language: .enNZ, tuning: tuning)
        let frames = Fixtures.frames(.enNZ)
        let p = Self.pitch(frames)
        let between = [CGVector.zero, .zero, CGVector(dx: p.width / 2, dy: 0)]
        #expect(decoder.decode(Self.taps("bat", frames: frames, offsets: between), keyFrames: frames).first?.word == "bat")

        // "I" and its contractions are capitalised by grammar, not names.
        #expect(SpatialDecoder.isFirstPersonI("I"))
        #expect(SpatialDecoder.isFirstPersonI("I'm"))
        #expect(SpatialDecoder.isFirstPersonI("I\u{2019}ll"))
        #expect(!SpatialDecoder.isFirstPersonI("In"))
        #expect(!SpatialDecoder.isFirstPersonI("IT"))
        #expect(!SpatialDecoder.isFirstPersonI("I'M"))
    }

    @Test func oneTapIsNotReadAsADoubledLetter() {
        let dictionary = Fixtures.dictionary(.enNZ, extra: [.init("dd", frequency: 200)])
        let decoder = SpatialDecoder(dictionary: dictionary, language: .enNZ)
        let frames = Fixtures.frames(.enNZ)
        #expect(decoder.decode(Self.taps("d", frames: frames), keyFrames: frames).first?.word != "dd")
    }

    @Test func contextScoreReranksCandidates() {
        let decoder = SpatialDecoder(dictionary: Fixtures.dictionary(.enNZ), language: .enNZ)
        let frames = Fixtures.frames(.enNZ)
        let inputs = Self.taps("of", frames: frames)
        let plain = decoder.decode(inputs, keyFrames: frames)
        #expect(plain.first?.word == "of")
        // No opinion changes nothing.
        #expect(decoder.decode(inputs, keyFrames: frames, contextScore: { _ in nil }) == plain)
        // A strong context for "if" moves it to the top, with the bonus in its score.
        let favoured = decoder.decode(inputs, keyFrames: frames, contextScore: { $0 == "if" ? 6 : nil })
        #expect(favoured.first?.word == "if")
        #expect(favoured.count == plain.count)
        let ifScore = plain.first { $0.word == "if" }?.score
        #expect(ifScore.map { abs(favoured[0].score - ($0 + 6)) < 0.001 } == true)
    }

    @Test func emptyInputGivesNothing() {
        let decoder = SpatialDecoder(dictionary: Fixtures.dictionary(.enNZ), language: .enNZ)
        #expect(decoder.decode([], keyFrames: Fixtures.frames(.enNZ)).isEmpty)
    }

    @Test func largeDictionaryDecodesQuickly() throws {
        // A synthetic Russian dictionary the size of the real one (about 250,000 forms).
        var random = SeededRandom(seed: 99)
        let alphabet = KeyForm.alphabet(for: .ruRU)
        var words: [DictionaryWriter.Word] = []
        var seen = Set<String>()
        words.reserveCapacity(250_000)
        while words.count < 250_000 {
            let length = max(2, min(16, Int(8 + random.gaussian(sigma: 2.6))))
            var word = ""
            for _ in 0..<length { word.append(alphabet[Int.random(in: 0..<alphabet.count, using: &random)]) }
            if seen.insert(word).inserted {
                words.append(.init(word, frequency: UInt8.random(in: 1...255, using: &random)))
            }
        }
        words.append(.init("клавиатура", frequency: 200))
        let dictionary = try WordDictionary(data: DictionaryWriter.makeData(words: words, language: .ruRU))
        let buildStart = Date()
        let decoder = SpatialDecoder(dictionary: dictionary, language: .ruRU)
        let buildTime = Date().timeIntervalSince(buildStart)
        let frames = Fixtures.frames(.ruRU)

        let queries = ["клавиатура", "привет", "спасибо", "здравствуйте", "хорошо", "москва", "работа", "сегодня"]
        var worst = 0.0
        var total = 0.0
        for query in queries {
            let inputs = Self.taps(query, frames: frames)
            let start = DispatchTime.now().uptimeNanoseconds
            let result = decoder.decode(inputs, keyFrames: frames)
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            worst = max(worst, elapsed)
            total += elapsed
            if query == "клавиатура" { #expect(result.first?.word == "клавиатура") }
        }
        print("Decoder (250k entries): decoder set-up \(String(format: "%.0f", buildTime * 1000)) ms, average decode \(String(format: "%.2f", total / Double(queries.count))) ms, worst \(String(format: "%.2f", worst)) ms")
        #if DEBUG
        #expect(worst < 400, "worst decode \(worst) ms (debug build)")
        #else
        #expect(worst < 10, "worst decode \(worst) ms")
        #endif
    }
}
