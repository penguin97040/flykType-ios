import CoreGraphics
import Foundation
import Testing
@testable import KeyboardCore

@Suite struct HeldSwipeDeleteTests {
    /// When words go with a tick every 10 ms, the finger still from `stillSince`.
    private func deletions(stillSince: TimeInterval, until end: TimeInterval) -> [TimeInterval] {
        var held = HeldSwipeDelete(swipedAt: 0)
        return stride(from: 0.0, through: end, by: 0.01).filter { held.deletesWord(at: $0, stillSince: stillSince, movedLeft: 40) }
    }

    @Test func holdingStartsSoonAndSpeedsUp() {
        let times = deletions(stillSince: 0, until: 1.2)
        #expect(abs(times[0] - 0.25) < 0.015)
        #expect(abs(times[1] - 0.45) < 0.025)
        let gaps = zip(times, times.dropFirst()).map { $1 - $0 }
        #expect(abs(gaps.last! - 0.08) < 0.015)
        #expect(zip(gaps, gaps.dropFirst()).allSatisfy { $1 <= $0 + 0.011 })
    }

    @Test func aSwipeLiftedStraightAwayDeletesOnlyItsOwnWord() {
        #expect(deletions(stillSince: 0, until: 0.2).isEmpty)
    }

    @Test func aSlowSwipeStillMovingWaitsForTheFingerToStop() {
        let times = deletions(stillSince: 0.5, until: 1)
        #expect(abs(times[0] - 0.62) < 0.015)
    }

    @Test func onceDeletingTheFingerCanWander() {
        var held = HeldSwipeDelete(swipedAt: 0)
        let second = held.deletesWord(at: 0.3, stillSince: 0, movedLeft: 40)
        let third = held.deletesWord(at: 0.55, stillSince: 0.54, movedLeft: 0)
        #expect(second && third)
        #expect(held.words == 3)
    }

    @Test func aSwipeTakenBackDeletesNoMore() {
        var held = HeldSwipeDelete(swipedAt: 0)
        let back = held.deletesWord(at: 1, stillSince: 0.3, movedLeft: 5)
        #expect(!back && held.words == 1)
    }
}

@Suite struct CursorEdgeScrollTests {
    private let width: CGFloat = 402

    /// Characters moved with the finger resting at `x` for `duration`, ticking at 60 Hz.
    private func moved(_ scroll: inout CursorEdgeScroll, x: CGFloat, from start: TimeInterval, for duration: TimeInterval) -> Int {
        (0...Int(duration * 60)).reduce(0) { $0 + scroll.step(x: x, width: width, at: start + Double($1) / 60) }
    }

    @Test func restingAtAnEdgeKeepsTheCursorMoving() {
        var right = CursorEdgeScroll(), left = CursorEdgeScroll()
        let first = moved(&right, x: 395, from: 0, for: 1)
        #expect(first > 12)
        // It speeds up.
        let moved1 = moved(&right, x: 395, from: 1.02, for: 1)
        #expect(moved1 > first)
        let moved2 = moved(&left, x: 6, from: 0, for: 1)
        #expect(moved2 == -first)
    }

    @Test func theSpeedDoesNotDependOnTheScreensRefreshRate() {
        func moved(hertz: Double) -> Int {
            var scroll = CursorEdgeScroll()
            return (0...Int(3 * hertz)).reduce(0) { $0 + scroll.step(x: 395, width: width, at: Double($1) / hertz) }
        }
        #expect(abs(moved(hertz: 60) - moved(hertz: 120)) <= 1)
    }

    @Test func awayFromTheEdgesNothingMoves() {
        var scroll = CursorEdgeScroll()
        let moved3 = moved(&scroll, x: 200, from: 0, for: 2)
        #expect(moved3 == 0)
        let moved4 = moved(&scroll, x: 360, from: 3, for: 2)
        #expect(moved4 == 0)
    }

    @Test func comingBackStopsItAndGoingOutStartsItAgain() {
        var scroll = CursorEdgeScroll()
        let moved5 = moved(&scroll, x: 398, from: 0, for: 0.5)
        #expect(moved5 > 0)
        // Still inside the edge zone, but on the way back.
        let moved6 = moved(&scroll, x: 388, from: 0.6, for: 1)
        #expect(moved6 == 0)
        let moved7 = moved(&scroll, x: 380, from: 1.7, for: 1)
        #expect(moved7 == 0)
        let moved8 = moved(&scroll, x: 390, from: 2.8, for: 0.5)
        #expect(moved8 > 0)
    }

    @Test func aSmallWobbleDoesNotStopIt() {
        var scroll = CursorEdgeScroll()
        _ = moved(&scroll, x: 396, from: 0, for: 0.5)
        let moved9 = moved(&scroll, x: 393, from: 0.52, for: 0.5)
        #expect(moved9 > 0)
    }
}

@Suite struct SwipeSoFarTests {
    private func tracker(to point: CGPoint, onSpace: Bool = false) -> TouchTracker {
        var tracker = TouchTracker(start: TouchSample(x: 200, y: 100, time: 0), startedOnSpaceBar: onSpace, typesOnDrift: true)
        _ = tracker.move(to: TouchSample(point, 0.05))
        return tracker
    }

