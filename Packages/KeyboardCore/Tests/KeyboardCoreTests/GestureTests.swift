import CoreGraphics
import Foundation
import Testing
@testable import KeyboardCore

@Suite struct GestureClassifierTests {
    /// Samples every 10 ms along a straight line.
    static func path(from a: CGPoint, to b: CGPoint, duration: TimeInterval, start: TimeInterval = 0) -> [TouchSample] {
        let steps = max(1, Int(duration / 0.01))
        return (0...steps).map { i in
            let t = Double(i) / Double(steps)
            return TouchSample(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t), start + duration * t)
        }
    }

    let origin = CGPoint(x: 200, y: 100)

    @Test func shortStillTouchIsATap() {
        let samples = Self.path(from: origin, to: CGPoint(x: 205, y: 104), duration: 0.12)
        #expect(GestureClassifier.classify(samples, startedOnSpaceBar: false) == .tap(origin))
        #expect(GestureClassifier.classify([TouchSample(origin, 0)], startedOnSpaceBar: false) == .tap(origin))
    }

    @Test func swipesInEachDirection() {
        let cases: [(CGPoint, SwipeDirection)] = [
            (CGPoint(x: 260, y: 100), .right), (CGPoint(x: 140, y: 100), .left),
            (CGPoint(x: 200, y: 160), .down), (CGPoint(x: 200, y: 40), .up),
        ]
        for (end, direction) in cases {
            let samples = Self.path(from: origin, to: end, duration: 0.15)
            #expect(GestureClassifier.classify(samples, startedOnSpaceBar: false) == .swipe(direction, fingers: 1))
        }
    }

    @Test func slightlyDiagonalSwipesStillCount() {
        // About 25 degrees off horizontal and off vertical.
        let right = Self.path(from: origin, to: CGPoint(x: 260, y: 128), duration: 0.15)
        #expect(GestureClassifier.classify(right, startedOnSpaceBar: false) == .swipe(.right, fingers: 1))
        let down = Self.path(from: origin, to: CGPoint(x: 172, y: 160), duration: 0.15)
        #expect(GestureClassifier.classify(down, startedOnSpaceBar: false) == .swipe(.down, fingers: 1))
    }

    @Test func longFortyFiveDegreeMoveIsAmbiguous() {
        let samples = Self.path(from: origin, to: CGPoint(x: 240, y: 140), duration: 0.15)
        #expect(GestureClassifier.classify(samples, startedOnSpaceBar: false) == .none)
        // Just past the swipe distance, quickly, is still nothing.
        let short = Self.path(from: origin, to: CGPoint(x: 223, y: 123), duration: 0.1)
        #expect(GestureClassifier.classify(short, startedOnSpaceBar: false) == .none)
    }

    @Test func quickDriftShortOfASwipeIsATapWhereItWentDown() {
        // 24 pt sideways in 0.1 s.
        let sideways = Self.path(from: origin, to: CGPoint(x: 224, y: 100), duration: 0.1)
        #expect(GestureClassifier.classify(sideways, startedOnSpaceBar: false, typesOnDrift: true) == .tap(origin))
        // 20 pt over 0.15 s.
        let drift = Self.path(from: origin, to: CGPoint(x: 212, y: 116), duration: 0.15)
        #expect(GestureClassifier.classify(drift, startedOnSpaceBar: false, typesOnDrift: true) == .tap(origin))
        // Short and diagonal is a tap too.
        let diagonal = Self.path(from: origin, to: CGPoint(x: 218, y: 118), duration: 0.12)
        #expect(GestureClassifier.classify(diagonal, startedOnSpaceBar: false, typesOnDrift: true) == .tap(origin))
    }

    @Test func aDriftOnAKeyThatActsIsIgnored() {
        // Return, shift, 123 and the like: a quick drift or a short flick does nothing, so a flick
        // that starts on return never sends a message.
        let sideways = Self.path(from: origin, to: CGPoint(x: 224, y: 100), duration: 0.1)
        #expect(GestureClassifier.classify(sideways, startedOnSpaceBar: false) == .none)
        let flickUp = Self.path(from: origin, to: CGPoint(x: 200, y: 65), duration: 0.12)
        #expect(GestureClassifier.classify(flickUp, startedOnSpaceBar: false) == .none)
        let flickDown = Self.path(from: origin, to: CGPoint(x: 200, y: 138), duration: 0.1)
        #expect(GestureClassifier.classify(flickDown, startedOnSpaceBar: false) == .none)
        // A still touch is still a tap.
        let still = Self.path(from: origin, to: CGPoint(x: 205, y: 104), duration: 0.12)
        #expect(GestureClassifier.classify(still, startedOnSpaceBar: false) == .tap(origin))
    }

    @Test func aDriftTapIsKnownBeforeTheFingerLifts() {
        var tracker = TouchTracker(start: TouchSample(origin, 0), startedOnSpaceBar: false, typesOnDrift: true)
        _ = tracker.move(to: TouchSample(CGPoint(x: 222, y: 100), 0.1))
        #expect(tracker.isDriftTap(at: 0.12))
        // Too late.
        #expect(!tracker.isDriftTap(at: 0.31))
        // A swipe under way (past the shorter swipe distance) is never one, even back nearer.
        _ = tracker.move(to: TouchSample(CGPoint(x: 232, y: 100), 0.12))
        _ = tracker.move(to: TouchSample(CGPoint(x: 210, y: 100), 0.14))
        #expect(!tracker.isDriftTap(at: 0.15))
        // Not on a key that acts.
        var other = TouchTracker(start: TouchSample(origin, 0), startedOnSpaceBar: false)
        _ = other.move(to: TouchSample(CGPoint(x: 222, y: 100), 0.1))
        #expect(!other.isDriftTap(at: 0.12))
        // Nor on the space bar.
        var space = TouchTracker(start: TouchSample(origin, 0), startedOnSpaceBar: true, typesOnDrift: true)
        _ = space.move(to: TouchSample(CGPoint(x: 222, y: 100), 0.1))
        #expect(!space.isDriftTap(at: 0.12))
    }

    @Test func slowDriftShortOfASwipeIsIgnored() {
        let samples = Self.path(from: origin, to: CGPoint(x: 224, y: 100), duration: 0.4)
        #expect(GestureClassifier.classify(samples, startedOnSpaceBar: false, typesOnDrift: true) == .none)
    }

    @Test func driftThatWentAsFarAsASwipeIsNotATap() {
        // Out 36 pt to the right and back to 20 pt, quickly.
        var samples = Self.path(from: origin, to: CGPoint(x: 236, y: 100), duration: 0.1)
        samples += Self.path(from: CGPoint(x: 236, y: 100), to: CGPoint(x: 220, y: 100), duration: 0.05, start: 0.11)
        #expect(GestureClassifier.classify(samples, startedOnSpaceBar: false, typesOnDrift: true) == .none)
    }

    @Test func driftOnTheSpaceBarIsUnchanged() {
        let samples = Self.path(from: origin, to: CGPoint(x: 220, y: 100), duration: 0.15)
        #expect(GestureClassifier.classify(samples, startedOnSpaceBar: true) == .none)
        #expect(GestureClassifier.classify(samples, startedOnSpaceBar: true, typesOnDrift: true) == .none)
    }

    @Test func verticalSwipesNeedFortyPoints() {
        // 35 pt up, quickly, on a letter: a tap that drifted, not a swipe up.
        let short = Self.path(from: origin, to: CGPoint(x: 200, y: 65), duration: 0.12)
        #expect(GestureClassifier.classify(short, startedOnSpaceBar: false, typesOnDrift: true) == .tap(origin))
        let shortDown = Self.path(from: origin, to: CGPoint(x: 200, y: 135), duration: 0.12)
        #expect(GestureClassifier.classify(shortDown, startedOnSpaceBar: false, typesOnDrift: true) == .tap(origin))
        // 45 pt up is a swipe up.
        let long = Self.path(from: origin, to: CGPoint(x: 200, y: 55), duration: 0.12)
        #expect(GestureClassifier.classify(long, startedOnSpaceBar: false) == .swipe(.up, fingers: 1))
        // 35 pt up but slow is nothing.
        let slow = Self.path(from: origin, to: CGPoint(x: 200, y: 65), duration: 0.4)
        #expect(GestureClassifier.classify(slow, startedOnSpaceBar: false, typesOnDrift: true) == .none)
    }

    @Test func horizontalSwipesStillNeedThirtyPoints() {
        let right = Self.path(from: origin, to: CGPoint(x: 230, y: 100), duration: 0.12)
        #expect(GestureClassifier.classify(right, startedOnSpaceBar: false) == .swipe(.right, fingers: 1))
        let left = Self.path(from: origin, to: CGPoint(x: 168, y: 100), duration: 0.12)
        #expect(GestureClassifier.classify(left, startedOnSpaceBar: false) == .swipe(.left, fingers: 1))
        let spaceRight = Self.path(from: origin, to: CGPoint(x: 232, y: 100), duration: 0.12)
        #expect(GestureClassifier.classify(spaceRight, startedOnSpaceBar: true) == .spaceQuickSwipe(.right))
    }

    @Test func slowSwipeIsStillASwipe() {
        let samples = Self.path(from: origin, to: CGPoint(x: 300, y: 100), duration: 0.6)
        #expect(GestureClassifier.classify(samples, startedOnSpaceBar: false) == .swipe(.right, fingers: 1))
    }

    @Test func multiFingerSwipe() {
        let samples = Self.path(from: origin, to: CGPoint(x: 120, y: 100), duration: 0.15)
        #expect(GestureClassifier.classify(samples, startedOnSpaceBar: false, touchCount: 2) == .swipe(.left, fingers: 2))
    }

    @Test func holdingStillOnAKeyWithAlternatesIsALongPress() {
        let samples = Self.path(from: origin, to: CGPoint(x: 203, y: 101), duration: 0.6)
        #expect(GestureClassifier.classify(samples, startedOnSpaceBar: false, keyHasAlternates: true) == .longPress(origin))
        // Shorter than the alternates delay is still a tap.
        let slow = Self.path(from: origin, to: CGPoint(x: 203, y: 101), duration: 0.4)
        #expect(GestureClassifier.classify(slow, startedOnSpaceBar: false, keyHasAlternates: true) == .tap(origin))
    }

    @Test func holdingStillOnAKeyWithoutAlternatesIsATap() {
        let samples = Self.path(from: origin, to: CGPoint(x: 203, y: 101), duration: 0.8)
        #expect(GestureClassifier.classify(samples, startedOnSpaceBar: false) == .tap(origin))

        var tracker = TouchTracker(start: TouchSample(origin, 0), startedOnSpaceBar: false)
        #expect(tracker.tick(at: 0.6) == nil)
        #expect(!tracker.isLongPress)
        #expect(tracker.end(at: TouchSample(CGPoint(x: 202, y: 100), 0.9)) == .tap(origin))
    }

    @Test func swipeAfterAPauseIsStillASwipe() {
        // Hold 0.4 s, then move 80 pt right, on a key without alternates.
        var samples = Self.path(from: origin, to: origin, duration: 0.4)
        samples += Self.path(from: origin, to: CGPoint(x: 280, y: 100), duration: 0.15, start: 0.41)
        #expect(GestureClassifier.classify(samples, startedOnSpaceBar: false) == .swipe(.right, fingers: 1))

        // The same with the timer ticking while the finger rests.
        var tracker = TouchTracker(start: TouchSample(origin, 0), startedOnSpaceBar: false)
        #expect(tracker.tick(at: 0.2) == nil)
        #expect(tracker.tick(at: 0.4) == nil)
        #expect(tracker.tick(at: 0.7) == nil)
        _ = tracker.move(to: TouchSample(CGPoint(x: 240, y: 100), 0.75))
        #expect(tracker.end(at: TouchSample(CGPoint(x: 280, y: 100), 0.8)) == .swipe(.right, fingers: 1))

        // A pause just short of the alternates delay doesn't stop a swipe on a key that has them.
        var withAlternates = Self.path(from: origin, to: origin, duration: 0.4)
        withAlternates += Self.path(from: origin, to: CGPoint(x: 200, y: 20), duration: 0.15, start: 0.41)
        #expect(GestureClassifier.classify(withAlternates, startedOnSpaceBar: false, keyHasAlternates: true) == .swipe(.up, fingers: 1))
    }

    @Test func longPressFiresFromTheTimer() {
        var tracker = TouchTracker(start: TouchSample(origin, 0), startedOnSpaceBar: false, keyHasAlternates: true)
        #expect(tracker.tick(at: 0.2) == nil)
        #expect(tracker.tick(at: 0.4) == nil)
        #expect(tracker.tick(at: 0.46) == .longPress(origin))
        #expect(tracker.tick(at: 0.5) == nil)
        // Sliding to pick an alternate keeps it a long-press.
        _ = tracker.move(to: TouchSample(CGPoint(x: 260, y: 60), 0.7))
        #expect(tracker.end(at: TouchSample(CGPoint(x: 262, y: 60), 0.8)) == .longPress(origin))
    }

    @Test func tapOnSpaceBar() {
        let samples = Self.path(from: origin, to: CGPoint(x: 202, y: 100), duration: 0.1)
        #expect(GestureClassifier.classify(samples, startedOnSpaceBar: true) == .tap(origin))
    }

    @Test func quickSwipeOnSpaceSwitchesLanguage() {
        let right = Self.path(from: origin, to: CGPoint(x: 270, y: 102), duration: 0.15)
        #expect(GestureClassifier.classify(right, startedOnSpaceBar: true) == .spaceQuickSwipe(.right))
        let left = Self.path(from: origin, to: CGPoint(x: 130, y: 98), duration: 0.15)
        #expect(GestureClassifier.classify(left, startedOnSpaceBar: true) == .spaceQuickSwipe(.left))
        // Up from the space bar is an ordinary swipe.
        let up = Self.path(from: origin, to: CGPoint(x: 200, y: 40), duration: 0.15)
        #expect(GestureClassifier.classify(up, startedOnSpaceBar: true) == .swipe(.up, fingers: 1))
    }

    @Test func holdThenDragOnSpaceMovesTheCursor() {
        var samples = Self.path(from: origin, to: CGPoint(x: 202, y: 100), duration: 0.35)
        samples += Self.path(from: CGPoint(x: 202, y: 100), to: CGPoint(x: 247, y: 104), duration: 0.3, start: 0.36)
        #expect(GestureClassifier.classify(samples, startedOnSpaceBar: true) == .spaceCursorDrag(deltaCharacters: 5))

        var back = Self.path(from: origin, to: origin, duration: 0.4)
        back += Self.path(from: origin, to: CGPoint(x: 173, y: 100), duration: 0.2, start: 0.41)
        #expect(GestureClassifier.classify(back, startedOnSpaceBar: true) == .spaceCursorDrag(deltaCharacters: -3))
    }

    @Test func cursorDragReportsIncrementally() {
        var tracker = TouchTracker(start: TouchSample(origin, 0), startedOnSpaceBar: true)
        #expect(tracker.tick(at: 0.1) == nil)
        #expect(tracker.tick(at: 0.31) == .spaceCursorModeBegan)
        #expect(tracker.isInCursorMode)
        #expect(tracker.move(to: TouchSample(CGPoint(x: 205, y: 100), 0.4)) == [])
        #expect(tracker.move(to: TouchSample(CGPoint(x: 210, y: 100), 0.45)) == [.spaceCursorDrag(deltaCharacters: 1)])
        #expect(tracker.move(to: TouchSample(CGPoint(x: 230, y: 100), 0.5)) == [.spaceCursorDrag(deltaCharacters: 2)])
        #expect(tracker.move(to: TouchSample(CGPoint(x: 190, y: 100), 0.6)) == [.spaceCursorDrag(deltaCharacters: -4)])
        #expect(tracker.cursorCharacters == -1)
        #expect(tracker.end(at: TouchSample(CGPoint(x: 190, y: 100), 0.7)) == .spaceCursorDrag(deltaCharacters: 0))
    }

    @Test func movingBeforeTheHoldPreventsCursorMode() {
        var tracker = TouchTracker(start: TouchSample(origin, 0), startedOnSpaceBar: true)
        _ = tracker.move(to: TouchSample(CGPoint(x: 225, y: 100), 0.1))
        #expect(tracker.tick(at: 0.5) == nil)
        #expect(tracker.end(at: TouchSample(CGPoint(x: 260, y: 100), 0.6)) == .spaceQuickSwipe(.right))
    }

    @Test func sparseSamplesDoNotTurnASwipeIntoAHold() {
        let samples = [TouchSample(origin, 0), TouchSample(CGPoint(x: 300, y: 100), 0.5)]
        #expect(GestureClassifier.classify(samples, startedOnSpaceBar: false) == .swipe(.right, fingers: 1))
        #expect(GestureClassifier.classify(samples, startedOnSpaceBar: true) == .spaceQuickSwipe(.right))
    }
}

