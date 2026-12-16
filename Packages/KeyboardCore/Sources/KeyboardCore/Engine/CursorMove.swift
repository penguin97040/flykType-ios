import Foundation

/// Where the space bar has moved the cursor, worked out by the engine from the text the host
/// shared, so nothing is read from the text until the host's context shows the cursor there.
///
/// A host may share the text from before a move for a while after it, and while catching up it
/// may report states in between. While the host shows one of those (`isOnTheWay`), each move
/// starts from where the engine expects the cursor to be, not from what the host shows, so a
/// host several moves behind never matches. Anything else the host shows is the user moving
/// the cursor, and the next move starts from that, unless a move went past what the host
/// shared (`isLost`): then nothing the host shows is taken as where the cursor is.
struct CursorMove {
    /// The text either side of the cursor, as the host shares it.
    struct Context: Equatable {
        var before: String?
        var after: String?

        /// Whether the host shares any text either side.
        var hasText: Bool { !(before ?? "").isEmpty || !(after ?? "").isEmpty }
    }

    /// One way the host's context may look once it shows the move. A host may cut its context
    /// short (at a limit, or at the start of a sentence), so the text shown only has to agree
    /// with the text expected as far as both go.
    struct Expected: Equatable {
        /// The context before the cursor, less its last `beforeExtra` characters, ends with this
        /// (or is the end of it). Nil: anything.
        var before: String?
        var beforeExtra = 0
        /// The context after the cursor, less its first `afterExtra` characters, starts with this
        /// (or is the start of it), and is empty only if this is. Nil: anything. A host that
        /// shares no after-context at the end of the text counts as an empty one.
        var after: String?
        var afterExtra = 0

        /// A host that shares no before-context at the start of the text counts as an empty one,
        /// but only if it shares text after the cursor: a host that shares nothing either side
        /// shows nothing about where the cursor is.
        func matches(_ shown: Context) -> Bool {
            guard before != nil || after != nil else { return false }
            if let before {
                guard let host = shown.before ?? ((shown.after ?? "").isEmpty ? nil : "") else { return false }
                guard host.count >= beforeExtra else { return false }
                let text = host.dropLast(beforeExtra)
                guard text.hasSuffix(before) || before.hasSuffix(text) else { return false }
            }
            if let after {
                let host = shown.after ?? ""
                guard host.count >= afterExtra else { return false }
                let text = host.dropFirst(afterExtra)
                guard text.isEmpty == after.isEmpty, text.hasPrefix(after) || after.hasPrefix(text) else { return false }
            }
            return true
        }

        /// Whether a place expected to look like `other` may be the one expected to look like
        /// this, for places whose offsets aren't known: the two look the same, or both are worked
        /// out exactly and agree as far as both go (as one place reached two ways does on a host
        /// that cuts its context short), on each side by at least a character unless they are
        /// the same there.
        func mayBeSamePlace(as other: Expected) -> Bool {
            if self == other { return true }
            guard let before, let after, let otherBefore = other.before, let otherAfter = other.after,
                  beforeExtra == 0, afterExtra == 0, other.beforeExtra == 0, other.afterExtra == 0 else { return false }
            func agree(_ a: String, _ b: String, suffix: Bool) -> Bool {
                guard a != b else { return true }
                guard !a.isEmpty, !b.isEmpty else { return false }
                return suffix ? (a.hasSuffix(b) || b.hasSuffix(a)) : (a.hasPrefix(b) || b.hasPrefix(a))
            }
            return agree(before, otherBefore, suffix: true) && agree(after, otherAfter, suffix: false)
        }
    }

    /// One place of a run of moves (`trail`): how the host's context may look with the cursor
    /// there, and where that is.
    struct Point: Equatable {
        var expected: Expected
        /// Characters from where the run started (negative is left). Nil: not known, since a move
        /// went past what the host shared, or the user moved the cursor since.
        var offset: Int?
        /// The host showed just this context there (`expected` is exact), so a stale report of
        /// the place shows it again, not merely something that agrees with it as far as it goes.
        var isSeen = false

