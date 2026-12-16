import Foundation
import Testing
@testable import KeyboardCore

/// Lags like `LaggingCursorDocument`, and shares at most `limit` characters either side.
@MainActor final class LaggingLimitedDocument: TextDocument {
    let inner: InMemoryTextDocument
    let limit: Int
    private var shown: (before: String, after: String)?
    init(_ inner: InMemoryTextDocument, limit: Int) {
        self.inner = inner
        self.limit = limit
    }
    var documentContextBeforeInput: String? { String((shown?.before ?? inner.before).suffix(limit)) }
    var documentContextAfterInput: String? {
        let after = String((shown?.after ?? inner.after).prefix(limit))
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

/// Lags like `LaggingCursorDocument`, and can share no context at all for a moment (`blank`).
@MainActor final class LaggingBlinkDocument: TextDocument {
    let inner: InMemoryTextDocument
    var blank = false
    private var shown: (before: String, after: String)?
    init(_ inner: InMemoryTextDocument) { self.inner = inner }
    var documentContextBeforeInput: String? { blank ? nil : (shown?.before ?? inner.before) }
    var documentContextAfterInput: String? {
        if blank { return nil }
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

/// Keeps up with the cursor, but can be made to report a stale context (`stale`), as a host
/// that reports out of order might.
@MainActor final class OutOfOrderDocument: TextDocument {
    let inner: InMemoryTextDocument
    var stale: (before: String, after: String)?
    init(_ inner: InMemoryTextDocument) { self.inner = inner }
    var documentContextBeforeInput: String? { stale?.before ?? inner.before }
    var documentContextAfterInput: String? {
        let after = stale?.after ?? inner.after
        return after.isEmpty ? nil : after
    }
    var selectedText: String? { nil }
    var hasText: Bool { inner.hasText }
    var traits: TextFieldTraits { inner.traits }
    var documentIdentifier: UUID? { inner.documentIdentifier }
    func insertText(_ text: String) { inner.insertText(text) }
    func deleteBackward() { inner.deleteBackward() }
    func adjustTextPosition(byCharacterOffset offset: Int) { inner.adjustTextPosition(byCharacterOffset: offset) }
}

/// A swipe down or up after a space-bar drag never changes the text beside the real cursor,
/// however a host lags, cuts its context short or reports it out of order.
@MainActor
@Suite struct LaggingHostTests {
    private func harness() -> EngineHarness {
        let h = EngineHarness(text: "", resources: PickUpWordTests.resources())
        h.clock.step = 0.01
        return h
    }

    @Test(arguments: [("I browns\nhi all go", 8, 8), ("s browns\nhi all go", 8, 7)])
    func aDragPastTheEndOfALineByTheWholeContextChangesNothing(text: String, cursor: Int, move: Int) {
        // The move right goes past the line the host shares by as many characters as it shares
        // before the cursor, so the context from before the move agrees with the one expected
        // as far as it goes.
        let h = harness()
        let inner = InMemoryTextDocument(text)
        inner.setCursor(characterIndex: cursor)
        h.engine.setDocument(LaggingLineDocument(inner))
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        h.engine.moveCursor(by: move)
        h.engine.endCursorMovement()
        h.engine.documentDidChange()
        #expect(h.state.suggestionKind != .committedWord)
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text == text)
    }

    @Test func aDragToTheEdgeOfACutShortContextChangesNothing() {
        // The host shares seven characters either side. The drag left goes to exactly the start
        // of the context, so the move is expected with nothing known before the cursor, which
        // the context from before the move (after a "browns" too) agrees with.
        let h = harness()
        let inner = InMemoryTextDocument("dog browns browns")
        inner.setCursor(characterIndex: 10)
        let lagging = LaggingLimitedDocument(inner, limit: 7)
        h.engine.setDocument(lagging)
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        h.engine.moveCursor(by: -7)
        h.engine.endCursorMovement()
        h.engine.documentDidChange()
        #expect(inner.before == "dog")
        #expect(h.state.suggestionKind != .committedWord)
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text == "dog browns browns")
        // Once the host shows the move, the word is shown.
        lagging.catchUp()
        h.engine.documentDidChange()
        #expect(h.state.suggestionKind == .committedWord)
        #expect(h.state.suggestions.first == "dog")
    }

    @Test func aStateInBetweenReportedAfterTheWaitIsNeverRead() {
        // The host is four moves behind, and after the wait catches up by one: still a state
        // in between, with the cursor after "browns" when it is really after "brow".
        let h = harness()
        h.clock.step = 0
        let inner = InMemoryTextDocument("xx browns fox")
        let lagging = LagByMovesDocument(inner, lag: 4)
        h.engine.setDocument(lagging)
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        for _ in 0..<6 {
            h.engine.moveCursor(by: -1)
            h.engine.documentDidChange()
        }
        h.engine.endCursorMovement()
        h.engine.documentDidChange()
        h.clock.now += 0.6
        lagging.lag = 3
        h.engine.documentDidChange()
        #expect(h.state.suggestionKind != .committedWord)
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text == "xx browns fox")
    }

    @Test func aTapDuringTheWaitIsRead() {
        // The user taps after "browns" before the wait is over, having let go of the space bar.
        let h = harness()
        h.clock.step = 0
        let inner = InMemoryTextDocument("browns fox jumps")
        let lagging = LaggingCursorDocument(inner)
        h.engine.setDocument(lagging)
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        h.engine.moveCursor(by: -6)
        h.engine.endCursorMovement()
        h.engine.documentDidChange()
        lagging.catchUp()
        inner.setCursor(characterIndex: 6)
        h.engine.documentDidChange()
        #expect(h.state.suggestionKind == .committedWord)
        #expect(h.state.suggestions.first == "browns")
        h.clock.now += 0.6
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text == "brown fox jumps")
    }

    @Test func aTapDuringTheDragWaitsForTheHost() {
        // While the space bar still holds the cursor, nothing new the host shows is read.
        let h = harness()
        h.clock.step = 0
        let inner = InMemoryTextDocument("browns fox jumps")
        let lagging = LaggingCursorDocument(inner)
        h.engine.setDocument(lagging)
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        h.engine.moveCursor(by: -6)
        lagging.catchUp()
        inner.setCursor(characterIndex: 6)
        h.engine.documentDidChange()
        h.engine.swipe(.down)
        #expect(inner.text == "browns fox jumps")
    }

