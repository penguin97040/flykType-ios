import CoreGraphics
import Foundation
import Testing
@testable import KeyboardCore

/// Like a host with text selected: everything else as the inner document.
@MainActor final class SelectionDocument: TextDocument {
    let inner: InMemoryTextDocument
    init(_ inner: InMemoryTextDocument) { self.inner = inner }
    var documentContextBeforeInput: String? { inner.documentContextBeforeInput }
    var documentContextAfterInput: String? { inner.documentContextAfterInput }
    var selectedText: String? { "browns" }
    var hasText: Bool { inner.hasText }
    var traits: TextFieldTraits { inner.traits }
    var documentIdentifier: UUID? { inner.documentIdentifier }
    func insertText(_ text: String) { inner.insertText(text) }
    func deleteBackward() { inner.deleteBackward() }
    func adjustTextPosition(byCharacterOffset offset: Int) { inner.adjustTextPosition(byCharacterOffset: offset) }
}

/// Like a real host after `adjustTextPosition`: the cursor moves, but the context it shares
/// still shows the old position until the host catches up (`catchUp`).
@MainActor final class LaggingCursorDocument: TextDocument {
    let inner: InMemoryTextDocument
    private var shown: (before: String, after: String)?
    init(_ inner: InMemoryTextDocument) { self.inner = inner }
    var documentContextBeforeInput: String? { shown?.before ?? inner.before }
    var documentContextAfterInput: String? {
        let after = shown?.after ?? inner.after
        return after.isEmpty ? nil : after
    }
    var selectedText: String? { nil }
    var hasText: Bool { inner.hasText }
    var traits: TextFieldTraits { inner.traits }
    var documentIdentifier: UUID? { inner.documentIdentifier }
    func insertText(_ text: String) { inner.insertText(text) }
    func deleteBackward() { inner.deleteBackward() }
    func adjustTextPosition(byCharacterOffset offset: Int) {
        if shown == nil { shown = (inner.before, inner.after) }
        inner.adjustTextPosition(byCharacterOffset: offset)
    }
    func catchUp() { shown = nil }
}

/// Lags like `LaggingCursorDocument`, and shares the after-context only up to the next newline.
@MainActor final class LaggingLineDocument: TextDocument {
    let inner: InMemoryTextDocument
    private var shown: (before: String, after: String)?
    init(_ inner: InMemoryTextDocument) { self.inner = inner }
    var documentContextBeforeInput: String? { shown?.before ?? inner.before }
    var documentContextAfterInput: String? {
        let line = (shown?.after ?? inner.after).prefix { !$0.isNewline }
        return line.isEmpty ? nil : String(line)
    }
    var selectedText: String? { nil }
    var hasText: Bool { inner.hasText }
    var traits: TextFieldTraits { inner.traits }
    var documentIdentifier: UUID? { inner.documentIdentifier }
    func insertText(_ text: String) { inner.insertText(text) }
    func deleteBackward() { inner.deleteBackward() }
    func adjustTextPosition(byCharacterOffset offset: Int) {
        if shown == nil { shown = (inner.before, inner.after) }
        inner.adjustTextPosition(byCharacterOffset: offset)
    }
    func catchUp() { shown = nil }
}

/// A host whose shared context lags `lag` cursor moves behind, reporting each state in between
/// as it catches up.
@MainActor final class LagByMovesDocument: TextDocument {
    let inner: InMemoryTextDocument
    var lag: Int
    private var states: [(before: String, after: String)] = []
    init(_ inner: InMemoryTextDocument, lag: Int) {
        self.inner = inner
        self.lag = lag
    }
    private var shown: (before: String, after: String) {
        // `states` ends with the state now, after the last move.
        let i = states.count - lag
        if states.isEmpty || i >= states.count { return (inner.before, inner.after) }
        return states[max(0, i)]
    }
    var documentContextBeforeInput: String? { shown.before }
    var documentContextAfterInput: String? { shown.after.isEmpty ? nil : shown.after }
    var selectedText: String? { nil }
    var hasText: Bool { inner.hasText }
    var traits: TextFieldTraits { inner.traits }
    var documentIdentifier: UUID? { inner.documentIdentifier }
    func insertText(_ text: String) { inner.insertText(text) }
    func deleteBackward() { inner.deleteBackward() }
    func adjustTextPosition(byCharacterOffset offset: Int) {
        if states.isEmpty { states.append((inner.before, inner.after)) }
        inner.adjustTextPosition(byCharacterOffset: offset)
        states.append((inner.before, inner.after))
    }
}

/// Swipe down or up with no word in progress picks up the word before the cursor from the text,
/// so a word typed earlier can still be changed.
@MainActor
@Suite struct PickUpWordTests {
    /// "browns" is a word here; "brown" is too.
    static func resources() -> FixtureResources {
        FixtureResources(extra: [.enNZ: [DictionaryWriter.Word("browns", frequency: 60)]])
    }

    /// Like Apple Notes: only the sentence before the cursor, and no after-context at the end.
    private func hostLike(_ text: String) -> EngineHarness {
        let h = EngineHarness(text: text, resources: Self.resources())
        h.engine.setDocument(SentenceContextDocument(h.document))
        return h
    }

    /// Forgets the word just committed, as when the host loses track of it, by moving the cursor
    /// away (with the host saying so) and back again (without).
    private func loseTrack(_ h: EngineHarness) {
        h.document.setCursor(characterIndex: 0)
        h.engine.documentDidChange()
        #expect(h.state.suggestionKind == .none)
        h.document.setCursor(characterIndex: h.text.count)
    }

