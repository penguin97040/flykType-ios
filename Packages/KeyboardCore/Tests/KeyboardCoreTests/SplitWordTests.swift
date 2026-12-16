import CoreGraphics
import Foundation
import Testing
@testable import KeyboardCore

/// Two words typed without the space between them ("thisis" → "this is").
@Suite struct SplitDecoderTests {
    /// The best reading of `word` tapped at the key centres, as the typing engine ranks it: the
    /// single word if the taps spell it exactly, otherwise a split if one beats the best single word.
    static func best(_ decoder: SpatialDecoder, _ word: String, frames: [KeyFrame], offsets: [CGVector] = [], spaceBar: Bool = true) -> String? {
        let inputs = SpatialDecoderTests.taps(word, frames: frames, offsets: offsets)
        let single = decoder.decode(inputs, keyFrames: frames)
        if let first = single.first, first.isExactMatch { return first.word }
        let split = decoder.bestSplit(inputs, keyFrames: frames, spaceBar: spaceBar ? Self.spaceBar(in: frames) : nil, mustBeat: single.first?.score ?? -.infinity)
        return split?.word ?? single.first?.word
    }

    static func spaceBar(in frames: [KeyFrame]) -> CGRect? {
        frames.first { $0.key.kind == .space }?.frame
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

    @Test func aTapJustAboveTheSpaceBarCanBeTheSpace() {
        let decoder = SpatialDecoder(dictionary: Fixtures.dictionary(.enNZ), language: .enNZ)
        let frames = Fixtures.frames(.enNZ)
        // The space tapped a little high, on the letter key above the space bar.
        #expect(Self.best(decoder, "imcnot", frames: frames) == "I'm not")
        #expect(Self.best(decoder, "dontvknow", frames: frames) == "don't know")
        #expect(Self.best(decoder, "thisvis", frames: frames) == "this is")
        #expect(Self.best(decoder, "thisbis", frames: frames) == "this is")
        // Not without the space bar to go by.
        #expect(Self.best(decoder, "thisvis", frames: frames, spaceBar: false) != "this is")
    }

    @Test func onlyATapOverTheSpaceBarCanBeTheSpace() {
        let decoder = SpatialDecoder(dictionary: Fixtures.dictionary(.enNZ), language: .enNZ)
        let frames = Fixtures.frames(.enNZ)
        // Z and M are beside the space bar, not over it, and G is a row higher.
        for typed in ["thiszis", "thismis", "thisgis", "thisris"] {
            #expect(Self.best(decoder, typed, frames: frames) != "this is", "\(typed)")
        }
        // With a globe key the space bar is narrower and no longer reaches under X.
        let globe = LayoutGeometry.frames(for: LayoutProvider.layout(for: .enNZ, page: .letters, options: LayoutOptions(needsNextKeyboardKey: true)), in: Fixtures.proSize)
        #expect(Self.best(decoder, "thisxis", frames: frames) == "this is")
        #expect(Self.best(decoder, "thisxis", frames: globe) != "this is")
        #expect(Self.best(decoder, "thiscis", frames: globe) == "this is")
    }

    @Test func aSpaceTapRanksBelowThePlainSplit() throws {
        let decoder = SpatialDecoder(dictionary: Fixtures.dictionary(.enNZ), language: .enNZ)
        let frames = Fixtures.frames(.enNZ)
        let spaceBar = Self.spaceBar(in: frames)
        func split(_ typed: String, offsets: [CGVector] = []) throws -> DecoderCandidate {
            try #require(decoder.bestSplit(SpatialDecoderTests.taps(typed, frames: frames, offsets: offsets), keyFrames: frames, spaceBar: spaceBar, mustBeat: -.infinity))
        }
        let plain = try split("thisis")
        let centre = try split("thisvis")
        #expect(centre.words == ["this", "is"])
        #expect(!centre.isExactMatch)
        #expect(centre.score < plain.score - decoder.tuning.exactMatchBonus - decoder.tuning.splitSpaceTapPenalty)
        // A tap at the centre of V is about 2.5 from the space bar, plus the penalty.
        #expect((3.0...5.0).contains(centre.typingCost), "\(centre.typingCost)")
        // One at the bottom of V, nearer the space bar, is likelier to be the space.
        let pitch = SpatialDecoderTests.pitch(frames)
        let low = try split("thisvis", offsets: [.zero, .zero, .zero, .zero, CGVector(dx: 0, dy: pitch.height * 0.35)])
        #expect(low.score > centre.score)
        #expect(low.typingCost < centre.typingCost)
    }

    @Test func russianSpaceTaps() {
        let decoder = SpatialDecoder(dictionary: Fixtures.dictionary(.ruRU), language: .ruRU)
        let frames = Fixtures.frames(.ruRU)
        // Ч to Б are over the space bar; Я and Ю are beside it.
        #expect(Self.best(decoder, "приветсмир", frames: frames) == "привет мир")
        #expect(Self.best(decoder, "приветбмир", frames: frames) == "привет мир")
        #expect(Self.best(decoder, "приветюмир", frames: frames) != "привет мир")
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

    @Test func aTapJustAboveTheSpaceBarSplitsTheWords() {
        let h = EngineHarness(text: "so ")
        h.type("imcnot ")
        #expect(h.text == "so I'm not ")
        h.type("dontvknow thisvis ")
        #expect(h.text == "so I'm not don't know this is ")
        let start = EngineHarness()
        start.type("imcnot ", matchCase: false)
        #expect(start.text == "I'm not ")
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

    @Test(.enabled(if: hasRealDictionaries)) func realDictionarySpaceTaps() {
        guard let resources = Self.realResources else { return }
        for (typed, expected) in [("imcnot", "I'm not"), ("dontvknow", "Don't know"), ("thisvis", "This is"), ("goodbluck", "Good luck")] {
            let h = EngineHarness(resources: resources)
            h.type(typed + " ", matchCase: false)
            #expect(h.text == expected + " ", "\(typed) → \(h.text)")
        }
        let ru = EngineHarness(text: "да ", language: .ruRU, resources: resources)
        ru.type("приветсмир какчдела ")
        #expect(ru.text == "да привет мир как дела ")
    }

    /// Words with letters over the space bar stay whole, even with those letters tapped low,
    /// near the space bar, and the rest a little off.
    @Test(.enabled(if: hasRealDictionaries)) func realDictionaryWordsOverTheSpaceBarStayWhole() {
        guard let resources = Self.realResources else { return }
        let words = ["income", "about", "number", "member", "probably", "cabin", "submit", "seven", "himself", "remember",
                     "combine", "invent", "obvious", "nobody", "once", "even", "never", "into", "anyone", "become", "evening", "convince"]
        let overSpace = Set("xcvbn")
        let pitch = SpatialDecoderTests.pitch(Fixtures.frames(.enNZ))
        var random = SeededRandom(seed: 9)
        for noisy in [false, true] {
            let h = EngineHarness(text: "so ", resources: resources)
            for word in words {
                let before = h.text.count
                let offsets = word.map { c in
                    let dx = noisy ? random.gaussian(sigma: 5) : 0
                    let dy = overSpace.contains(c) ? pitch.height * 0.3 : (noisy ? random.gaussian(sigma: 3) : 0)
                    return CGVector(dx: dx, dy: dy)
                }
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
