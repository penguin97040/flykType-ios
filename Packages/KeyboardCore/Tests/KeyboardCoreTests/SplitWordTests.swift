import CoreGraphics
import Foundation
import Testing
@testable import KeyboardCore

/// Two words typed without the space between them ("thisis" → "this is").
@Suite struct SplitDecoderTests {
    static func best(_ decoder: SpatialDecoder, _ word: String, frames: [KeyFrame]) -> String? {
        let inputs = SpatialDecoderTests.taps(word, frames: frames)
        let single = decoder.decode(inputs, keyFrames: frames)
        if let first = single.first, first.isExactMatch { return first.word }
        let split = decoder.bestSplit(inputs, keyFrames: frames, mustBeat: single.first?.score ?? -.infinity)
        return split?.word ?? single.first?.word
    }

    @Test func runTogetherWordsAreSplit() {
        let decoder = SpatialDecoder(dictionary: Fixtures.dictionary(.enNZ), language: .enNZ)
        let frames = Fixtures.frames(.enNZ)
        #expect(Self.best(decoder, "thisis", frames: frames) == "this is")
        #expect(Self.best(decoder, "helloworld", frames: frames) == "hello world")
        // Letters swapped, and a neighbouring key (q for w).
        #expect(Self.best(decoder, "thsiis", frames: frames) == "this is")
        #expect(Self.best(decoder, "helloqorld", frames: frames) == "hello world")
        #expect(Self.best(decoder, "seeyou", frames: frames) == "see you")
    }

    @Test func splitsScoreLikeSingleWords() throws {
        let decoder = SpatialDecoder(dictionary: Fixtures.dictionary(.enNZ), language: .enNZ)
        let frames = Fixtures.frames(.enNZ)
        let inputs = SpatialDecoderTests.taps("thisis", frames: frames)
        let split = try #require(decoder.bestSplit(inputs, keyFrames: frames, mustBeat: -.infinity))
        #expect(split.isSplit)
        #expect(split.words == ["this", "is"])
        #expect(split.isExactMatch)
        // Nothing is returned unless it beats the score asked for.
        #expect(decoder.bestSplit(inputs, keyFrames: frames, mustBeat: split.score) == nil)
        // A word-pair nudge for the second word adds to the score.
        let nudged = try #require(decoder.bestSplit(inputs, keyFrames: frames, mustBeat: -.infinity, pairScore: { $0 == "this" && $1 == "is" ? 1 : nil }, contextCeiling: 1))
        #expect(abs(nudged.score - split.score - 1) < 0.001)
    }

    @Test func reusingTheLastTapsGivesTheSameSplit() {
        let frames = Fixtures.frames(.enNZ)
        let inputs = SpatialDecoderTests.taps("helloqorld", frames: frames)
        let fresh = SpatialDecoder(dictionary: Fixtures.dictionary(.enNZ), language: .enNZ)
        let expected = fresh.bestSplit(inputs, keyFrames: frames, mustBeat: -.infinity)
        let reused = SpatialDecoder(dictionary: Fixtures.dictionary(.enNZ), language: .enNZ)
        _ = reused.decode(inputs, keyFrames: frames)
        #expect(reused.bestSplit(inputs, keyFrames: frames, mustBeat: -.infinity) == expected)
        // Other taps or frames aren't mistaken for the last ones.
        let wide = Fixtures.frames(.enNZ, size: Fixtures.proMaxSize)
        _ = reused.decode(SpatialDecoderTests.taps("thisis", frames: frames), keyFrames: frames)
        #expect(reused.bestSplit(SpatialDecoderTests.taps("helloqorld", frames: wide), keyFrames: wide, mustBeat: -.infinity)?.word == "hello world")
    }

    @Test func aSplitNeedsOneWordCloseToTheTaps() {
        let decoder = SpatialDecoder(dictionary: Fixtures.dictionary(.enNZ), language: .enNZ)
        let frames = Fixtures.frames(.enNZ)
        func split(_ typed: String) -> String? {
            decoder.bestSplit(SpatialDecoderTests.taps(typed, frames: frames), keyFrames: frames, mustBeat: -.infinity)?.word
        }
        // Both words a key off: a typo, not a forgotten space.
        #expect(split("thwwui") != "the who")
        // A short word a key off doesn't take part either.
        #expect(split("tgequick") != "the quick")
        // One long word a key off, the other spelt exactly: a split.
        #expect(split("helloqorld") == "hello world")
        // Its typing cost is the one key off: about 2 (the key rows differ a little in pitch).
        let cost = decoder.bestSplit(SpatialDecoderTests.taps("helloqorld", frames: frames), keyFrames: frames, mustBeat: -.infinity)?.typingCost
        #expect(cost.map { (1.0...3.0).contains($0) } == true, "\(String(describing: cost))")
    }