    @Test func aHostSharingNothingForAMomentChangesNothing() {
        // A lagging host shares no context at all for a moment, then the text from before the
        // move again.
        let h = harness()
        let inner = InMemoryTextDocument("I browns fox")
        inner.setCursor(characterIndex: 8)
        let blinking = LaggingBlinkDocument(inner)
        h.engine.setDocument(blinking)
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        h.engine.moveCursor(by: 4)
        h.engine.endCursorMovement()
        blinking.blank = true
        h.engine.documentDidChange()
        blinking.blank = false
        h.engine.documentDidChange()
        #expect(inner.before == "I browns fox")
        #expect(h.state.suggestionKind != .committedWord)
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text == "I browns fox")
    }

    @Test func aStaleReportAfterTheMoveIsShownChangesNothing() {
        // The host shows the move, then reports the context from before it again: the text is
        // left alone until it shows the move again.
        let h = harness()
        h.clock.step = 0
        let inner = InMemoryTextDocument("I like browns fox")
        let host = OutOfOrderDocument(inner)
        h.engine.setDocument(host)
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        h.engine.moveCursor(by: -4)
        h.engine.endCursorMovement()
        h.engine.documentDidChange()
        #expect(h.state.suggestions.first == "browns")
        host.stale = ("I like browns fox", "")
        h.engine.documentDidChange()
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        h.engine.swipe(.down)
        #expect(inner.text == "I like browns fox")
        host.stale = nil
        h.engine.documentDidChange()
        #expect(h.state.suggestions.first == "browns")
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text == "I like brown fox")
        // Further swipes step on from the engine's own change.
        h.engine.swipe(.up)
        h.engine.documentDidChange()
        #expect(inner.text == "I like browns fox")
        // A stale report then still changes nothing.
        host.stale = ("I like browns fox", "")
        h.engine.swipe(.down)
        #expect(inner.text == "I like browns fox")
    }

    @Test func aStaleReportAtTheSwipeChangesNothing() {
        // The word was shown from the move; as the user swipes, the host shares a different
        // context (one that agrees with the move as far as it goes) before telling the keyboard
        // anything changed. Only the context the move was shown with is trusted.
        let h = harness()
        h.clock.step = 0
        let inner = InMemoryTextDocument("I like browns fox")
        let host = OutOfOrderDocument(inner)
        h.engine.setDocument(host)
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        h.engine.moveCursor(by: -4)
        h.engine.endCursorMovement()
        h.engine.documentDidChange()
        #expect(h.state.suggestions.first == "browns")
        host.stale = ("I like browns", " fox jumps")
        h.engine.swipe(.down)
        #expect(inner.text == "I like browns fox")
    }

    @Test func aTapAfterTheMoveIsShownIsRead() {
        // The user taps elsewhere soon after the host shows the move: that is read straight away.
        let h = harness()
        h.clock.step = 0
        let inner = InMemoryTextDocument("I like browns fox")
        h.engine.setDocument(OutOfOrderDocument(inner))
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        h.engine.moveCursor(by: -4)
        h.engine.endCursorMovement()
        h.engine.documentDidChange()
        inner.setCursor(characterIndex: 6)
        h.engine.documentDidChange()
        #expect(h.state.suggestions.first == "like")
        h.engine.swipe(.down)
        #expect(inner.text != "I like browns fox")
        #expect(inner.text.hasSuffix(" browns fox"))
    }

    /// A drag of `steps` moves left by one, the host told of each one or not.
    private func dragLeft(_ h: EngineHarness, steps: Int, notifyBetween: Bool) {
        h.engine.beginCursorMovement()
        for _ in 0..<steps {
            h.engine.moveCursor(by: -1)
            if notifyBetween { h.engine.documentDidChange() }
        }
        h.engine.endCursorMovement()
        h.engine.documentDidChange()
    }

    @Test(arguments: [true, false])
    func aStaleReportAfterAMultiStepDragChangesNothing(notifyBetween: Bool) {
        // As above, but the drag comes a character at a time, as it usually does, the host
        // showing each step: a stale report from the start of the drag, not only from the start
        // of its last step, is still known.
        let h = harness()
        h.clock.step = 0
        let inner = InMemoryTextDocument("I like browns fox")
        let host = OutOfOrderDocument(inner)
        h.engine.setDocument(host)
        h.engine.documentDidChange()
        dragLeft(h, steps: 4, notifyBetween: notifyBetween)
        #expect(h.state.suggestions.first == "browns")
        host.stale = ("I like browns fox", "")
        h.engine.documentDidChange()
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text == "I like browns fox")
        host.stale = nil
        h.engine.documentDidChange()
        #expect(h.state.suggestions.first == "browns")
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text == "I like brown fox")
    }

    @Test(arguments: [true, false])
    func aStaleReportAtTheSwipeAfterAMultiStepDragChangesNothing(notifyBetween: Bool) {
        let h = harness()
        h.clock.step = 0
        let inner = InMemoryTextDocument("I like browns fox")
        let host = OutOfOrderDocument(inner)
        h.engine.setDocument(host)
        h.engine.documentDidChange()
        dragLeft(h, steps: 4, notifyBetween: notifyBetween)
        host.stale = ("I like browns", " fox jumps")
        h.engine.swipe(.down)
        #expect(inner.text == "I like browns fox")
    }

    @Test(arguments: [true, false])
    func tappingACorrectionAfterAStaleReportChangesNothing(staleAtTheTap: Bool) {
        // A correction tapped in the row is held back just as a swipe is, and the move is kept,
        // so a swipe after it is still held back too.
        let h = harness()
        h.clock.step = 0
        let inner = InMemoryTextDocument("I like browns fox")
        let host = OutOfOrderDocument(inner)
        h.engine.setDocument(host)
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        h.engine.moveCursor(by: -4)
        h.engine.endCursorMovement()
        h.engine.documentDidChange()
        #expect(h.state.suggestions.first == "browns")
        if staleAtTheTap {
            host.stale = ("I like browns", " fox jumps")
        } else {
            host.stale = ("I like browns fox", "")
            h.engine.documentDidChange()
        }
        h.engine.selectSuggestion(at: 1)
        #expect(inner.text == "I like browns fox")
        h.engine.swipe(.down)
        #expect(inner.text == "I like browns fox")
        // Once the host shows the move again, a tapped correction changes the word.
        host.stale = nil
        h.engine.documentDidChange()
        #expect(h.state.suggestions.first == "browns")
        let correction = h.state.suggestions[1]
        h.engine.selectSuggestion(at: 1)
        #expect(inner.text == "I like \(correction) fox")
    }

    @Test(arguments: [0, 1, 2, 3], [true, false])
    func aDragThenSwipesOnAWellBehavedHost(hostIndex: Int, notifyBetween: Bool) {
        let h = harness()
        let inner = InMemoryTextDocument("Hi there. The quick browns fox")
        let hosts: [any TextDocument] = [
            inner, NilAtEndDocument(inner), NilAtStartDocument(inner), SentenceContextDocument(inner),
        ]
        h.engine.setDocument(hosts[hostIndex])
        h.engine.documentDidChange()
        dragLeft(h, steps: 4, notifyBetween: notifyBetween)
        #expect(inner.before == "Hi there. The quick browns")
        #expect(h.state.suggestions.first == "browns")
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text == "Hi there. The quick brown fox")
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text != "Hi there. The quick brown fox")
        h.engine.swipe(.up)
        h.engine.documentDidChange()
        #expect(inner.text == "Hi there. The quick brown fox")
        h.engine.swipe(.up)
        h.engine.documentDidChange()
        #expect(inner.text == "Hi there. The quick browns fox")
    }

    @Test(arguments: [true, false])
    func aDragBackAndForthToTheSamePlaceIsShown(notifyBetween: Bool) {
        // The drag passes the place it ends at: the host showing that place is no stale report.
        let h = harness()
        let inner = InMemoryTextDocument("The quick browns fox")
        h.engine.setDocument(OutOfOrderDocument(inner))
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        for step in [-1, -1, -1, -1, -1, 1] {
            h.engine.moveCursor(by: step)
            if notifyBetween { h.engine.documentDidChange() }
        }
        h.engine.endCursorMovement()
        h.engine.documentDidChange()
        #expect(inner.before == "The quick browns")
        #expect(h.state.suggestions.first == "browns")
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text == "The quick brown fox")
    }

    @Test(arguments: [
        // A tap one place back, where the drag's last step started.
        ("The quick browns fox", 10, [1, 1, 1, 1, 1, 1, 1], 16),
        // A tap back where a one-move drag started.
        ("The quick browns fox", 16, [-6], 16),
        // A tap back where a drag of several steps started.
        ("The quick browns fox", 16, [-2, -2, -2], 16),
        // A tap back on a step the drag passed, then a swipe inside a word.
        ("The quick browns fox", 10, [3, 3, 3], 16),
    ])
    func aTapBackOntoTheDragSoonAfterWaitsForTheWindow(text: String, cursor: Int, steps: [Int], tap: Int) {
        // Known limit: a tap back to a place the drag passed can't be told from a host
        // reporting that place out of order, so for `shownMoveInterval` the text isn't
        // changed; after it, the swipe works as usual.
        let h = harness()
        h.clock.step = 0
        let inner = InMemoryTextDocument(text)
        inner.setCursor(characterIndex: cursor)
        h.engine.setDocument(inner)
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        for step in steps {
            h.engine.moveCursor(by: step)
            h.engine.documentDidChange()
        }
        h.engine.endCursorMovement()
        h.engine.documentDidChange()
        inner.setCursor(characterIndex: tap)
        h.engine.documentDidChange()
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text == text)
        h.clock.now += TypingEngine.shownMoveInterval + 0.1
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text == "The quick brown fox")
    }

    /// A drag of `steps` on `host`, the host told of each move or not, then let go.
    private func drag(_ h: EngineHarness, on host: any TextDocument, steps: [Int], notifyBetween: Bool) {
        h.engine.setDocument(host)
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        for step in steps {
            h.engine.moveCursor(by: step)
            if notifyBetween { h.engine.documentDidChange() }
        }
        h.engine.endCursorMovement()
        h.engine.documentDidChange()
    }

    static let longText = "Hi there. A cat and a dog sat on the mat while we all went to town for tea. "
        + "Then the quick browns fox ran over the hill and far away to the sea."
    /// Where "browns" ends in `longText`.
    static let brownsEnd = (longText as NSString).range(of: "browns").location + 6

    /// Drags that end right after "browns": from where each starts (characters from the end of
    /// "browns"), the steps.
    static let dragsBackToTheWord: [(start: Int, steps: [Int])] = [
        // Past the word and a step back.
        (3, [-1, -1, -1, -1, 1]),
        (4, [-1, -1, -1, -1, -1, 1]),
        (4, [-1, -1, -1, -1, -1, -1, -1, 1, 1, 1]),
        (-6, [1, 1, 1, 1, 1, 1, 1, -1]),
        (4, [-2, -2, -2, 2, 2, -2]),
    ]

    @Test(arguments: [8, 12, 40], [false, true])
    func aDragBackAndForthOnAHostThatCutsItsContextShowsTheWord(limit: Int, nilAtEnd: Bool) {
        // The host shares `limit` characters either side, so a place reached from the left and
        // from the right looks the same, though the engine works out different texts for the
        // two. It is the same place, so the word is shown and changed at once, and still later.
        for (start, steps) in Self.dragsBackToTheWord {
            for notifyBetween in [true, false] {
                let label = "limit \(limit) nilAtEnd \(nilAtEnd) steps \(steps) notify \(notifyBetween)"
                let h = harness()
                let inner = InMemoryTextDocument(Self.longText)
                inner.contextLimit = limit
                inner.setCursor(characterIndex: Self.brownsEnd + start)
                drag(h, on: nilAtEnd ? NilAtEndDocument(inner) : inner, steps: steps, notifyBetween: notifyBetween)
                #expect(inner.before.hasSuffix("quick browns"), "\(label)")
                #expect(h.state.suggestions.first == "browns", "\(label) \(h.state.suggestions)")
                h.engine.swipe(.down)
                h.engine.documentDidChange()
                #expect(inner.text.contains("quick brown fox"), "\(label)")
                // Much later, the word still steps on.
                h.clock.now += 10
                h.engine.documentDidChange()
                h.engine.swipe(.up)
                h.engine.documentDidChange()
                #expect(inner.text.contains("quick browns fox"), "\(label)")
            }
        }
    }

    @Test(arguments: [nil, 8] as [Int?])
    func aCorrectionTappedAfterADragBackAndForthChangesTheWord(limit: Int?) throws {
        let h = harness()
        let inner = InMemoryTextDocument("The quick browns fox")
        inner.contextLimit = limit
        drag(h, on: inner, steps: [-1, -1, -1, -1, -1, 1], notifyBetween: true)
        #expect(h.state.suggestions.first == "browns")
        try #require(h.state.suggestions.count > 1)
        let correction = h.state.suggestions[1]
        h.engine.selectSuggestion(at: 1)
        h.engine.documentDidChange()
        #expect(inner.text == "The quick \(correction) fox")
    }

    @Test(arguments: [0, 1, 2, 3], [true, false])
    func aDragOverRepeatedTextShowsTheWord(hostIndex: Int, notifyBetween: Bool) {
        // The same word over and over: what the host shows at one place agrees, as far as it
        // goes, with places the drag passed. A context the host showed at a place is what it
        // shows there again, so those places aren't taken for this one.
        for steps in [Array(repeating: -1, count: 14), [-7, -7]] {
            let h = harness()
            let inner = InMemoryTextDocument("browns browns browns")
            let hosts: [any TextDocument] = [
                inner, NilAtEndDocument(inner), NilAtStartDocument(inner), SentenceContextDocument(inner),
            ]
            drag(h, on: hosts[hostIndex], steps: steps, notifyBetween: notifyBetween)
            #expect(inner.before == "browns")
            #expect(h.state.suggestions.first == "browns", "\(steps)")
            h.engine.swipe(.down)
            h.engine.documentDidChange()
            #expect(inner.text == "brown browns browns", "\(steps)")
        }
    }

    @Test(arguments: [8, 12, 40])
    func aDragPastTheEndAndBackOnAHostThatCutsItsContextShowsTheWordOnceTheHostSettles(limit: Int) {
        // The moves past the end leave where the cursor is unknown, and a host catching up
        // can't be told from one showing where the cursor is, so nothing is read until the host
        // has shown the same thing for `lostSettleInterval`.
        for notifyBetween in [true, false] {
            let h = harness()
            let inner = InMemoryTextDocument("The quick browns")
            inner.contextLimit = limit
            drag(h, on: inner, steps: [1, 1, 1, -1, 1], notifyBetween: notifyBetween)
            #expect(h.state.suggestionKind != .committedWord, "notify \(notifyBetween)")
            h.engine.swipe(.down)
            h.engine.documentDidChange()
            #expect(inner.text == "The quick browns", "notify \(notifyBetween)")
            h.clock.now += TypingEngine.lostSettleInterval + 0.1
            h.engine.documentDidChange()
            #expect(h.state.suggestions.first == "browns", "notify \(notifyBetween)")
            h.engine.swipe(.down)
            h.engine.documentDidChange()
            #expect(inner.text == "The quick brown", "notify \(notifyBetween)")
        }
    }

    @Test func aSlowHostShowingAPlaceAnotherAgreesWithIsReadAfterTheWait() {
        // The host lags the whole drag over repeated text, so the places passed are only worked
        // out, and one of them agrees with the end as far as it goes. Shown first after the
        // wait, the end is read, and changed once the guard after it is over.
        let h = harness()
        h.clock.step = 0
        let inner = InMemoryTextDocument("browns browns browns")
        let lagging = LaggingCursorDocument(inner)
        drag(h, on: lagging, steps: Array(repeating: -1, count: 14), notifyBetween: true)
        #expect(h.state.suggestionKind != .committedWord)
        h.clock.now += TypingEngine.pickUpWaitInterval + 0.1
        lagging.catchUp()
        h.engine.documentDidChange()
        #expect(h.state.suggestions.first == "browns")
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text == "browns browns browns")
        h.clock.now += TypingEngine.shownMoveInterval + 0.1
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text == "brown browns browns")
    }

    @Test(arguments: [nil, 12] as [Int?])
    func aDragLongerThanTheTrailWaitsBeforeChangingTheWord(limit: Int?) {
        // Past `Trail.capacity` places the trail has lost some, so what the host shows might be
        // a stale report of one of them: the word is shown, but changed only once the move's
        // wait is over.
        let words = (0..<20).map { "word\($0)" }.joined(separator: " ")
        let h = harness()
        h.clock.step = 0
        let inner = InMemoryTextDocument(words + " browns")
        inner.contextLimit = limit
        drag(h, on: inner, steps: Array(repeating: -1, count: 70) + Array(repeating: 1, count: 70), notifyBetween: true)
        #expect(h.state.suggestions.first == "browns")
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text == words + " browns")
        h.clock.now += TypingEngine.pickUpWaitInterval + 0.1
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text == words + " brown")
    }

    @Test(arguments: [nil, 40] as [Int?])
    func aLongDragTakesBoundedTime(limit: Int?) {
        // Each move checks a trail of bounded length, so a long drag back and forth stays quick
        // (well under a second here; a trail that grew with the drag took several).
        let words = (0..<300).map { "word\($0)" }.joined(separator: " ")
        let h = harness()
        h.clock.step = 0.0001
        let inner = InMemoryTextDocument(words + " browns")
        inner.contextLimit = limit
        let started = Date()
        drag(h, on: inner, steps: Array(repeating: -1, count: 600) + Array(repeating: 1, count: 600), notifyBetween: true)
        #expect(Date().timeIntervalSince(started) < 4)
        #expect(h.state.suggestions.first == "browns")
    }
}