    @Test func theWordJustCommittedSurvivesTheHostsReport() {
        // In hosts that share only the sentence, or give no after-context, the word just
        // committed stays live, with its corrections in the row.
        for document in [0, 1] {
            let h = EngineHarness(text: "Hi there. The quick ", resources: Self.resources())
            h.engine.setDocument(document == 0 ? SentenceContextDocument(h.document) : NilAtEndDocument(h.document) as any TextDocument)
            h.typeNotifying("brownfx ")
            #expect(h.state.suggestionKind == .committedWord)
            #expect(h.state.suggestions.first == "brownfx")
            h.engine.shiftTapped()
            h.engine.shiftTapped()
            h.typeNotifying("BROWNFX ")
            #expect(h.state.suggestionKind == .committedWord)
            #expect(h.state.suggestions.first == "BROWNFX")
        }
    }

    @Test func swipeDownPicksUpTheLastWordWithItsTaps() throws {
        let h = hostLike("The quick ")
        h.typeNotifying("brownfx ")
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        let chosen = try #require(h.state.selectedIndex.map { h.state.suggestions[$0] })
        #expect(h.text == "The quick \(chosen) ")
        loseTrack(h)

        h.engine.swipe(.down)
        h.engine.documentDidChange()
        // The letters as typed come back first, and the swipe moves on from the word in the text.
        #expect(h.state.suggestionKind == .committedWord)
        #expect(h.state.suggestions.first == "brownfx")
        let index = try #require(h.state.selectedIndex)
        #expect(index == (h.state.suggestions.firstIndex(of: chosen) ?? -1) + 1)
        #expect(h.text == "The quick \(h.state.suggestions[index]) ")
    }

    @Test func swipeDownOnAWordReadFromTheTextPutsTheFirstCorrection() {
        let h = EngineHarness(text: "The quick browns ", resources: Self.resources())
        h.engine.swipe(.down)
        #expect(h.text == "The quick brown ")
        // The row shows the word as it was in the text, then its corrections.
        #expect(h.state.suggestionKind == .committedWord)
        #expect(Array(h.state.suggestions.prefix(2)) == ["browns", "brown"])
        #expect(h.state.selectedIndex == 1)
        // A word read from the text keeps its capital.
        let capital = EngineHarness(text: "Hi. Browns ", resources: Self.resources())
        capital.engine.swipe(.down)
        #expect(capital.text == "Hi. Brown ")
    }

    @Test func swipeUpOnlyShowsTheCorrections() {
        let h = EngineHarness(text: "The quick browns ", resources: Self.resources())
        h.engine.swipe(.up)
        #expect(h.text == "The quick browns ")
        #expect(h.state.suggestionKind == .committedWord)
        #expect(h.state.suggestions.first == "browns")
        #expect(h.state.selectedIndex == 0)
        #expect(h.notices.isEmpty)
        h.engine.swipe(.down)
        #expect(h.text == "The quick brown ")
    }

    @Test func aWordInTheMiddleOfTheTextCanBeChanged() {
        let h = EngineHarness(text: "The quick browns fox", resources: Self.resources())
        h.engine.setDocument(NilAtEndDocument(h.document))
        h.document.setCursor(characterIndex: 16)
        h.engine.documentDidChange()
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(h.document.before == "The quick brown")
        #expect(h.document.after == " fox")
        #expect(h.state.suggestionKind == .committedWord)
        #expect(h.state.selectedIndex == 1)
        // Further swipes step on through the corrections, and back to the word in the text.
        let count = h.state.suggestions.count
        for _ in 0..<(count - 1) {
            h.engine.swipe(.down)
            h.engine.documentDidChange()
        }
        #expect(h.text == "The quick browns fox")
        #expect(h.state.selectedIndex == 0)
    }

    @Test func repeatedSwipesCycleThroughTheCorrections() {
        let h = EngineHarness(text: "so browns ", resources: Self.resources())
        h.engine.swipe(.down)
        let suggestions = h.state.suggestions
        #expect(suggestions.count > 2)
        for index in 2..<suggestions.count {
            h.engine.swipe(.down)
            #expect(h.text == "so \(suggestions[index]) ")
            #expect(h.state.selectedIndex == index)
        }
        h.engine.swipe(.down)
        #expect(h.text == "so browns ")
        h.engine.swipe(.down)
        h.engine.swipe(.up)
        #expect(h.text == "so browns ")
    }

    @Test func theWordStraightBeforeTheCursorCanBePickedUp() {
        // With no space after it, and with brackets or quotes before it.
        for (text, expected) in [("so browns", "so brown"), ("so (browns", "so (brown"), ("“browns ", "“brown ")] {
            let h = EngineHarness(text: text, resources: Self.resources())
            h.engine.swipe(.down)
            #expect(h.text == expected, "\(text)")
        }
    }

    @Test func picksUpNothingThatIsntAPlainWord() {
        let cases: [(String, TextFieldTraits)] = [
            ("call me at 5pm ", TextFieldTraits()),
            ("brown5 ", TextFieldTraits()),
            ("see google.com ", TextFieldTraits()),
            ("see www.browns ", TextFieldTraits()),
            ("me@browns ", TextFieldTraits()),
            ("so browns  ", TextFieldTraits()),
            ("so browns.", TextFieldTraits()),
            ("so browns\n", TextFieldTraits()),
            ("browns ", TextFieldTraits(isSecureEntry: true)),
            ("browns ", TextFieldTraits(contentType: .username)),
            ("browns ", TextFieldTraits(keyboardType: .url)),
            ("browns ", TextFieldTraits(autocorrection: .no)),
        ]
        for (text, traits) in cases {
            let h = EngineHarness(text: text, traits: traits, resources: Self.resources())
            h.engine.swipe(.down)
            h.engine.swipe(.up)
            #expect(h.text == text, "\(text.debugDescription)")
            #expect(h.state.suggestionKind != .committedWord, "\(text.debugDescription)")
        }
    }

