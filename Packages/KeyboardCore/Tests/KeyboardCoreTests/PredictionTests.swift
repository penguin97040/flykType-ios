import CoreGraphics
import Foundation
import Testing
@testable import KeyboardCore

@MainActor
@Suite struct PredictionTests {
    private func harness(text: String = "", traits: TextFieldTraits = TextFieldTraits()) -> EngineHarness {
        // "browns" is a word the pair data knows nothing about.
        let resources = FixtureResources(extra: [.enNZ: [DictionaryWriter.Word("browns", frequency: 60)]])
        let pairs: [BigramWriter.Pair] = [
            .init(nil, "I", probability: 0.2),
            .init(nil, "the", probability: 0.1),
            .init(nil, "you", probability: 0.05),
            .init("love", "you", probability: 0.8),
            .init("i", "think", probability: 0.1),
            .init("i", "know", probability: 0.08),
            .init("see", "you", probability: 0.3),
            .init("see", "tomorrow", probability: 0.05),
        ]
        resources.nextWordModels[.enNZ] = try! BigramModel(data: BigramWriter.makeData(pairs: pairs, language: .enNZ))
        return EngineHarness(text: text, traits: traits, resources: resources)
    }

    @Test func predictsTheNextWordAfterAWord() {
        let h = harness()
        h.type("love ", matchCase: false)
        // The pair data knows only one word after "love"; common words fill the other slots.
        #expect(h.state.predictions == ["you", "and", "is"])
    }

    @Test func capitalisesPredictionsAtTheStartOfASentence() {
        let h = harness()
        h.engine.documentDidChange()
        #expect(h.state.predictions == ["I", "The", "You"])
    }

    @Test func tappingAPredictionTypesItWithASpace() {
        let h = harness()
        h.type("love ", matchCase: false)
        h.engine.selectPrediction(at: 0)
        #expect(h.text == "Love you ")
        // The word stays live: swiping left deletes it again.
        h.engine.swipe(.left)
        #expect(h.text == "Love ")
    }

    @Test func atTheStartOfASentenceTheCapitalIsUsedUp() {
        let h = harness()
        h.engine.documentDidChange()
        h.engine.selectPrediction(at: 1)
        #expect(h.text == "The ")
        #expect(h.engine.shift == .off)
    }

    @Test func completesTheWordInProgress() {
        let h = harness()
        h.type("see tomo", matchCase: false)
        #expect(h.state.predictions.first == "tomorrow")
        h.engine.selectPrediction(at: 0)
        #expect(h.text == "See tomorrow ")
    }

    @Test func backspaceAfterACompletionKeepsIt() {
        let h = harness()
        h.type("see tomo", matchCase: false)
        h.engine.selectPrediction(at: 0)
        h.engine.backspace()
        // Chosen on purpose, so not undone back to the letters typed.
        #expect(h.text == "See tomorrow")
    }

    @Test func nothingInSensitiveOrAddressFields() {
        let password = harness(traits: TextFieldTraits(isSecureEntry: true))
        password.type("love ", matchCase: false)
        #expect(password.state.predictions.isEmpty)
        let url = harness(traits: TextFieldTraits(keyboardType: .url))
        url.type("love ", matchCase: false)
        #expect(url.state.predictions.isEmpty)
    }

    @Test func blockedWordsAreNotPredicted() {
        let h = harness()
        _ = h.resources.userDictionary(for: .enNZ)?.block("you")
        h.type("love ", matchCase: false)
        #expect(h.state.predictions == ["and", "is", "the"])
    }

    @Test func commonWordsFillTheRowAfterARareWord() {
        let h = harness()
        h.type("the quick browns ", matchCase: false)
        #expect(h.text == "The quick browns ")
        #expect(h.state.predictions == ["and", "is", "the"])
        // The bottom row still shows the word just typed and its corrections.
        #expect(h.state.suggestionKind == .committedWord)
        #expect(h.state.suggestions.first == "browns")

        // Never the word just typed, nor a blocked word.
        let and = harness()
        and.type("browns and ", matchCase: false)
        #expect(and.state.predictions == ["is", "the", "to"])
        let blocked = harness()
        _ = blocked.resources.userDictionary(for: .enNZ)?.block("is")
        blocked.type("browns ", matchCase: false)
        #expect(blocked.state.predictions == ["and", "the", "to"])

        // Nothing after a number or an address, or in sensitive or address fields.
        let number = harness()
        number.type("at 3 ", matchCase: false)
        #expect(number.state.predictions.isEmpty)
        let address = harness()
        address.typeAddress("see example.co.nz ", matchCase: false)
        #expect(address.state.predictions.isEmpty)
        let password = harness(traits: TextFieldTraits(isSecureEntry: true))
        password.type("browns ", matchCase: false)
        #expect(password.state.predictions.isEmpty)
        let url = harness(traits: TextFieldTraits(keyboardType: .url))
        url.type("browns ", matchCase: false)
        #expect(url.state.predictions.isEmpty)

        // Russian has its own.
        let resources = FixtureResources()
        resources.nextWordModels[.ruRU] = try! BigramModel(data: BigramWriter.makeData(pairs: [.init(nil, "я", probability: 0.2)], language: .ruRU))
        let russian = EngineHarness(language: .ruRU, resources: resources)
        russian.type("привет ", matchCase: false)
        #expect(russian.state.predictions == ["и", "в", "не"])
    }