/// When a host's context shows a move, and when a change in place is allowed after it.
@Suite struct ShownCursorMoveTests {
    private func context(_ before: String?, _ after: String?) -> CursorMove.Context {
        CursorMove.Context(before: before, after: after)
    }

    @Test func aHostSharingNothingShowsNoMove() {
        // At the end of the text: no before-context counts as empty only with text after.
        let plan = CursorMove.plan(characters: 3, before: "", after: "abc")
        let move = CursorMove(expected: plan.expected, until: 0)
        #expect(!move.isShown(in: context(nil, nil)))
        #expect(move.isShown(in: context("abc", nil)))
        let back = CursorMove(expected: CursorMove.plan(characters: -3, before: "abc", after: "").expected, until: 0)
        #expect(back.isShown(in: context(nil, "abc")))
        #expect(!back.isShown(in: context(nil, nil)))
    }

    @Test func aContextAnEarlierPointAgreesWithDoesNotShowTheMove() {
        let start = CursorMove.Expected(before: "s browns", after: "")
        let plan = CursorMove.plan(characters: 8, before: "s browns", after: "")
        let move = CursorMove(expected: plan.expected, trail: [start], until: 0)
        #expect(move.isAmbiguous(context("s browns", nil)))
        #expect(!move.isShown(in: context("s browns", nil)))
        #expect(move.isShown(in: context("s browns\nhi all ", "go")))
    }