    @Test func picksUpNothingWithTextSelectedOrALetterAfterTheCursor() {
        let selected = EngineHarness(text: "so browns ", resources: Self.resources())
        selected.engine.setDocument(SelectionDocument(selected.document))
        selected.engine.swipe(.down)
        #expect(selected.text == "so browns ")

        // The cursor at the start of the next word.
        let next = EngineHarness(text: "so browns fox", resources: Self.resources())
        next.document.setCursor(characterIndex: 10)
        next.engine.swipe(.down)
        #expect(next.text == "so browns fox")
        #expect(next.document.before == "so browns ")

        // The start of an address.
        let address = EngineHarness(text: "see google.com", resources: Self.resources())
        address.document.setCursor(characterIndex: 10)
        address.engine.swipe(.down)
        #expect(address.text == "see google.com")
    }

    @Test func swipeInsideAWordMovesToItsEndAndPicksItUp() {
        let h = EngineHarness(text: "The quick browns fox", resources: Self.resources())
        h.engine.setDocument(NilAtEndDocument(h.document))
        h.document.setCursor(characterIndex: 13)
        h.engine.documentDidChange()
        h.engine.swipe(.down)
        #expect(h.document.before == "The quick brown")
        #expect(h.document.after == " fox")
        #expect(h.state.selectedIndex == 1)

        // A host that shows the move only when it next reports a change, soon after.
        let lagging = EngineHarness(text: "The quick browns fox", resources: Self.resources())
        lagging.clock.step = 0.05
        let document = LaggingCursorDocument(lagging.document)
        lagging.engine.setDocument(document)
        lagging.document.setCursor(characterIndex: 13)
        lagging.engine.documentDidChange()
        lagging.engine.swipe(.up)
        #expect(lagging.text == "The quick browns fox")
        #expect(lagging.state.suggestionKind != .committedWord)
        lagging.engine.documentDidChange()
        #expect(lagging.state.suggestionKind != .committedWord)
        document.catchUp()
        lagging.engine.documentDidChange()
        #expect(lagging.document.before == "The quick browns")
        #expect(lagging.state.suggestionKind == .committedWord)
        #expect(lagging.state.selectedIndex == 0)

        // Any other input in between cancels it.
        let cancelled = EngineHarness(text: "The quick browns fox", resources: Self.resources())
        let other = LaggingCursorDocument(cancelled.document)
        cancelled.engine.setDocument(other)
        cancelled.document.setCursor(characterIndex: 13)
        cancelled.engine.documentDidChange()
        cancelled.engine.swipe(.down)
        cancelled.engine.shiftTapped()
        other.catchUp()
        cancelled.engine.documentDidChange()
        #expect(cancelled.text == "The quick browns fox")
    }

    @Test func textChangedUnderneathIsLeftAlone() {
        let h = EngineHarness(text: "so browns ", resources: Self.resources())
        h.engine.swipe(.up)
        #expect(h.state.suggestionKind == .committedWord)
        h.document.replaceAll(with: "so other ")
        h.engine.swipe(.down)
        #expect(h.text == "so other ")
        #expect(h.state.suggestionKind == .none)
    }

    @Test func aChosenCorrectionIsLearnedAndTheOldOneTakenBack() throws {
        let h = hostLike("so ")
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        h.typeNotifying("browns ")
        #expect(user.info(for: "browns")?.uses == 1)
        loseTrack(h)
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(h.text == "so brown ")
        // The use of the word as first committed moves to the word chosen.
        #expect(user.info(for: "browns") == nil)
        #expect(user.info(for: "brown")?.uses == 1)
        let third = h.state.suggestions[2]
        h.engine.swipe(.down)
        #expect(user.info(for: "brown") == nil)
        #expect(user.info(for: third.lowercased())?.uses == 1)

        // A word read from the text (not committed lately) has only the new choice counted.
        let fresh = EngineHarness(text: "so browns ", resources: Self.resources())
        let freshUser = try #require(fresh.resources.userDictionary(for: .enNZ))
        fresh.engine.swipe(.down)
        #expect(freshUser.info(for: "brown")?.uses == 1)
        #expect(freshUser.info(for: "browns") == nil)
    }

    @Test func backspaceAfterAPickedUpWordOnlyDeletes() {
        let h = EngineHarness(text: "so browns ", resources: Self.resources())
        h.engine.swipe(.down)
        #expect(h.text == "so brown ")
        h.engine.backspace()
        #expect(h.text == "so brown")
        #expect(h.state.suggestionKind == .none)
    }

    @Test func swipeLeftDeletesAPickedUpWord() {
        let h = EngineHarness(text: "so browns ", resources: Self.resources())
        h.engine.swipe(.up)
        h.engine.swipe(.left)
        #expect(h.text == "so ")
    }

    @Test func nothingFromASensitiveFieldIsRemembered() {
        let h = EngineHarness(text: "so ", traits: TextFieldTraits(isSecureEntry: true), resources: Self.resources())
        h.type("brownfx ")
        // The same document, no longer secure: the word is read from the text, not remembered.
        h.document.traits = TextFieldTraits()
        loseTrack(h)
        h.engine.swipe(.up)
        #expect(h.state.suggestions.first == "brownfx")
        #expect(h.state.suggestions.count > 1)
    }

