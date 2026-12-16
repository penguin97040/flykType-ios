import CoreGraphics
import Foundation
import Testing
@testable import KeyboardCore

@MainActor
@Suite struct PredictionTests {
    private func harness(text: String = "", traits: TextFieldTraits = TextFieldTraits()) -> EngineHarness {
        let resources = FixtureResources()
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
        #expect(h.state.predictions == ["you"])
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
        #expect(h.state.predictions.isEmpty)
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