    @Test func aOneLetterWordNeedsAKnownPair() {
        let decoder = SpatialDecoder(dictionary: Fixtures.dictionary(.enNZ), language: .enNZ)
        let frames = Fixtures.frames(.enNZ)
        let inputs = SpatialDecoderTests.taps("ause", frames: frames)
        #expect(decoder.bestSplit(inputs, keyFrames: frames, mustBeat: -.infinity, pairScore: { _, _ in nil })?.word != "a use")
        // A pair the model knows, even with no bonus, may split.
        #expect(decoder.bestSplit(inputs, keyFrames: frames, mustBeat: -.infinity, pairScore: { $0 == "a" && $1 == "use" ? 0 : nil })?.word == "a use")
    }

    @Test func shortTapsAreNeverSplit() {
        let decoder = SpatialDecoder(dictionary: Fixtures.dictionary(.enNZ), language: .enNZ)
        let frames = Fixtures.frames(.enNZ)
        #expect(decoder.bestSplit(SpatialDecoderTests.taps("ia", frames: frames), keyFrames: frames, mustBeat: -.infinity) == nil)
    }

    @Test func blockedAndRareWordsDoNotTakePart() {
        var tuning = DecoderTuning()
        tuning.splitMinimumFrequency = 250
        let frames = Fixtures.frames(.enNZ)
        let picky = SpatialDecoder(dictionary: Fixtures.dictionary(.enNZ), language: .enNZ, tuning: tuning)
        #expect(picky.bestSplit(SpatialDecoderTests.taps("thisis", frames: frames), keyFrames: frames, mustBeat: -.infinity)?.word != "this is")

        let decoder = SpatialDecoder(dictionary: Fixtures.dictionary(.enNZ), language: .enNZ)
        let user = UserDictionary(folder: Fixtures.temporaryFolder(), language: .enNZ)
        user.block("is")
        decoder.applyUserDictionary(user.snapshot)
        #expect(decoder.bestSplit(SpatialDecoderTests.taps("thisis", frames: frames), keyFrames: frames, mustBeat: -.infinity)?.word != "this is")
    }

    @Test func russianWordsSplitToo() {
        let decoder = SpatialDecoder(dictionary: Fixtures.dictionary(.ruRU), language: .ruRU)
        let frames = Fixtures.frames(.ruRU)
        #expect(Self.best(decoder, "приветмир", frames: frames) == "привет мир")
        #expect(Self.best(decoder, "какдела", frames: frames) != "какдела")
    }
}

@MainActor
@Suite struct SplitTypingTests {
    /// Fixture dictionary with compounds whose parts are also words.
    static func resources() -> FixtureResources {
        FixtureResources(extra: [.enNZ: [
            .init("notebook", frequency: 120), .init("note", frequency: 180), .init("book", frequency: 190),
            .init("cannot", frequency: 170), .init("already", frequency: 185), .init("ready", frequency: 190),
            .init("today", frequency: 190), .init("another", frequency: 190), .init("maybe", frequency: 195),
        ]])
    }

    @Test func spaceSplitsRunTogetherWords() {
        let h = EngineHarness(text: "so ")
        h.type("thisis ")
        #expect(h.text == "so this is ")
        h.type("helloqorld ")
        #expect(h.text == "so this is hello world ")
        h.type("thsiis.")
        #expect(h.text == "so this is hello world this is. ")
    }

    @Test func theSplitIsShownAndCanBeSwipedAway() {
        let h = EngineHarness(text: "so ")
        h.type("thisis")
        #expect(h.text == "so thisis")
        let selected = h.state.selectedIndex.map { h.state.suggestions[$0] }
        #expect(selected == "this is")
        #expect(h.state.suggestions.first == "thisis")
        // Swipe up to the letters as typed.
        while h.state.selectedIndex != 0 { h.engine.swipe(.up) }
        h.engine.space()
        #expect(h.text == "so thisis ")
    }