    @Test func movingTheCursorAfterAWordShowsItsCorrections() {
        let h = EngineHarness(text: "The quick browns fox", resources: Self.resources())
        h.engine.setDocument(NilAtEndDocument(h.document))
        h.document.setCursor(characterIndex: 16)
        h.engine.documentDidChange()
        #expect(h.text == "The quick browns fox")
        #expect(h.state.suggestionKind == .committedWord)
        #expect(h.state.suggestions.first == "browns")
        #expect(h.state.selectedIndex == 0)
        // The host reporting it again changes nothing.
        h.engine.documentDidChange()
        #expect(h.state.suggestionKind == .committedWord)
        // Not with the cursor at the start of the next word.
        h.document.setCursor(characterIndex: 17)
        h.engine.documentDidChange()
        #expect(h.state.suggestionKind == .none)
        // The keyboard's own edits don't bring it up.
        h.document.setCursor(characterIndex: h.text.count)
        h.engine.documentDidChange()
        h.engine.swipe(.left)
        h.engine.documentDidChange()
        #expect(h.text == "The quick browns ")
        #expect(h.state.suggestionKind == .none)
    }

    @Test func theSpaceBarShowsTheWordWhenItLetsGoOfTheCursor() {
        let h = EngineHarness(text: "The quick browns fox", resources: Self.resources())
        h.engine.setDocument(NilAtEndDocument(h.document))
        h.engine.beginCursorMovement()
        h.engine.moveCursor(by: -2)
        h.engine.documentDidChange()
        h.engine.moveCursor(by: -2)
        h.engine.documentDidChange()
        #expect(h.document.before == "The quick browns")
        #expect(h.state.suggestionKind == .none)
        h.engine.endCursorMovement()
        #expect(h.state.suggestionKind == .committedWord)
        #expect(h.state.suggestions.first == "browns")
        h.engine.swipe(.down)
        #expect(h.text == "The quick brown fox")
    }

    @Test(.enabled(if: DecoderAccuracyTests.hasRealDictionary)) func brownfxWithTheRealDictionary() throws {
        let resources = try #require(SplitTypingTests.realResources)
        let h = EngineHarness(text: "The quick ", resources: resources)
        h.engine.setDocument(SentenceContextDocument(h.document))
        h.typeNotifying("brownfx ")
        loseTrack(h)
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(h.state.suggestions.first == "brownfx")
        #expect(h.state.selectedIndex == 1)
        #expect(h.text == "The quick \(h.state.suggestions[1]) ")

        // Read from the text, "browns" offers "brown" first.
        let t = EngineHarness(text: "The quick browns ", resources: resources)
        t.engine.swipe(.down)
        #expect(t.text == "The quick brown ")
    }
}

extension PickUpWordTests {
    @Test func aSwipeInsideSomethingThatIsntAPlainWordLeavesTheCursor() {
        for (text, cursor) in [("at 5pm ok", 4), ("see google.com", 9), ("so browns", 5)] {
            let h = EngineHarness(text: text, resources: Self.resources())
            h.document.setCursor(characterIndex: cursor)
            let before = h.document.before
            h.engine.swipe(.down)
            if text == "so browns" {
                // A plain word is picked up.
                #expect(h.text == "so brown")
            } else {
                #expect(h.document.before == before, "\(text)")
                #expect(h.text == text)
            }
        }
    }
}

/// Hosts that share only part of the text, or lag behind the cursor, never get a word picked
/// up from a fragment or from text that is no longer before the cursor.
@MainActor
@Suite struct PickUpSafetyTests {
    @Test func aContextCutInTheMiddleOfAWordIsntPickedUp() {
        let h = EngineHarness(text: "I like browns", resources: PickUpWordTests.resources())
        h.document.contextLimit = 4
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        h.engine.swipe(.up)
        h.engine.documentDidChange()
        #expect(h.text == "I like browns")
        #expect(h.state.suggestionKind != .committedWord)

        // Nor with the cursor inside the word: it stays where it is.
        let inside = EngineHarness(text: "I like browns fox", resources: PickUpWordTests.resources())
        inside.document.contextLimit = 4
        inside.document.setCursor(characterIndex: 11)
        inside.engine.documentDidChange()
        inside.engine.swipe(.down)
        inside.engine.documentDidChange()
        #expect(inside.text == "I like browns fox")
        #expect(inside.document.before == "I like brow")
    }

    @Test func aContextCutByCharactersAfterEmojiIsntTakenAsWhole() {
        // Emoji are two UTF-16 units each, so a context of six emoji is longer in units than
        // the six letters the host shares later; it is no longer in characters.
        let h = EngineHarness(text: "😀😀😀😀😀😀 thebrowns", resources: PickUpWordTests.resources())
        h.document.contextLimit = 6
        h.document.setCursor(characterIndex: 6)
        h.engine.documentDidChange()
        h.document.setCursor(characterIndex: h.text.count)
        h.engine.documentDidChange()
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(h.text == "😀😀😀😀😀😀 thebrowns")
    }

    @Test func anotherFieldStartsTheLongestContextAgain() {
        let h = EngineHarness(text: "I like these browns", resources: PickUpWordTests.resources())
        h.engine.documentDidChange()
        // The host moves to another field without the keyboard being set up again; it shares
        // only six characters there.
        h.document.documentIdentifier = UUID()
        h.document.replaceAll(with: "thebrowns")
        h.document.contextLimit = 6
        h.engine.documentDidChange()
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(h.text == "thebrowns")
    }