        func matches(_ shown: Context) -> Bool {
            guard isSeen else { return expected.matches(shown) }
            let start = CursorMove.start(from: shown)
            guard let before = start.before, let seenBefore = expected.before, let seenAfter = expected.after else { return false }
            // Counts first: texts of different places often share a long start.
            return before.utf8.count == seenBefore.utf8.count && start.after.utf8.count == seenAfter.utf8.count
                && start.after == seenAfter && before == seenBefore
        }
    }

    /// The places of a run of moves, kept short: one entry for each place and way it may look,
    /// the latest last, and at most `capacity`. Past that the oldest go (all but the first, where
    /// the run started, which a lagging host is most likely to show), and the trail is
    /// `overflowed`, so what it no longer holds is treated with doubt.
    struct Trail {
        static let capacity = 64
        private(set) var points: [Point] = []
        private(set) var overflowed = false

        init(_ points: [Point] = []) {
            for point in points { append(point) }
        }

        /// Adds `point` as the latest. A context the host showed at a place stands for that
        /// place: how the place was expected to look before is dropped, and isn't added after.
        mutating func append(_ point: Point) {
            if let offset = point.offset {
                if !point.isSeen, points.contains(where: { $0.offset == offset && $0.isSeen }) { return }
                points.removeAll { $0.offset == offset && ($0 == point || (point.isSeen && !$0.isSeen)) }
            } else {
                points.removeAll { $0 == point }
            }
            points.append(point)
            if points.count > Self.capacity {
                points.remove(at: 1)
                overflowed = true
            }
        }

        /// The user moved the cursor: where the run's places are from where it is now isn't known.
        mutating func forgetOffsets() {
            for i in points.indices { points[i].offset = nil }
        }

        /// Whether any place agrees with `shown`.
        func contains(_ shown: Context) -> Bool {
            points.contains { $0.matches(shown) }
        }

        /// Whether a place other than where the last move is expected (`expected`, at `offset`)
        /// agrees with `shown`. A place at the same offset is that place, however it was reached
        /// (a host that cuts its context short shows a place reached from the left and from the
        /// right alike, though the engine works out different texts for them). Where either
        /// offset isn't known, a place is that place only if it may be from how both are expected
        /// to look (`Expected.mayBeSamePlace`).
        func agreesElsewhere(_ shown: Context, than expected: [Expected], at offset: Int?) -> Bool {
            points.contains { point in
                let elsewhere: Bool
                if let pointOffset = point.offset, let offset {
                    elsewhere = pointOffset != offset
                } else {
                    elsewhere = !expected.contains { $0.mayBeSamePlace(as: point.expected) }
                }
                return elsewhere && point.matches(shown)
            }
        }
    }

    /// Any of these shows the move. None: it couldn't be worked out, so nothing shows it.
    var expected: [Expected]
    /// Where the move is expected to leave the cursor, in characters from where the run started.
    /// Nil: not known (the move went past what the host shared, or started where that wasn't
    /// known).
    var offset: Int?
    /// What the host may show while it catches up with this run of moves: where the first one
    /// started from, and where each one (this one too) was expected to leave the cursor. A run
    /// is the whole drag, steps the host has already shown included, and any moves before it
    /// the host hasn't shown.
    var trail: Trail
    /// The host is waited for until then (engine clock).
    var until: TimeInterval
    /// The last thing the host showed up to `until`, without showing the move. It is never
    /// read as a fresh report (`isFresh`), nor as the move unless it shows it (`isShown`); after
    /// `until`, anything else that agrees with the move is read as it, even if another place of
    /// the run agrees with it too (`isShownAfterWait`).
    var lastSeen: Context?
    /// The space bar has let go of the cursor, so the host shows no more moves of this drag.
    var dragEnded = false
    /// A move of this run started or ended somewhere not known (past the start or end of the
    /// text, or past what the host shared: a context limit, or the sentence a host like Notes
    /// shares), so where the cursor is isn't known. The places the host passes while it catches
    /// up then aren't all on the trail, so nothing it shows is taken as where the cursor is: not
    /// as the move, nor as the user moving the cursor. That ends only when the user types, taps
    /// a key or swipes left or right, the field changes, or, once the drag has ended, the host
    /// has shown the same thing for a while (`settledView`), after which a new drag plans
    /// afresh.
    var isLost = false
    /// While lost: the last thing the host showed, and since when (engine clock), counted from
    /// no earlier than the end of the drag.
    var settledView: Context?
    var settledSince: TimeInterval = 0