    @Test func freshReports() {
        let start = CursorMove.Expected(before: "browns fox", after: "")
        let plan = CursorMove.plan(characters: -4, before: "browns fox", after: "")
        let move = CursorMove(expected: plan.expected, trail: [start], until: 0, lastSeen: context("browns fox", nil))
        #expect(!move.isFresh(context("browns fox", nil)))
        #expect(!move.isFresh(context(nil, nil)))
        #expect(!move.isFresh(context("", "")))
        #expect(move.isFresh(context("bro", "wns fox")))
    }

    @Test func anEditIsAllowedOnlyWhileTheHostShowsWhatItDid() {
        let start = CursorMove.Expected(before: "browns fox", after: "")
        let plan = CursorMove.plan(characters: -4, before: "browns fox", after: "")
        let move = CursorMove(expected: plan.expected, trail: [start], until: 0)
        let shown = ShownCursorMove(move, shown: context("browns", " fox"), until: 2)
        #expect(shown.allowsEdit(context("browns", " fox")))
        #expect(!shown.allowsEdit(context("browns fox", nil)))
        #expect(!shown.allowsEdit(context("bro", "wns fox")))
        // The user moving the cursor somewhere the drag never was, not a stale context.
        #expect(shown.isUserMove(context("bro", "wns fox")))
        #expect(!shown.isUserMove(context("browns fox", nil)))
        #expect(!shown.isUserMove(context("browns", " fox")))
        #expect(!shown.isUserMove(context(nil, nil)))
    }