    @Test func aSwipeInsideTheFirstWordPicksItUp() {
        // "bro" is known to start the text (the host has shared more), but "browns", once the
        // cursor is at its end, is longer than anything shared so far.
        let h = EngineHarness(text: "browns fox", resources: PickUpWordTests.resources())
        h.document.setCursor(characterIndex: 5)
        h.engine.documentDidChange()
        h.document.setCursor(characterIndex: 3)
        h.engine.documentDidChange()
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(h.document.before == "brown")
        #expect(h.text == "brown fox")
    }

    @Test func aWordAtTheStartOfTheContextIsPickedUpWhenItIsKnownToStartThere() {
        // The host has shared more before, so this shorter context is the whole text.
        let h = EngineHarness(text: "browns fox jumps", resources: PickUpWordTests.resources())
        h.engine.documentDidChange()
        h.document.setCursor(characterIndex: 6)
        h.engine.documentDidChange()
        h.engine.swipe(.down)
        #expect(h.text == "brown fox jumps")

        // A word the keyboard committed lately, exactly as the context shows it.
        let recent = EngineHarness(text: "I like ", resources: PickUpWordTests.resources())
        recent.document.contextLimit = 7
        recent.typeNotifying("browns ")
        #expect(recent.text == "I like browns ")
        recent.document.setCursor(characterIndex: 0)
        recent.engine.documentDidChange()
        recent.document.setCursor(characterIndex: recent.text.count)
        recent.engine.swipe(.down)
        #expect(recent.text == "I like brown ")
    }

    @Test func aLaggingHostAfterTheSpaceBarMovesTheCursorChangesNothing() {
        // The reviewer's case: "cat dog", the cursor dragged to after "cat" and on by one.
        let inner = InMemoryTextDocument("cat dog")
        let h = EngineHarness(text: "", resources: PickUpWordTests.resources())
        let lagging = LaggingCursorDocument(inner)
        h.engine.setDocument(lagging)
        h.engine.beginCursorMovement()
        h.engine.moveCursor(by: -4)
        lagging.catchUp()
        h.engine.documentDidChange()
        h.engine.moveCursor(by: 1)
        h.engine.endCursorMovement()
        // The host still shows the cursor after "cat": nothing is shown or changed.
        #expect(h.state.suggestionKind != .committedWord)
        h.engine.swipe(.down)
        h.engine.swipe(.up)
        #expect(inner.text == "cat dog")
        #expect(inner.before == "cat ")
    }

    @Test func aHostSeveralMovesBehindChangesNothing() {
        // The reviewer's case: the host shows each state in between, three moves behind, so
        // part way through it shows the cursor after "browns" while it is really after "brow".
        for step in [0.0, 1.0] {
            let h = EngineHarness(text: "", resources: PickUpWordTests.resources())
            h.clock.step = step
            let inner = InMemoryTextDocument("xx browns fox")
            let lagging = LagByMovesDocument(inner, lag: 3)
            h.engine.setDocument(lagging)
            h.engine.documentDidChange()
            h.engine.beginCursorMovement()
            for _ in 0..<6 {
                h.engine.moveCursor(by: -1)
                h.engine.documentDidChange()
            }
            h.engine.endCursorMovement()
            h.engine.documentDidChange()
            #expect(h.state.suggestionKind != .committedWord)
            h.engine.swipe(.down)
            h.engine.documentDidChange()
            h.engine.swipe(.up)
            #expect(inner.text == "xx browns fox")
            #expect(inner.before == "xx brow")
            // Once the host shows where the cursor really is, a swipe inside the word works.
            lagging.lag = 0
            h.engine.documentDidChange()
            h.engine.swipe(.down)
            h.engine.documentDidChange()
            #expect(inner.text == "xx brown fox", "step \(step)")
        }
    }

    @Test func aDragPastTheEndShowsNothingUntilTheHostSettles() {
        // The space bar dragged right with the cursor already at the end: nothing moves, which
        // can't be told from a host that hasn't shown the move yet, so nothing is read until the
        // host has shown the same thing for `lostSettleInterval`.
        for nilAtEnd in [false, true] {
            let h = EngineHarness(text: "I like browns", resources: PickUpWordTests.resources())
            h.clock.step = 0
            if nilAtEnd { h.engine.setDocument(NilAtEndDocument(h.document)) }
            h.engine.documentDidChange()
            h.engine.beginCursorMovement()
            h.engine.moveCursor(by: 2)
            h.engine.endCursorMovement()
            h.engine.documentDidChange()
            #expect(h.state.suggestionKind != .committedWord)
            h.engine.swipe(.down)
            h.engine.documentDidChange()
            #expect(h.text == "I like browns")
            h.clock.now += TypingEngine.lostSettleInterval + 0.1
            h.engine.swipe(.down)
            h.engine.documentDidChange()
            #expect(h.text == "I like brown")
        }
    }

    @Test func scrollingAtTheEdgePastTheEndStillLetsTheWordBeChangedOnceTheHostSettles() {
        // Resting at the side of the screen moves a character at a time, and goes on at the end.
        let h = EngineHarness(text: "I like browns", resources: PickUpWordTests.resources())
        h.document.adjustTextPosition(byCharacterOffset: -11)
        h.engine.documentDidChange()
        h.clock.step = 0
        h.engine.beginCursorMovement()
        for _ in 0..<100 {
            h.engine.moveCursor(by: 1)
            h.engine.documentDidChange()
            h.clock.now += 0.035
        }
        h.engine.endCursorMovement()
        h.engine.documentDidChange()
        h.engine.swipe(.down)
        #expect(h.text == "I like browns")
        h.clock.now += TypingEngine.lostSettleInterval + 0.1
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(h.text == "I like brown")
    }