    init(
        expected: [Expected], offset: Int? = nil, trail: Trail = Trail(), until: TimeInterval, lastSeen: Context? = nil,
        isLost: Bool = false
    ) {
        self.expected = expected
        self.offset = offset
        var trail = trail
        for point in expected { trail.append(Point(expected: point, offset: offset)) }
        self.trail = trail
        self.until = until
        self.lastSeen = lastSeen
        self.isLost = isLost
    }

    /// Notes what the host shows while lost (`isLost`), at `now`. True once it has shown just
    /// that, with nothing else in between, for `interval`.
    mutating func hasSettled(on shown: Context, at now: TimeInterval, after interval: TimeInterval) -> Bool {
        guard shown == settledView else {
            settledView = shown
            settledSince = now
            return false
        }
        return now - settledSince >= interval
    }

    /// A run of moves whose places aren't known (for tests).
    init(expected: [Expected], trail: [Expected], until: TimeInterval, lastSeen: Context? = nil) {
        self.init(expected: expected, trail: Trail(trail.map { Point(expected: $0) }), until: until, lastSeen: lastSeen)
    }

    /// The context expected, if the move could be worked out exactly; the next move starts
    /// from it.
    var exact: (before: String, after: String)? { Self.exact(expected) }

    static func exact(_ expected: [Expected]) -> (before: String, after: String)? {
        guard expected.count == 1, let only = expected.first, let before = only.before, let after = only.after,
              only.beforeExtra == 0, only.afterExtra == 0 else { return nil }
        return (before, after)
    }

    /// Whether `shown` shows the move, and could not also be the host still showing another
    /// place of this run (a host cuts its context short, so a stale context may agree with the
    /// one expected as far as it goes).
    func isShown(in shown: Context) -> Bool {
        expected.contains { $0.matches(shown) } && !isAmbiguous(shown)
    }

    /// Whether `shown`, after the wait, shows the move: it agrees with the move, and isn't the
    /// last thing the host showed during the wait. Another place of the run may agree with it
    /// too; the text is then changed only once `ShownCursorMove` allows it.
    func isShownAfterWait(_ shown: Context) -> Bool {
        shown != lastSeen && expected.contains { $0.matches(shown) }
    }

    /// Whether `shown` agrees with another place of this run of moves (`Trail.agreesElsewhere`).
    func isAmbiguous(_ shown: Context) -> Bool {
        trail.agreesElsewhere(shown, than: expected, at: offset)
    }

    /// Whether `shown` may be the host still catching up with this run of moves (see `trail`).
    func isOnTheWay(_ shown: Context) -> Bool {
        trail.contains(shown) || expected.contains { $0.matches(shown) }
    }

    /// Whether `shown`, which doesn't show the move, is a fresh report: the user moving the
    /// cursor, or the host at last catching up somewhere no move expected. Not the last thing
    /// seen, nothing on the way, and not a host sharing no text at all for a moment.
    func isFresh(_ shown: Context) -> Bool {
        shown != lastSeen && !isOnTheWay(shown) && shown.hasText
    }

    /// Where a move from what the host shows starts: the text either side of the cursor (nil
    /// before: not known). Hosts often give no after-context at the end of the text, and some no
    /// before-context at the start, so either counts as empty when the other side has text.
    static func start(from shown: Context) -> (before: String?, after: String) {
        let after = shown.after ?? ""
        guard let before = shown.before else { return (after.isEmpty ? nil : "", after) }
        return (before, after)
    }