    @Test func noAfterContextIsTheSameAsAnEmptyOne() {
        // The drag ends at the end of the text, which a host may show with either.
        let start = CursorMove.Expected(before: "I bro", after: "wns")
        let plan = CursorMove.plan(characters: 3, before: "I bro", after: "wns")
        let move = CursorMove(expected: plan.expected, trail: [start], until: 0)
        for (shownAfter, nowAfter) in [(nil, ""), ("", nil), (nil, nil), ("", "")] as [(String?, String?)] {
            let shown = ShownCursorMove(move, shown: context("I browns", shownAfter), until: 2)
            #expect(shown.allowsEdit(context("I browns", nowAfter)))
            #expect(!shown.isUserMove(context("I browns", nowAfter)))
        }
    }

    @Test func aPlaceTheDragEndsAtIsNoEarlierPoint() {
        // The drag went left and back: the start agrees with the end, as it is the same place.
        let start = CursorMove.Expected(before: "I browns", after: " fox")
        let left = CursorMove.Expected(before: "I brown", after: "s fox")
        let plan = CursorMove.plan(characters: 1, before: "I brown", after: "s fox")
        let move = CursorMove(expected: plan.expected, trail: [start, left], until: 0)
        #expect(move.isShown(in: context("I browns", " fox")))
        #expect(!move.isShown(in: context("I brown", "s fox")))
        let shown = ShownCursorMove(move, shown: context("I browns", " fox"), until: 2)
        #expect(shown.allowsEdit(context("I browns", " fox")))
    }

    @Test func aPlaceReachedFromEitherSideIsTheSamePlace() {
        // Cut short at four characters: the drag went left from "rown|s fo" and came back right,
        // so the engine expects "rowns" before the end, while the host showed "owns" there on
        // the way. Both are at offset -1.
        let seen = CursorMove.Point(expected: .init(before: "owns", after: " fox"), offset: -1, isSeen: true)
        let left = CursorMove.Point(expected: .init(before: "rown", after: "s fo"), offset: -2, isSeen: true)
        let plan = CursorMove.plan(characters: 1, before: "rown", after: "s fo")
        let move = CursorMove(expected: plan.expected, offset: -1, trail: CursorMove.Trail([seen, left]), until: 0)
        #expect(move.isShown(in: context("owns", " fox")))
        // Somewhere else the drag was shown is not the move.
        #expect(!move.isShown(in: context("rown", "s fo")))
    }

    @Test func aContextShownAtAnotherPlaceMakesTheMoveUncertain() {
        // Repeated text cut short: two places look the same.
        let other = CursorMove.Point(expected: .init(before: "abab", after: "abab"), offset: 0, isSeen: true)
        let plan = CursorMove.plan(characters: -2, before: "ababab", after: "ab")
        let move = CursorMove(expected: plan.expected, offset: -2, trail: CursorMove.Trail([other]), until: 0)
        #expect(move.isAmbiguous(context("abab", "abab")))
        #expect(!move.isShown(in: context("abab", "abab")))
        // After the wait, something new that shows the move is read; the last thing seen isn't.
        #expect(move.isShownAfterWait(context("abab", "abab")))
        var seen = move
        seen.lastSeen = context("abab", "abab")
        #expect(!seen.isShownAfterWait(context("abab", "abab")))
    }