    @Test func aDragPastTheEndOfALineOnALaggingHostChangesNothing() {
        // The host shares the after-context only to the end of the line, and still shows the
        // cursor at the end of "browns" when it is really after the "f" of the next line.
        let h = EngineHarness(text: "", resources: PickUpWordTests.resources())
        h.clock.step = 0.01
        let inner = InMemoryTextDocument("I like browns\nfox")
        inner.setCursor(characterIndex: 13)
        let lagging = LaggingLineDocument(inner)
        h.engine.setDocument(lagging)
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        h.engine.moveCursor(by: 2)
        h.engine.endCursorMovement()
        h.engine.documentDidChange()
        #expect(inner.before == "I like browns\nf")
        #expect(h.state.suggestionKind != .committedWord)
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text == "I like browns\nfox")
        // Dragging back while the host still shows the cursor where it was: where the cursor is
        // isn't known, so nothing is read either.
        h.engine.beginCursorMovement()
        h.engine.moveCursor(by: -2)
        h.engine.endCursorMovement()
        h.engine.documentDidChange()
        #expect(inner.before == "I like browns")
        #expect(h.state.suggestionKind != .committedWord)
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text == "I like browns\nfox")
    }

    @Test func aDragPastTheStartAndBackShowsTheWordOnceTheHostSettles() {
        // Past the start of the text where the cursor is isn't known, however well the host
        // keeps up: what it shows is read once it has shown the same thing for a while.
        let h = EngineHarness(text: "browns fox", resources: PickUpWordTests.resources())
        h.clock.step = 0
        h.engine.setDocument(NilAtStartDocument(h.document))
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        h.engine.moveCursor(by: -12)
        h.engine.moveCursor(by: 6)
        h.engine.endCursorMovement()
        h.engine.documentDidChange()
        #expect(h.document.before == "browns")
        #expect(h.state.suggestionKind != .committedWord)
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(h.text == "browns fox")
        h.clock.now += TypingEngine.lostSettleInterval + 0.1
        h.engine.documentDidChange()
        #expect(h.state.suggestionKind == .committedWord)
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(h.text == "brown fox")
    }

    @Test func aDragFromTheStartOfTheTextShowsTheWord() {
        // Hosts that share no before-context at the start of the text (nil, not "").
        for steps in [[6], [1, 2, 3]] {
            let h = EngineHarness(text: "browns fox", resources: PickUpWordTests.resources())
            h.engine.setDocument(NilAtStartDocument(h.document))
            h.engine.documentDidChange()
            h.document.setCursor(characterIndex: 0)
            h.engine.documentDidChange()
            h.engine.beginCursorMovement()
            for step in steps {
                h.engine.moveCursor(by: step)
                h.engine.documentDidChange()
            }
            h.engine.endCursorMovement()
            h.engine.documentDidChange()
            #expect(h.document.before == "browns", "steps \(steps)")
            #expect(h.state.suggestionKind == .committedWord)
            h.engine.swipe(.down)
            h.engine.documentDidChange()
            #expect(h.text == "brown fox")
        }
    }

    @Test func aDragFromTheStartOfTheTextMovesTheWholeWayOnALaggingHost() {
        // The simulator case: "ree" left with the cursor at its start, the space bar dragged
        // right a character at a time while the host still shows the cursor at the start.
        let h = EngineHarness(text: "", resources: PickUpWordTests.resources())
        h.clock.step = 0
        let inner = InMemoryTextDocument("ree fox")
        let lagging = LaggingCursorDocument(inner)
        h.engine.setDocument(NilAtStartDocument(lagging))
        h.engine.documentDidChange()
        inner.setCursor(characterIndex: 0)
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        for _ in 0..<3 {
            h.engine.moveCursor(by: 1)
            h.engine.documentDidChange()
        }
        h.engine.endCursorMovement()
        #expect(inner.before == "ree")
        #expect(h.state.suggestionKind != .committedWord)
        lagging.catchUp()
        h.engine.documentDidChange()
        #expect(h.state.suggestionKind == .committedWord)
        #expect(h.state.suggestions.first == "ree")
    }

    @Test func aDragAfterTheUserMovesTheCursorStartsFromWhereTheyPutIt() {
        // The host catches up, and the user taps into "bro|wns" before it reports it.
        let h = EngineHarness(text: "", resources: PickUpWordTests.resources())
        h.clock.step = 0.01
        let inner = InMemoryTextDocument("browns fox")
        let lagging = LaggingCursorDocument(inner)
        h.engine.setDocument(lagging)
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        h.engine.moveCursor(by: -4)
        h.engine.endCursorMovement()
        lagging.catchUp()
        inner.setCursor(characterIndex: 3)
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        h.engine.moveCursor(by: 3)
        h.engine.endCursorMovement()
        #expect(inner.before == "browns")
        lagging.catchUp()
        h.engine.documentDidChange()
        #expect(h.state.suggestionKind == .committedWord)
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text == "brown fox")
    }

    @Test func aReportAfterTheWaitIsReadUnlessItIsTheLastOneBeforeIt() {
        for userTaps in [false, true] {
            let h = EngineHarness(text: "", resources: PickUpWordTests.resources())
            h.clock.step = 0
            let inner = InMemoryTextDocument("browns fox jumps")
            let lagging = LaggingCursorDocument(inner)
            h.engine.setDocument(lagging)
            h.engine.documentDidChange()
            h.engine.beginCursorMovement()
            h.engine.moveCursor(by: -6)
            h.engine.endCursorMovement()
            h.engine.documentDidChange()
            h.clock.now += 0.6
            if userTaps {
                // The user taps after "browns" well after the wait, and that is the first report
                // since: it is read.
                lagging.catchUp()
                inner.setCursor(characterIndex: 6)
                h.engine.documentDidChange()
                #expect(h.state.suggestionKind == .committedWord)
                #expect(h.state.suggestions.first == "browns")
                h.engine.swipe(.down)
                #expect(inner.text == "brown fox jumps")
            } else {
                // Still the text from before the move: never read.
                h.engine.documentDidChange()
                #expect(h.state.suggestionKind != .committedWord)
                h.engine.swipe(.down)
                #expect(inner.text == "browns fox jumps")
            }
        }
    }

    @Test func aDragBackIntoTheSentenceBeforeWorksWhereTheHostSharesOneSentence() {
        // Like Apple Notes: the context goes back only to the start of the sentence, so a move
        // past it goes on past text the keyboard hasn't seen. The cursor's place is then lost
        // until the host has shown the same thing for the settle time after the release.
        let h = EngineHarness(text: "I saw browns. The fox", resources: PickUpWordTests.resources())
        h.clock.step = 0
        h.engine.setDocument(SentenceContextDocument(h.document))
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        h.engine.moveCursor(by: -8)
        h.engine.documentDidChange()
        #expect(h.document.before == "I saw browns.")
        h.engine.moveCursor(by: -1)
        h.engine.documentDidChange()
        h.engine.endCursorMovement()
        h.engine.swipe(.down)
        #expect(h.text == "I saw browns. The fox")
        h.clock.now += TypingEngine.lostSettleInterval + 0.1
        h.engine.documentDidChange()
        #expect(h.state.suggestionKind == .committedWord)
        h.engine.swipe(.down)
        #expect(h.text == "I saw brown. The fox")
    }

    @Test func aDragOverEmojiMovesByWholeCharacters() {
        let h = EngineHarness(text: "", resources: PickUpWordTests.resources())
        h.clock.step = 0
        let inner = InMemoryTextDocument("browns 😀😀 x")
        let lagging = LaggingCursorDocument(inner)
        h.engine.setDocument(lagging)
        h.engine.beginCursorMovement()
        // The host still shows the cursor at the end for all three moves.
        h.engine.moveCursor(by: -2)
        h.engine.moveCursor(by: -2)
        h.engine.moveCursor(by: -1)
        h.engine.endCursorMovement()
        #expect(inner.before == "browns")
        lagging.catchUp()
        h.engine.documentDidChange()
        #expect(h.state.suggestionKind == .committedWord)
        h.engine.swipe(.down)
        #expect(inner.text == "brown 😀😀 x")
    }

    @Test func theWordIsShownOnceTheHostCatchesUp() {
        let h = EngineHarness(text: "", resources: PickUpWordTests.resources())
        let inner = InMemoryTextDocument("browns fox")
        let lagging = LaggingCursorDocument(inner)
        h.engine.setDocument(lagging)
        h.engine.beginCursorMovement()
        h.engine.moveCursor(by: -3)
        lagging.catchUp()
        h.engine.documentDidChange()
        h.engine.moveCursor(by: -1)
        h.engine.endCursorMovement()
        #expect(h.state.suggestionKind != .committedWord)
        h.engine.swipe(.down)
        #expect(inner.text == "browns fox")
        lagging.catchUp()
        h.engine.documentDidChange()
        #expect(h.state.suggestionKind == .committedWord)
        #expect(h.state.suggestions.first == "browns")
        h.engine.swipe(.down)
        #expect(inner.text == "brown fox")
    }

    @Test func aSwipeInsideAWordGivesUpIfTheHostIsSlow() {
        let h = EngineHarness(text: "The quick browns fox", resources: PickUpWordTests.resources())
        h.clock.step = 0
        let lagging = LaggingCursorDocument(h.document)
        h.engine.setDocument(lagging)
        h.document.setCursor(characterIndex: 13)
        h.engine.documentDidChange()
        h.engine.swipe(.down)
        h.clock.now += 0.6
        lagging.catchUp()
        h.engine.documentDidChange()
        // Too late to change the word; it is only shown.
        #expect(h.text == "The quick browns fox")
        #expect(h.document.before == "The quick browns")
        #expect(h.state.selectedIndex == 0)
    }

    @Test func aSwipeInsideAWordIsForgottenWhenTheHostShowsAnotherMove() {
        let h = EngineHarness(text: "The quick browns fox", resources: PickUpWordTests.resources())
        h.clock.step = 0
        let lagging = LaggingCursorDocument(h.document)
        h.engine.setDocument(lagging)
        h.document.setCursor(characterIndex: 13)
        h.engine.documentDidChange()
        h.engine.swipe(.down)
        // The user taps somewhere else before the host shows the move.
        lagging.catchUp()
        h.document.setCursor(characterIndex: 3)
        h.engine.documentDidChange()
        h.document.setCursor(characterIndex: 16)
        h.engine.documentDidChange()
        #expect(h.text == "The quick browns fox")
        #expect(h.state.selectedIndex == 0)
    }
}

