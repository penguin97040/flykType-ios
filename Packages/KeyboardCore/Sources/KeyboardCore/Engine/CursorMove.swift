import Foundation

/// Where the space bar has moved the cursor, worked out by the engine from the text the host
/// shared, so nothing is read from the text until the host's context shows the cursor there.
///
/// A host may share the text from before a move for a while after it, and while catching up it
/// may report states in between. While the host shows one of those (`isOnTheWay`), each move
/// starts from where the engine expects the cursor to be, not from what the host shows, so a
/// host several moves behind never matches. Anything else the host shows is the user moving
/// the cursor, and the next move starts from that.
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
    }

    /// Any of these shows the move. None: it couldn't be worked out, so nothing shows it.
    var expected: [Expected]
    /// What the host may show while it catches up with this run of moves: where the first one
    /// started from, and where each one (this one too) was expected to leave the cursor. A run
    /// is the whole drag, steps the host has shown included, and any moves before it the host
    /// hasn't shown.
    var trail: [Expected]
    /// The host is waited for until then (engine clock).
    var until: TimeInterval
    /// The last thing the host showed up to `until`, without showing the move. It is never
    /// read; anything else the host shows after `until`, or after the drag ends, that isn't on
    /// the way (`isFresh`) is a fresh report.
    var lastSeen: Context?
    /// The space bar has let go of the cursor, so the host shows no more moves of this drag.
    var dragEnded = false

    init(expected: [Expected], trail: [Expected] = [], until: TimeInterval, lastSeen: Context? = nil) {
        self.expected = expected
        self.trail = trail + expected
        self.until = until
        self.lastSeen = lastSeen
    }

    /// The context expected, if the move could be worked out exactly; the next move starts
    /// from it.
    var exact: (before: String, after: String)? {
        guard expected.count == 1, let only = expected.first, let before = only.before, let after = only.after,
              only.beforeExtra == 0, only.afterExtra == 0 else { return nil }
        return (before, after)
    }

    /// Whether `shown` shows the move, and could not also be the host still showing an earlier
    /// point of this run (a host cuts its context short, so a stale context may agree with the
    /// one expected as far as it goes).
    func isShown(in shown: Context) -> Bool {
        expected.contains { $0.matches(shown) } && !isAmbiguous(shown)
    }

    /// Whether `shown` agrees with an earlier point of this run of moves, not only the last. A
    /// point the move is expected at too (the drag went back to the same place) is the same
    /// place, so it doesn't count.
    func isAmbiguous(_ shown: Context) -> Bool {
        Self.earlierPoints(of: trail, expected: expected).contains { $0.matches(shown) }
    }

    /// The points of `trail` before the last move's (`expected`, at its end), less any that are
    /// one of those.
    static func earlierPoints(of trail: [Expected], expected: [Expected]) -> [Expected] {
        trail.dropLast(expected.count).filter { !expected.contains($0) }
    }

    /// Whether `shown` may be the host still catching up with this run of moves (see `trail`).
    func isOnTheWay(_ shown: Context) -> Bool {
        trail.contains { $0.matches(shown) }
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
    /// The trail of the run of moves (`CursorMove.trail`), and the last move's points at its end.
    var trail: [CursorMove.Expected]
    var expected: [CursorMove.Expected]
    /// Kept until then (engine clock).
    var until: TimeInterval

    init(_ move: CursorMove, shown: CursorMove.Context, until: TimeInterval) {
        self.shown = shown
        trail = move.trail
        expected = move.expected
        self.until = until
    }

    /// Whether the text may be changed in place with the host showing `now`: what it showed
    /// before (no after-context and an empty one count as the same), which no earlier point of
    /// the run agrees with (`CursorMove.isAmbiguous`).
    func allowsEdit(_ now: CursorMove.Context) -> Bool {
        isAsShown(now) && !CursorMove.earlierPoints(of: trail, expected: expected).contains { $0.matches(now) }
    }

    /// Whether `now` is the user moving the cursor since: something else, with some text, that
    /// no point of the run agrees with.
    func isUserMove(_ now: CursorMove.Context) -> Bool {
        !isAsShown(now) && now.hasText && !trail.contains { $0.matches(now) }
    }

    /// Whether `now` is what the host showed, a missing after-context counting as an empty one.
    private func isAsShown(_ now: CursorMove.Context) -> Bool {
        now.before == shown.before && (now.after ?? "") == (shown.after ?? "")
    }
}