    @Test func aContextShownAtAPlaceStandsForIt() {
        // Worked out from the left, a place agrees with more than the host shows there; once the
        // host has shown it, only that counts.
        var trail = CursorMove.Trail()
        trail.append(.init(expected: .init(before: "browns browns", after: " browns"), offset: -7))
        #expect(trail.contains(context("browns", " browns browns")))
        trail.append(.init(expected: .init(before: "browns browns", after: " browns"), offset: -7, isSeen: true))
        #expect(!trail.contains(context("browns", " browns browns")))
        #expect(trail.contains(context("browns browns", " browns")))
        trail.append(.init(expected: .init(before: "browns browns", after: " browns"), offset: -7))
        #expect(trail.points.count == 1)
    }

    @Test func theTrailStaysShort() {
        var trail = CursorMove.Trail()
        for i in 0..<1000 {
            trail.append(.init(expected: .init(before: "x\(i)", after: ""), offset: -i, isSeen: true))
            // Back over the same place adds nothing.
            trail.append(.init(expected: .init(before: "x\(i)", after: ""), offset: -i, isSeen: true))
        }
        #expect(trail.points.count == CursorMove.Trail.capacity)
        #expect(trail.overflowed)
        // Where the run started is kept.
        #expect(trail.points.first?.offset == 0)
        #expect(trail.points.last?.offset == -999)
    }
}

/// A host that may lag (show an older state from its `history`), report a stale state once
/// (`stale`), cut its context at `limit` characters or at the start of the sentence
/// (`sentence`, as Notes does), and give no after-context at the end of the text.
@MainActor final class CatchingUpDocument: TextDocument {
    let inner: InMemoryTextDocument
    var limit: Int?
    var sentence = false
    /// Every state the text and cursor have been in, oldest first.
    var history: [(String, String)] = []
    /// The state of `history` the host shows. Nil: the current one.
    var shownIndex: Int?
    var stale: (String, String)?
    init(_ inner: InMemoryTextDocument, limit: Int?) {
        self.inner = inner
        self.limit = limit
        history = [(inner.before, inner.after)]
    }
    var view: (String, String) {
        if let stale { return stale }
        if let shownIndex, shownIndex < history.count { return history[shownIndex] }
        return (inner.before, inner.after)
    }
    var documentContextBeforeInput: String? {
        var before = view.0
        if sentence, let range = before.range(of: ". ", options: .backwards) { before = String(before[range.upperBound...]) }
        if let limit { return String(before.suffix(limit)) }
        return before
    }
    var documentContextAfterInput: String? {
        var after = view.1
        if let limit { after = String(after.prefix(limit)) }
        return after.isEmpty ? nil : after
    }
    var selectedText: String? { nil }
    var hasText: Bool { inner.hasText }
    var traits: TextFieldTraits { inner.traits }
    var documentIdentifier: UUID? { inner.documentIdentifier }
    func insertText(_ text: String) { inner.insertText(text); record() }
    func deleteBackward() { inner.deleteBackward(); record() }
    func adjustTextPosition(byCharacterOffset offset: Int) {
        if shownIndex == nil { shownIndex = history.count - 1 }
        inner.adjustTextPosition(byCharacterOffset: offset)
        history.append((inner.before, inner.after))
    }
    /// An edit, which the host shows.
    private func record() {
        history.append((inner.before, inner.after))
        shownIndex = nil
        stale = nil
    }
    /// The user taps the cursor to `index`.
    func tap(at index: Int) {
        catchUp()
        inner.setCursor(characterIndex: index)
        history.append((inner.before, inner.after))
    }
    func catchUp() { shownIndex = nil }
    var showsReal: Bool { view.0 == inner.before && view.1 == inner.after }
}

/// After a space-bar drag past what the host shares, where the cursor is isn't known: nothing
/// the host shows is read, however it catches up, until it has shown the same thing for
/// `lostSettleInterval` after the drag.
@MainActor
@Suite struct LostCursorTests {
    private func harness(step: TimeInterval) -> EngineHarness {
        let h = EngineHarness(text: "", resources: PickUpWordTests.resources())
        h.clock.step = step
        return h
    }

    /// Once the host has caught up and settled, a swipe down changes the word at the cursor
    /// (moving the cursor to the end of it first, which the host shows when it catches up).
    private func settleAndSwipe(_ h: EngineHarness, _ host: CatchingUpDocument) {
        host.catchUp()
        host.stale = nil
        h.engine.documentDidChange()
        h.clock.now += TypingEngine.lostSettleInterval + 0.1
        h.engine.swipe(.down)
        host.catchUp()
        h.engine.documentDidChange()
    }

    @Test(arguments: [nil, 8] as [Int?], [false, true])
    func aLaggingHostAfterADragPastTheEndAndBackChangesNothing(limit: Int?, correction: Bool) {
        // The host lags a move behind; the drag goes past the end of the text, then back and
        // forth, and the host, catching up, shows the end while the cursor is in "brown|s".
        let h = harness(step: 0.01)
        let inner = InMemoryTextDocument("The quick browns")
        inner.setCursor(characterIndex: 13)
        let host = CatchingUpDocument(inner, limit: limit)
        h.engine.setDocument(host)
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        h.engine.moveCursor(by: 4)
        h.engine.documentDidChange()
        h.engine.moveCursor(by: -1)
        host.shownIndex = 1
        h.engine.documentDidChange()
        h.engine.moveCursor(by: -1)
        h.engine.documentDidChange()
        h.engine.moveCursor(by: 1)
        h.engine.documentDidChange()
        h.engine.endCursorMovement()
        h.engine.documentDidChange()
        if correction { h.engine.selectSuggestion(at: 1) } else { h.engine.swipe(.down) }
        h.engine.documentDidChange()
        #expect(inner.text == "The quick browns")
        #expect(inner.before == "The quick brown")
        settleAndSwipe(h, host)
        #expect(inner.text == "The quick brown")
    }