/// Swiping through a word picked up from the text and back to it learns nothing.
@MainActor
@Suite struct PickUpLearningTests {
    @Test func lookingAtAWordReadFromTheTextLearnsNothing() throws {
        let h = EngineHarness(text: "The quick brownfx ", resources: PickUpWordTests.resources())
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        let chosen = try #require(h.state.selectedIndex.map { h.state.suggestions[$0] })
        #expect(chosen != "brownfx")
        #expect(user.info(for: chosen.lowercased())?.uses == 1)
        h.engine.swipe(.up)
        h.engine.documentDidChange()
        #expect(h.text == "The quick brownfx ")
        #expect(user.info(for: "brownfx") == nil)
        #expect(user.info(for: chosen.lowercased()) == nil)
        #expect(user.items().isEmpty)
    }

    @Test func goingBackToTheLettersTypedOfAWordCommittedLatelyKeepsThem() throws {
        // "teh" was corrected to "the"; picked up again, its first item is "teh" as typed, so
        // choosing it is keeping it on purpose and learns it at once, as for a word just committed.
        let h = EngineHarness(text: "so ", resources: PickUpWordTests.resources())
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        h.typeNotifying("teh ")
        #expect(h.text == "so the ")
        h.document.setCursor(characterIndex: 0)
        h.engine.documentDidChange()
        h.document.setCursor(characterIndex: h.text.count)
        h.engine.swipe(.up)
        #expect(h.state.suggestions.first == "teh")
        for _ in 0..<h.state.suggestions.count where h.state.selectedIndex != 0 {
            h.engine.swipe(.up)
        }
        #expect(h.text == "so teh ")
        let minimum = DecoderTuning().learnedWordMinimumUses
        #expect(user.info(for: "teh")?.uses == minimum)
    }