    @Test func findsThePreviousWord() {
        #expect(TypingEngine.previousWord(in: "") == .some(nil))
        #expect(TypingEngine.previousWord(in: "Done. ") == .some(nil))
        #expect(TypingEngine.previousWord(in: "line\n") == .some(nil))
        #expect(TypingEngine.previousWord(in: "Hello, ") == .some("hello"))
        #expect(TypingEngine.previousWord(in: "I don't ") == .some("don't"))
        #expect(TypingEngine.previousWord(in: "at 3pm ") == .none)
        #expect(TypingEngine.previousWord(in: "see a.co ") == .none)
        #expect(TypingEngine.previousWord(in: "(see ") == .some("see"))
    }
}

@MainActor
@Suite struct LearningUndoTests {
    @Test func swipingAwayACommittedWordTakesBackItsUse() {
        let h = EngineHarness()
        h.type("hello ", matchCase: false)
        let user = h.resources.userDictionary(for: .enNZ)!
        #expect((user.info(for: "hello")?.uses ?? 0) == 1)
        h.engine.swipe(.left)
        #expect(h.text == "")
        #expect((user.info(for: "hello")?.uses ?? 0) == 0)
    }

    @Test func deletingAnOlderWordKeepsItsUse() {
        let h = EngineHarness()
        h.type("hello there ", matchCase: false)
        let user = h.resources.userDictionary(for: .enNZ)!
        h.engine.swipe(.left)
        h.engine.swipe(.left)
        // Only the word still live ("there") is taken back.
        #expect((user.info(for: "hello")?.uses ?? 0) == 1)
        #expect((user.info(for: "there")?.uses ?? 0) == 0)
    }
}

@MainActor
@Suite struct ContextCorrectionTests {
    private func harness(pairs: [BigramWriter.Pair]) -> EngineHarness {
        let resources = FixtureResources()
        resources.nextWordModels[.enNZ] = try! BigramModel(data: BigramWriter.makeData(pairs: pairs, language: .enNZ))
        return EngineHarness(resources: resources)
    }

    /// Taps halfway between "i" and "o", then "n".
    private func tapAmbiguous(_ h: EngineHarness) {
        let frames = Fixtures.frames(.enNZ)
        let i = Fixtures.centre(of: "i", in: frames)!, o = Fixtures.centre(of: "o", in: frames)!
        h.engine.tapLetter(at: CGPoint(x: (i.x + o.x) / 2, y: i.y))
        h.engine.tapLetter(at: Fixtures.centre(of: "n", in: frames)!)
    }

    @Test func thePreviousWordTipsAnAmbiguousWord() {
        let on = harness(pairs: [.init("see", "on", probability: 0.4)])
        on.type("see ", matchCase: false)
        tapAmbiguous(on)
        on.engine.space()
        #expect(on.text.lowercased() == "see on ")

        let into = harness(pairs: [.init("see", "in", probability: 0.4)])
        into.type("see ", matchCase: false)
        tapAmbiguous(into)
        into.engine.space()
        #expect(into.text.lowercased() == "see in ")
    }
}

@MainActor
@Suite struct PredictionReviewFixTests {
    @Test func caseTwinsShareOneSlot() {
        let resources = FixtureResources(extra: [.enNZ: [DictionaryWriter.Word("Hello", frequency: 240, flags: WordDictionary.Flags.hasCapitals.rawValue)]])
        resources.nextWordModels[.enNZ] = try! BigramModel(data: BigramWriter.makeData(pairs: [.init(nil, "I", probability: 0.2)], language: .enNZ))
        let h = EngineHarness(resources: resources)
        h.type("see he", matchCase: false)
        let lowered = h.state.predictions.map { $0.lowercased() }
        #expect(lowered.contains("hello"))
        #expect(Set(lowered).count == lowered.count)
    }

    @Test func deletingAWordPickedUpAgainTakesBackItsUse() {
        let h = EngineHarness()
        h.type("hello ", matchCase: false)
        let user = h.resources.userDictionary(for: .enNZ)!
        #expect((user.info(for: "hello")?.uses ?? 0) == 1)
        h.engine.backspace()
        h.engine.swipe(.left)
        #expect(h.text == "")
        #expect((user.info(for: "hello")?.uses ?? 0) == 0)
    }

    @Test func completionsSeeTheWholePrefixRange() {
        // The most frequent "t" word sorts after many rarer ones; nothing cuts the scan short.
        let rare = (0..<300).map { DictionaryWriter.Word("taa\(String(repeating: "a", count: $0 % 5))b\($0 % 26 == 0 ? "" : "c")", frequency: 1) }
        let dictionary = Fixtures.dictionary(.enNZ, extra: rare)
        #expect(dictionary.completions(ofKeyPrefix: "t", limit: 1).map(\.display) == ["the"])
    }
}