    @Test(arguments: [8, 12, 30, 0], [false, true])
    func aLaggingHostAfterALongDragPastWhatItSharesChangesNothing(limit: Int, correction: Bool) {
        // The host shares `limit` characters, or (0) only the sentence, as Notes does, and lags
        // a move behind; the drag goes left a character at a time to "brown|s", past what the
        // host shares.
        let h = harness(step: 0.01)
        let text = "I like browns and the quick brown fox jumped. Over the lazy dog it went"
        let inner = InMemoryTextDocument(text)
        let host = CatchingUpDocument(inner, limit: limit == 0 ? nil : limit)
        host.sentence = limit == 0
        h.engine.setDocument(host)
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        while inner.before.count > 12 {
            h.engine.moveCursor(by: -1)
            host.shownIndex = max(0, host.history.count - 2)
            h.engine.documentDidChange()
        }
        h.engine.endCursorMovement()
        h.engine.documentDidChange()
        if correction { h.engine.selectSuggestion(at: 1) } else { h.engine.swipe(.down) }
        h.engine.documentDidChange()
        #expect(inner.text == text)
        settleAndSwipe(h, host)
        #expect(inner.text == "I like brown and the quick brown fox jumped. Over the lazy dog it went")
    }

    @Test(arguments: [8, 30, 0], [0.1, 0.6])
    func aHostCatchingUpThroughAnUnknownPlaceChangesNothing(limit: Int, wait: Double) {
        // The host shows nothing new during the drag, then, after it, the place one move before
        // the last as it catches up.
        let h = harness(step: 0)
        let text = "I like browns and the quick brown fox jumped. Over the lazy dog it went"
        let inner = InMemoryTextDocument(text)
        let host = CatchingUpDocument(inner, limit: limit == 0 ? nil : limit)
        host.sentence = limit == 0
        h.engine.setDocument(host)
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        while inner.before.count > 12 {
            h.engine.moveCursor(by: -1)
            h.clock.now += 0.01
            h.engine.documentDidChange()
        }
        h.engine.endCursorMovement()
        h.clock.now += wait
        host.shownIndex = host.history.count - 2
        h.engine.documentDidChange()
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text == text)
        settleAndSwipe(h, host)
        #expect(inner.text == "I like brown and the quick brown fox jumped. Over the lazy dog it went")
    }

    @Test func aNewDragBeforeTheHostSettlesIsLostToo() {
        // The first drag goes past the end and back; the host still shows where it started
        // ("browns f|ox") as the next drag starts at once. Planned from that, the next drag
        // would expect places the host then shows as it catches up, a place behind the cursor.
        let h = harness(step: 0)
        let inner = InMemoryTextDocument("The quick browns fox")
        inner.setCursor(characterIndex: 18)
        let host = CatchingUpDocument(inner, limit: 8)
        h.engine.setDocument(host)
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        h.engine.moveCursor(by: 3)
        h.engine.documentDidChange()
        h.engine.moveCursor(by: -3)
        h.engine.documentDidChange()
        h.engine.endCursorMovement()
        h.engine.documentDidChange()
        h.clock.now += 0.05
        h.engine.beginCursorMovement()
        h.engine.moveCursor(by: -1)
        host.shownIndex = 2
        h.engine.documentDidChange()
        h.engine.moveCursor(by: -1)
        host.shownIndex = 3
        h.engine.documentDidChange()
        h.engine.endCursorMovement()
        h.engine.documentDidChange()
        #expect(inner.before == "The quick brown")
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text == "The quick browns fox")
        settleAndSwipe(h, host)
        #expect(inner.text == "The quick brown fox")
    }

    @Test func aDragHeldStillWaitsFromTheRelease() {
        // The drag goes past what the host shares and the finger then rests on the space bar
        // for longer than the settle time while the host never catches up. The wait starts at
        // the release, so a swipe straight after it changes nothing.
        let h = harness(step: 0)
        let inner = InMemoryTextDocument("The quick browns fox jumped")
        inner.setCursor(characterIndex: 16)
        let host = CatchingUpDocument(inner, limit: 8)
        h.engine.setDocument(host)
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        h.engine.moveCursor(by: 9)
        h.engine.documentDidChange()
        h.clock.now += 2
        h.engine.endCursorMovement()
        h.engine.documentDidChange()
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text == "The quick browns fox jumped")
    }

    @Test func aHostThatKeepsChangingWhatItShowsIsNeverRead() {
        // Every report that differs starts the wait again.
        let h = harness(step: 0)
        let text = "I like browns and the quick brown fox jumped. Over the lazy dog it went"
        let inner = InMemoryTextDocument(text)
        let host = CatchingUpDocument(inner, limit: nil)
        host.sentence = true
        h.engine.setDocument(host)
        h.engine.documentDidChange()
        h.engine.beginCursorMovement()
        while inner.before.count > 13 {
            h.engine.moveCursor(by: -1)
            h.engine.documentDidChange()
        }
        h.engine.endCursorMovement()
        h.engine.documentDidChange()
        for index in [3, 5, 4, 6] {
            h.clock.now += 1
            host.shownIndex = index
            h.engine.documentDidChange()
        }
        h.clock.now += 1
        h.engine.swipe(.down)
        h.engine.documentDidChange()
        #expect(inner.text == text)
        // Once the host has shown the same thing for long enough, it is read.
        settleAndSwipe(h, host)
        #expect(inner.text == "I like brown and the quick brown fox jumped. Over the lazy dog it went")
    }

    // MARK: Fuzz

    /// Sessions for each kind of host, each way of changing the word. Kept modest so the suite
    /// stays quick; raise it to search harder.
    static let fuzzRuns: UInt64 = 400

    static let fuzzTexts = [
        "The quick browns fox",
        "browns crowns browns crowns",
        "ab browns ab browns ab browns",
        "I like browns. The crowns fox jumped over browns",
        "browns browns browns browns browns browns",
        "x browns y crowns z drowns w browns",
    ]

    struct Outcome {
        /// The text changed somewhere other than the word before the real cursor.
        var wrong = 0
        /// The same, but only after the host showed a stale place for over a second: a host
        /// that stays wrong that long can't be told from the user moving the cursor.
        var afterLongStale = 0
        var changed = 0
        var logs: [String] = []
    }

    private func trailingWord(_ s: String) -> String {
        String(s.reversed().prefix { $0.isLetter || $0 == "'" }.reversed())
    }

    /// One random session: a drag or two on a host that may lag, report a stale state and cut
    /// its context short, with reports, waits and taps after, then a swipe down or a tapped
    /// correction. Any change must be to the word before the real cursor.
    private func run(
        seed: UInt64, lag: Bool, stale: Bool, taps: Bool, correction: Bool, resources: FixtureResources, outcome: inout Outcome
    ) {
        var rng = SeededRandom(seed: seed)
        let text = Self.fuzzTexts[Int.random(in: 0..<Self.fuzzTexts.count, using: &rng)]
        let limits: [Int?] = [nil, nil, 6, 8, 12, 20]
        let limit = limits[Int.random(in: 0..<limits.count, using: &rng)]
        let h = EngineHarness(text: "", resources: resources)
        h.clock.step = 0
        let inner = InMemoryTextDocument(text)
        inner.setCursor(characterIndex: Int.random(in: 0...text.count, using: &rng))
        let host = CatchingUpDocument(inner, limit: limit)
        h.engine.setDocument(host)
        h.engine.documentDidChange()
        h.clock.now += 2
        var log = "seed \(seed) text '\(text)' limit \(String(describing: limit)) start \(inner.before.count):"
        var lastMove = h.clock.now
        for _ in 0..<Int.random(in: 1...2, using: &rng) {
            h.engine.beginCursorMovement()
            for _ in 0..<Int.random(in: 1...(Bool.random(using: &rng) ? 12 : 90), using: &rng) {
                let size = Int.random(in: 1...3, using: &rng)
                let step = Bool.random(using: &rng) ? size : -size
                h.engine.moveCursor(by: step)
                log += " m\(step)"
                lastMove = h.clock.now
                h.clock.now += Double.random(in: 0...0.08, using: &rng)
                let r = Int.random(in: 0..<10, using: &rng)
                if !lag || r < 5 {
                    host.catchUp()
                } else if r < 7, let i = host.shownIndex {
                    host.shownIndex = min(i + 1, host.history.count - 1)
                }
                if stale, Int.random(in: 0..<10, using: &rng) == 0 {
                    host.stale = host.history[Int.random(in: 0..<host.history.count, using: &rng)]
                    log += " S"
                }
                if taps, Int.random(in: 0..<40, using: &rng) == 0 {
                    host.tap(at: Int.random(in: 0...text.count, using: &rng))
                    log += " T\(inner.before.count)"
                }
                if Int.random(in: 0..<10, using: &rng) < 7 { h.engine.documentDidChange() }
                host.stale = nil
            }
            h.engine.endCursorMovement()
            log += " end"
            if Bool.random(using: &rng) { h.engine.documentDidChange() }
            for _ in 0..<Int.random(in: 0...4, using: &rng) {
                h.clock.now += [0.05, 0.2, 0.4, 0.6, 1.1][Int.random(in: 0..<5, using: &rng)]
                let r = Int.random(in: 0..<10, using: &rng)
                if r < 4 {
                    host.catchUp()
                    log += " c"
                } else if r < 5, lag, let i = host.shownIndex {
                    host.shownIndex = min(i + 1, host.history.count - 1)
                    log += " p"
                } else if r < 6, stale {
                    host.stale = host.history[Int.random(in: 0..<host.history.count, using: &rng)]
                    log += " S"
                } else if r < 7 {
                    host.tap(at: Int.random(in: 0...text.count, using: &rng))
                    log += " T\(inner.before.count)"
                }
                h.engine.documentDidChange()
                if Bool.random(using: &rng) { host.stale = nil }
            }
        }
        if Bool.random(using: &rng) {
            host.catchUp()
            host.stale = nil
            h.engine.documentDidChange()
        }
        h.clock.now += [0.0, 0.1, 0.3, 0.6, 1.2][Int.random(in: 0..<5, using: &rng)]
        let realBefore = inner.before, realAfter = inner.after
        let showsReal = host.showsReal
        let sinceLastMove = h.clock.now - lastMove
        let shownBefore = h.state.suggestions
        if correction { h.engine.selectSuggestion(at: 1) } else { h.engine.swipe(.down) }
        h.engine.documentDidChange()
        guard inner.text != text else { return }
        outcome.changed += 1
        // The word before the real cursor was replaced by letters (and perhaps a space), what
        // follows the cursor is as it was, and the word read was that word.
        let word = trailingWord(realBefore)
        let prefix = String(realBefore.dropLast(word.count))
        let replacement = inner.before.hasPrefix(prefix) ? String(inner.before.dropFirst(prefix.count)) : nil
        let read = (correction ? shownBefore.first : h.state.suggestions.first) ?? "?"
        let ok = inner.after == realAfter && !word.isEmpty && read.lowercased() == word.lowercased()
            && replacement.map { $0.allSatisfy { $0.isLetter || $0 == "'" || $0 == " " } } == true
        guard !ok else { return }
        let longStale = !showsReal && sinceLastMove > 1.0
        if longStale { outcome.afterLongStale += 1 } else { outcome.wrong += 1 }
        if !longStale, outcome.logs.count < 8 {
            outcome.logs.append("\(log) | real '\(realBefore)|\(realAfter)' got '\(inner.before)|\(inner.after)' read \(read)")
        }
    }

    @Test(arguments: [(false, false, false), (true, false, false), (true, true, false), (true, true, true)])
    func randomSessionsNeverChangeTheWrongPlace(lag: Bool, stale: Bool, taps: Bool) {
        let resources = PickUpWordTests.resources()
        for correction in [false, true] {
            var outcome = Outcome()
            for seed in UInt64(1)...Self.fuzzRuns {
                run(
                    seed: seed &* 7919 &+ (correction ? 1 : 0), lag: lag, stale: stale, taps: taps, correction: correction,
                    resources: resources, outcome: &outcome
                )
            }
            #expect(outcome.wrong == 0, "lag \(lag) stale \(stale) taps \(taps) correction \(correction): \(outcome.logs.joined(separator: "\n"))")
            // Some sessions must still change the word, or the test shows nothing.
            #expect(outcome.changed > 0)
        }
    }
}