    @Test func lookingAtAWordCommittedLatelyKeepsItsUse() throws {
        let h = EngineHarness(text: "so ", resources: PickUpWordTests.resources())
        let user = try #require(h.resources.userDictionary(for: .enNZ))
        h.typeNotifying("browns ")
        #expect(user.info(for: "browns")?.uses == 1)
        h.document.setCursor(characterIndex: 0)
        h.engine.documentDidChange()
        h.document.setCursor(characterIndex: h.text.count)
        h.engine.swipe(.down)
        #expect(h.text == "so brown ")
        #expect(user.info(for: "browns") == nil)
        h.engine.swipe(.up)
        #expect(h.text == "so browns ")
        #expect(user.info(for: "browns")?.uses == 1)
        #expect(user.info(for: "brown") == nil)
    }
}

/// Working out where the space bar moved the cursor, and when the host shows it.
@Suite struct CursorMoveTests {
    private func context(_ before: String?, _ after: String?) -> CursorMove.Context {
        CursorMove.Context(before: before, after: after)
    }

    @Test func aMoveWithinTheContextIsExpectedExactly() {
        let left = CursorMove.plan(characters: -2, before: "xx browns", after: " fox")
        #expect(left.units == -2)
        #expect(left.expected == [CursorMove.Expected(before: "xx brow", after: "ns fox")])
        let move = CursorMove(expected: left.expected, until: 0)
        #expect(move.exact?.before == "xx brow")
        #expect(move.isShown(in: context("xx brow", "ns fox")))
        // A host that cuts its context short still shows it.
        #expect(move.isShown(in: context("brow", "ns f")))
        // The state before the move, or part way, doesn't.
        #expect(!move.isShown(in: context("xx browns", " fox")))
        #expect(!move.isShown(in: context("xx brown", "s fox")))
        #expect(!move.isShown(in: context(nil, nil)))
    }

    @Test func emojiMoveByTheirUnits() {
        #expect(CursorMove.plan(characters: -2, before: "a 😀😀", after: "").units == -4)
        #expect(CursorMove.plan(characters: 1, before: "a", after: "🇳🇿 b").units == 4)
    }

    @Test func aMovePastTheContextExpectsOnlyTextNotSeen() {
        let right = CursorMove.plan(characters: 2, before: "I like browns", after: "")
        #expect(right.units == 2)
        let move = CursorMove(expected: right.expected, until: 0)
        // Stopping at the end of the text looks just like a host that hasn't shown the move yet,
        // so it isn't taken to show it.
        #expect(!move.isShown(in: context("I like browns", nil)))
        #expect(move.exact == nil)
        // The host had cut its after-context short and the cursor went on.
        #expect(move.isShown(in: context("I like brownsab", "c")))
        #expect(!move.isShown(in: context("I like brownsa", "bc")))

        let left = CursorMove.plan(characters: -3, before: "ab", after: " cd")
        #expect(left.units == -3)
        let back = CursorMove(expected: left.expected, until: 0)
        #expect(!back.isShown(in: context("", "ab cd")))
        #expect(back.isShown(in: context("Hi.", " ab cd")))
        #expect(!back.isShown(in: context("ab", " cd")))
    }

    @Test func noBeforeContextCountsAsTheStartOfTheText() {
        // Some hosts share no before-context at the start of the text.
        let start = CursorMove.start(from: context(nil, "browns fox"))
        #expect(start.before == "")
        #expect(start.after == "browns fox")
        // With nothing shared on either side, where the cursor is isn't known.
        #expect(CursorMove.start(from: context(nil, nil)).before == nil)
        let left = CursorMove.plan(characters: -3, before: "bro", after: "wns")
        #expect(CursorMove(expected: left.expected, until: 0).isShown(in: context(nil, "browns")))
    }

    @Test func aMoveWithNoContextIsNeverShown() {
        let plan = CursorMove.plan(characters: -3, before: nil, after: "")
        #expect(plan.units == -3)
        #expect(plan.expected.isEmpty)
        #expect(!CursorMove(expected: plan.expected, until: 0).isShown(in: context("", "")))
    }
}