    /// A move of `characters` (negative is left) from a cursor with `before` and `after` either
    /// side of it (nil before: not known): the UTF-16 offset to move by, and how the context may
    /// look after it.
    ///
    /// A move past what the context shows still goes ahead, a character a unit, since the host
    /// may have cut its context short. The cursor then either stops at the end of the text or
    /// goes on past text the engine hasn't seen, and only the second is expected, by its count.
    /// The first can't be told from a host still showing where the cursor was before (or part
    /// way), so a move past the end of the text, or the start, shows nothing.
    static func plan(characters: Int, before: String?, after: String) -> (units: Int, expected: [Expected]) {
        let count = abs(characters)
        guard let before else { return (characters < 0 ? -count : count, []) }
        if characters < 0 {
            let chars = Array(before)
            let taken = chars.suffix(count)
            let beyond = count - taken.count
            let units = -(taken.reduce(0) { $0 + $1.utf16.count } + beyond)
            let moved = String(taken) + after
            if beyond > 0 { return (units, [Expected(before: nil, after: moved, afterExtra: beyond)]) }
            return (units, [Expected(before: String(chars.dropLast(taken.count)), after: moved)])
        }
        let chars = Array(after)
        let taken = chars.prefix(count)
        let beyond = count - taken.count
        let units = taken.reduce(0) { $0 + $1.utf16.count } + beyond
        let moved = before + String(taken)
        if beyond > 0 { return (units, [Expected(before: moved, beforeExtra: beyond, after: nil)]) }
        return (units, [Expected(before: moved, after: String(chars.dropFirst(taken.count)))])
    }
}

/// A space-bar move the host has shown, kept for a short while after. A host may report its
/// context out of order, the move and then a stale context from before it, so the text is only
/// changed in place while the host still shows what it showed when it was taken to show the
/// move (or what the engine's own change to it left).
struct ShownCursorMove {
    /// What the host shows: when it showed the move, or after the engine last changed the text.
    var shown: CursorMove.Context
    /// The trail of the run of moves (`CursorMove.trail`), and the last move's points and place.
    var trail: CursorMove.Trail
    var expected: [CursorMove.Expected]
    var offset: Int?
    /// Kept until then (engine clock).
    var until: TimeInterval
    /// The text isn't changed in place until then (engine clock), whatever the host shows: the
    /// trail had lost places (`Trail.overflowed`), so a context that shows the move might be a
    /// stale report of one of them, and the host is given until the end of the move's wait
    /// (`CursorMove.until`) to show what it really shows.
    var heldUntil: TimeInterval?

    init(_ move: CursorMove, shown: CursorMove.Context, until: TimeInterval) {
        self.shown = shown
        trail = move.trail
        expected = move.expected
        offset = move.offset
        self.until = until
    }

    /// Whether the text may be changed in place with the host showing `now`: what it showed
    /// before (no after-context and an empty one count as the same), which no other place of
    /// the run agrees with (`CursorMove.isAmbiguous`).
    func allowsEdit(_ now: CursorMove.Context) -> Bool {
        isAsShown(now) && !trail.agreesElsewhere(now, than: expected, at: offset)
    }

    /// Whether `now` is the user moving the cursor since: something else, with some text, that
    /// no place of the run agrees with. Not while the trail has lost places (`Trail.overflowed`).
    func isUserMove(_ now: CursorMove.Context) -> Bool {
        !isAsShown(now) && now.hasText && !trail.overflowed && !trail.contains(now) && !expected.contains { $0.matches(now) }
    }

    /// Whether `now` is what the host showed, a missing after-context counting as an empty one.
    func isAsShown(_ now: CursorMove.Context) -> Bool {
        now.before == shown.before && (now.after ?? "") == (shown.after ?? "")
    }
}