    @Test func capitalsFollowTheFirstWord() {
        let h = EngineHarness()
        h.type("thisis ", matchCase: false)
        #expect(h.text == "This is ")
    }

    @Test func wordsInTheDictionaryAreNeverSplit() {
        let h = EngineHarness(text: "so ", resources: Self.resources())
        h.type("notebook into cannot already today another maybe someone ")
        #expect(h.text == "so notebook into cannot already today another maybe someone ")
        // Slightly off-centre taps too.
        h.tap("notebook", offsets: Array(repeating: CGVector(dx: 6, dy: 4), count: 8))
        h.engine.space()
        #expect(h.text.hasSuffix(" notebook "))
    }

    @Test func noSplitWhereAutocorrectDoesNotApply() {
        var settings = KeyboardSettings()
        settings.autocorrect = false
        let off = EngineHarness(text: "so ", settings: settings)
        off.type("thisis ")
        #expect(off.text == "so thisis ")

        let url = EngineHarness(text: "", traits: TextFieldTraits(keyboardType: .url, autocapitalisation: .none))
        url.type("thisis ")
        #expect(url.text == "thisis ")

        let h = EngineHarness(text: "see ")
        h.typeAddress("www.helloworld.nz ")
        #expect(h.text == "see www.helloworld.nz ")
        h.type("helloworld@test.nz ")
        #expect(h.text == "see www.helloworld.nz helloworld@test.nz ")
        h.type("thisis2 ")
        #expect(h.text == "see www.helloworld.nz helloworld@test.nz thisis2 ")
        // A hyphen typed is the user's own break: the letters are never split elsewhere.
        h.type("this-is ")
        #expect(!h.text.hasSuffix(" this is "))
    }

    @Test func wordsTheUserAddedAreNeverSplit() throws {
        let h = EngineHarness(text: "so ")
        try #require(h.resources.userDictionary(for: .enNZ)).add("thisis")
        h.engine.reloadUserDictionaries()
        h.type("thisis ")
        #expect(h.text == "so thisis ")
    }