/// Fingers on the keys act in the order they touched down, even while an earlier finger has
/// drifted and may still turn out to be a tap or the start of a swipe.
@Suite struct TouchOrderTests {
    let origin = CGPoint(x: 200, y: 100)

    @Test func aDriftIsUndecidedUntilItIsASwipeOrTooLong() {
        var tracker = TouchTracker(start: TouchSample(origin, 0), startedOnSpaceBar: false, typesOnDrift: true)
        // Still: decided (a tap).
        _ = tracker.move(to: TouchSample(CGPoint(x: 210, y: 100), 0.05))
        #expect(!tracker.isUndecided(at: 0.05))
        // Further than a tap, short of a swipe: open.
        _ = tracker.move(to: TouchSample(CGPoint(x: 222, y: 100), 0.1))
        #expect(tracker.isUndecided(at: 0.1))
        // Too long to type its key.
        #expect(!tracker.isUndecided(at: 0.31))
        // As far as the longer (vertical) swipe distance: a swipe, whichever way it goes on.
        _ = tracker.move(to: TouchSample(CGPoint(x: 241, y: 100), 0.15))
        #expect(!tracker.isUndecided(at: 0.15))
        // Never on a key that acts, nor the space bar.
        var other = TouchTracker(start: TouchSample(origin, 0), startedOnSpaceBar: false)
        _ = other.move(to: TouchSample(CGPoint(x: 222, y: 100), 0.1))
        #expect(!other.isUndecided(at: 0.1))
        var space = TouchTracker(start: TouchSample(origin, 0), startedOnSpaceBar: true, typesOnDrift: true)
        _ = space.move(to: TouchSample(CGPoint(x: 222, y: 100), 0.1))
        #expect(!space.isUndecided(at: 0.1))
    }