    @Test func aSwipeIsKnownBeforeTheFingerLifts() {
        #expect(tracker(to: CGPoint(x: 169, y: 102)).swipeSoFar == .left)
        #expect(tracker(to: CGPoint(x: 231, y: 98)).swipeSoFar == .right)
        #expect(tracker(to: CGPoint(x: 202, y: 59)).swipeSoFar == .up)
        #expect(tracker(to: CGPoint(x: 202, y: 141)).swipeSoFar == .down)
    }

    @Test func driftsDiagonalsAndTheSpaceBarAreNotSwipesYet() {
        #expect(tracker(to: CGPoint(x: 175, y: 100)).swipeSoFar == nil)
        #expect(tracker(to: CGPoint(x: 200, y: 65)).swipeSoFar == nil)
        #expect(tracker(to: CGPoint(x: 240, y: 140)).swipeSoFar == nil)
        #expect(tracker(to: CGPoint(x: 260, y: 100), onSpace: true).swipeSoFar == nil)
    }

    /// What is done while the finger is down is what lifting it there would have done.
    @Test func itAgreesWithTheFinishedSwipe() {
        for dx in stride(from: -80.0, through: 80, by: 4) {
            for dy in stride(from: -80.0, through: 80, by: 4) {
                let point = CGPoint(x: 200 + dx, y: 100 + dy)
                var t = tracker(to: point)
                let early = t.swipeSoFar
                let end = t.end(at: TouchSample(point, 0.06))
                if let early { #expect(end == .swipe(early, fingers: 1)) } else if case .swipe = end { Issue.record("missed \(dx),\(dy)") }
            }
        }
    }
}

@Suite struct AimTests {
    private static let sizes = [Fixtures.proSize, Fixtures.proMaxSize]

    private func name(_ key: KeyFrame?) -> String? {
        if case .character(let c)? = key?.key.kind { return c }
        return nil
    }

    @Test(arguments: sizes) func outerKeysReachIntoTheirNeighbours(size: CGSize) throws {
        for (language, pairs) in [(KeyboardLanguage.enNZ, [("q", "w"), ("p", "o"), ("a", "s"), ("l", "k")]), (.ruRU, [("й", "ц"), ("х", "з")])] {
            let frames = Fixtures.frames(language, size: size)
            for (outer, inner) in pairs {
                let a = try #require(frames.first { name($0) == outer }), b = try #require(frames.first { name($0) == inner })
                let isLeft = a.hitFrame.minX < b.hitFrame.minX
                let border = isLeft ? a.hitFrame.maxX : a.hitFrame.minX
                let inwards: CGFloat = isLeft ? 1 : -1
                let justInside = CGPoint(x: border + inwards * 3, y: a.centre.y)
                #expect(name(LayoutGeometry.key(at: justInside, in: frames)) == inner)
                #expect(name(LayoutGeometry.aim(at: justInside, in: frames)?.key) == outer)
                // The neighbour's own middle still types it.
                #expect(name(LayoutGeometry.aim(at: b.centre, in: frames)?.key) == inner)
                #expect(LayoutGeometry.aim(at: b.centre, in: frames)?.point == b.centre)
            }
        }
    }

    @Test func lettersReachIntoShiftDeleteAndEmoji() throws {
        let frames = Fixtures.frames(.enNZ)
        let z = try #require(frames.first { name($0) == "z" }), m = try #require(frames.first { name($0) == "m" })
        #expect(name(LayoutGeometry.aim(at: CGPoint(x: z.hitFrame.minX - 3, y: z.centre.y), in: frames)?.key) == "z")
        #expect(name(LayoutGeometry.aim(at: CGPoint(x: m.hitFrame.maxX + 3, y: m.centre.y), in: frames)?.key) == "m")
        #expect(name(LayoutGeometry.aim(at: CGPoint(x: z.centre.x, y: z.hitFrame.maxY + 3), in: frames)?.key) == "z")
        for kind in [KeyDefinition.Kind.shift, .backspace, .emoji] {
            let key = try #require(frames.first { $0.key.kind == kind })
            #expect(LayoutGeometry.aim(at: key.centre, in: frames)?.key == key)
        }
    }

    /// The engine finds the key again from the point, so both must always agree; and no point on
    /// the keyboard is left without a key.
    @Test(arguments: sizes) func theAimedPointIsAlwaysOnTheKeyReturned(size: CGSize) throws {
        for language in KeyboardLanguage.allCases {
            for page in [KeyboardPage.letters, .symbols, .moreSymbols] {
                let frames = Fixtures.frames(language, size: size, page: page)
                for x in stride(from: 0, through: size.width, by: 0.5) {
                    for y in stride(from: 0, through: size.height, by: 3) {
                        let aimed = try #require(LayoutGeometry.aim(at: CGPoint(x: x, y: y), in: frames))
                        #expect(LayoutGeometry.key(at: aimed.point, in: frames) == aimed.key)
                        #expect(abs(aimed.point.x - x) <= 7 && abs(aimed.point.y - y) <= 7.5)
                    }
                }
            }
        }
    }
}
