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
}