    /// Takes everything that can go ahead now.
    private func drain(_ queue: inout TouchActionQueue<Int, String>, undecided: Set<Int> = []) -> [String] {
        var done: [String] = []
        while let action = queue.next(undecided: undecided) { done.append(action) }
        return done
    }

    @Test func nothingWaitsWithoutAnUndecidedFinger() {
        var queue = TouchActionQueue<Int, String>()
        queue.touchBegan(1)
        queue.add("k", by: 1)
        #expect(drain(&queue) == ["k"])
        queue.touchEnded(1)
        queue.add("t", by: 2)
        #expect(drain(&queue) == ["t"])
        #expect(queue.count == 0)
    }

    @Test func aLaterTapWaitsForAnEarlierSwipe() {
        // The reviewer's case: the right thumb starts a swipe right on "k" (drifting, undecided)
        // when the left thumb taps "t".
        var queue = TouchActionQueue<Int, String>()
        queue.touchBegan(1)
        queue.touchBegan(2)
        queue.add("t", by: 2)
        queue.touchEnded(2)
        #expect(drain(&queue, undecided: [1]).isEmpty)
        // The thumb lifts as a swipe: the swipe goes first, then the tap that waited.
        queue.add("swipe right", by: 1)
        queue.touchEnded(1)
        #expect(drain(&queue) == ["swipe right", "t"])
    }