    @Test func bothWordsAreLearnedAsOneUseEach() throws {
        let h = EngineHarness(text: "so ")
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        // Chosen by the user: a split the keyboard chose on its own isn't counted.
        h.type("thisis")
        h.engine.selectSuggestion(at: try #require(h.state.suggestions.firstIndex(of: "this is")))
        #expect(h.text == "so this is ")
        #expect(user.info(for: "this")?.uses == 1)
        #expect(user.info(for: "is")?.uses == 1)
        #expect(user.info(for: "thisis") == nil)

        // Swipe left takes both words away, and their uses with them.
        h.engine.swipe(.left)
        #expect(h.text == "so ")
        #expect(user.info(for: "this") == nil)
        #expect(user.info(for: "is") == nil)
    }

    @Test func backspaceAfterASplitPutsBackTheRunAsTyped() throws {
        let h = EngineHarness(text: "so ")
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        h.type("helloworld ")
        #expect(h.text == "so hello world ")
        h.engine.backspace()
        #expect(h.text == "so helloworld")
        #expect(h.state.suggestionKind == .word)
        #expect(h.state.suggestions.contains("hello world"))
        #expect(user.info(for: "hello") == nil)
        #expect(user.info(for: "world") == nil)
    }

    @Test func swipingToTheLettersAsTypedMovesTheUses() throws {
        let h = EngineHarness(text: "so ")
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        h.type("thisis ")
        while h.state.selectedIndex != 0 { h.engine.swipe(.up) }
        #expect(h.text == "so thisis ")
        #expect(user.info(for: "this") == nil)
        #expect(user.info(for: "is") == nil)
    }

    @Test func russianRunTogetherWords() {
        let h = EngineHarness(text: "да ", language: .ruRU)
        h.type("приветмир ")
        #expect(h.text == "да привет мир ")
    }

    // MARK: Real dictionaries

    static var realResources: FixtureResources? {
        let root = DecoderAccuracyTests.repositoryRoot
        guard let en = try? WordDictionary(contentsOf: root.appendingPathComponent("Assets/Dictionaries/en-NZ.fkd")),
              let ru = try? WordDictionary(contentsOf: root.appendingPathComponent("Assets/Dictionaries/ru-RU.fkd")) else { return nil }
        let resources = FixtureResources()
        resources.dictionaries = [.enNZ: en, .ruRU: ru]
        for language in [KeyboardLanguage.enNZ, .ruRU] {
            resources.nextWordModels[language] = try? BigramModel(contentsOf: root.appendingPathComponent("Assets/Bigrams/\(language.rawValue).fkb"))
        }
        return resources
    }

    nonisolated static var hasRealDictionaries: Bool { DecoderAccuracyTests.hasRealDictionary }

    @Test(.enabled(if: hasRealDictionaries)) func realDictionarySplits() {
        guard let resources = Self.realResources else { return }
        let h = EngineHarness(text: "so ", resources: resources)
        for (typed, expected) in [("thisis", "this is"), ("helloworld", "hello world"), ("thsiis", "this is"),
                                  ("helloqorld", "hello world"), ("seeyou", "see you"), ("thankyou", "thank you")] {
            h.type(typed + " ")
            #expect(h.text.hasSuffix(" \(expected) "), "\(typed) → \(h.text)")
        }
    }

    /// Typos that once came out as two words: a split must look like a forgotten space, with
    /// one word close to the taps and the other close too or long and nearly right.
    @Test(.enabled(if: hasRealDictionaries)) func realDictionaryTyposAreNotSplit() {
        guard let resources = Self.realResources else { return }
        let h = EngineHarness(text: "so ", resources: resources)
        for (typed, wrong) in [("intentioakcks", "intentions cos"), ("humosvsr", "bumps get"), ("thwwui", "the who"), ("ause", "a use")] {
            let before = h.text.count
            h.type(typed + " ")
            let committed = String(h.text.dropFirst(before).dropLast())
            #expect(committed != wrong, "\(typed) → \(committed)")
            #expect(!committed.contains(" "), "\(typed) → \(committed)")
        }
        // Run-together words still split.
        for (typed, expected) in [("helloworld", "hello world"), ("thequick", "the quick"), ("thisis", "this is"), ("helloqorld", "hello world")] {
            h.type(typed + " ")
            #expect(h.text.hasSuffix(" \(expected) "), "\(typed) → \(h.text)")
        }
    }

    @Test(.enabled(if: hasRealDictionaries)) func realDictionaryWordsStayWhole() {
        guard let resources = Self.realResources else { return }
        let words = ["notebook", "into", "cannot", "already", "someone", "today", "another", "maybe", "without", "nobody",
                     "however", "together", "inside", "become", "anyone", "everyone", "before", "understand", "weekend", "keyboard"]
        var random = SeededRandom(seed: 3)
        for noisy in [false, true] {
            let h = EngineHarness(text: "so ", resources: resources)
            for word in words {
                let before = h.text.count
                let offsets = word.map { _ in noisy ? CGVector(dx: random.gaussian(sigma: 6), dy: random.gaussian(sigma: 4)) : .zero }
                h.tap(word, offsets: offsets)
                h.engine.space()
                let committed = String(h.text.dropFirst(before).dropLast())
                #expect(!committed.contains(" "), "\(word) (noisy: \(noisy)) became \(committed)")
                if !noisy { #expect(committed == word) }
            }
        }
    }

    @Test(.enabled(if: hasRealDictionaries)) func realDictionaryAbbreviations() {
        guard let resources = Self.realResources else { return }
        let h = EngineHarness(text: "so ", resources: resources)
        h.type("e.g. i.e. a.m. U.S. ")
        #expect(h.text == "so e.g. i.e. a.m. U.S. ")
        let initial = EngineHarness(text: "", resources: resources)
        initial.type("John S. Smith ")
        #expect(initial.text == "John S. Smith ")
        let start = EngineHarness(resources: resources)
        start.type("e.g. this ", matchCase: false)
        #expect(start.text == "E.g. this ")
    }

    @Test(.enabled(if: hasRealDictionaries)) func realRussianSplits() {
        guard let resources = Self.realResources else { return }
        let h = EngineHarness(text: "да ", language: .ruRU, resources: resources)
        h.type("приветмир ")
        #expect(h.text == "да привет мир ")
        h.type("сегодня потому чтобы ")
        #expect(h.text == "да привет мир сегодня потому чтобы ")
    }
}