    @Test func anEarlierDriftThatTypesComesFirst() {
        var queue = TouchActionQueue<Int, String>()
        queue.touchBegan(1)
        queue.touchBegan(2)
        queue.touchBegan(3)
        queue.add("h", by: 2)
        queue.add("e", by: 3)
        #expect(drain(&queue, undecided: [1]).isEmpty)
        queue.add("t", by: 1)
        queue.touchEnded(1)
        #expect(drain(&queue) == ["t", "h", "e"])
    }

    @Test func waitingTapsGoWhenTheEarlierFingerIsDecidedWhileStillDown() {
        // The earlier finger went as far as a swipe, or was down too long to be a tap: the
        // waiting taps go at once; its own swipe comes when it lifts.
        var queue = TouchActionQueue<Int, String>()
        queue.touchBegan(1)
        queue.touchBegan(2)
        queue.add("a", by: 2)
        queue.add("b", by: 2)
        #expect(drain(&queue, undecided: [1]).isEmpty)
        #expect(drain(&queue) == ["a", "b"])
        queue.add("swipe left", by: 1)
        #expect(drain(&queue) == ["swipe left"])
    }

    @Test func onlyEarlierFingersHoldOthersBack() {
        var queue = TouchActionQueue<Int, String>()
        queue.touchBegan(1)
        queue.touchBegan(2)
        // Finger 2 is undecided, but finger 1 touched down first.
        queue.add("q", by: 1)
        #expect(drain(&queue, undecided: [2]) == ["q"])
    }

    @Test func aCancelledFingerHoldsNothingBackAndNothingIsLost() {
        var queue = TouchActionQueue<Int, String>()
        queue.touchBegan(1)
        queue.touchBegan(2)
        queue.add("x", by: 2)
        queue.touchEnded(2)
        #expect(drain(&queue, undecided: [1]).isEmpty)
        // Finger 1 is cancelled: it does nothing and no longer counts as undecided.
        queue.touchEnded(1)
        #expect(drain(&queue, undecided: [1]) == ["x"])
        #expect(drain(&queue) == [])
    }

    @Test func aReusedFingerIdentityKeepsTheOrder() {
        // A touch object's identity can come back for a later touch.
        var queue = TouchActionQueue<Int, String>()
        queue.touchBegan(1)
        queue.touchBegan(2)
        queue.add("y", by: 2)
        queue.touchEnded(2)
        queue.touchBegan(2)
        queue.add("z", by: 2)
        #expect(drain(&queue, undecided: [1]).isEmpty)
        queue.touchEnded(1)
        #expect(drain(&queue) == ["y", "z"])
    }
}
