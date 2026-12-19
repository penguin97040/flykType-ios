import CoreGraphics
import Foundation

/// When a swipe left that is still held down deletes its next word.
///
/// The swipe itself deletes the first word, as soon as it is recognised. Holding the finger there
/// then deletes one word after another, speeding up. The second word also waits for the finger
/// to have stopped, so a long or slow swipe still moving deletes only one, and only goes with the
/// finger still left of where it went down, so a swipe taken back deletes no more.
public struct HeldSwipeDelete: Sendable {
    /// Time before each further word. The last value repeats.
    public static let intervals: [TimeInterval] = [0.25, 0.2, 0.15, 0.1, 0.08]
    /// How long the finger must have been still before the second word goes.
    public static let holdDelay: TimeInterval = 0.12
    /// How far left of where it went down the finger must be for the second word to go: less than
    /// the swipe itself, since a finger often settles back a little.
    public static let heldDistance: CGFloat = 18

    /// Words deleted so far, the swipe's own included.
    public private(set) var words = 1
    private var next: TimeInterval

    /// The swipe was recognised, and deleted its word, at `time`.
    public init(swipedAt time: TimeInterval) {
        next = time + Self.intervals[0]
    }

    /// Whether another word goes at `time`, with the finger still since `stillSince` and
    /// `movedLeft` points left of where it went down. Counts the word if so.
    public mutating func deletesWord(at time: TimeInterval, stillSince: TimeInterval, movedLeft: CGFloat) -> Bool {
        guard time >= next else { return false }
        guard words > 1 || (time - stillSince >= Self.holdDelay && movedLeft >= Self.heldDistance) else { return false }
        words += 1
        next = time + Self.intervals[min(words - 1, Self.intervals.count - 1)]
        return true
    }
}

/// Keeps the cursor moving while the space bar is dragged to the side of the screen, where the
/// finger has no room left to go further.
public struct CursorEdgeScroll: Sendable {
    /// The finger is at the edge within this distance of the side.
    public static let zone: CGFloat = 32
    /// Coming back from the edge by this much stops the scrolling, even inside the zone, and going
    /// out again by this much starts it again.
    public static let turnDistance: CGFloat = 5
    /// Time between characters: at first, and the fastest it gets.
    public static let firstInterval: TimeInterval = 0.09
    public static let fastestInterval: TimeInterval = 0.035
    /// Each character shortens the time to the next by this factor.
    static let speedUp = 0.93

    /// -1 at the left edge, 1 at the right, 0 elsewhere.
    private var side = 0
    /// False while the finger is on its way back from the edge.
    private var isScrolling = false
    /// Where the finger last turned: furthest out while scrolling, furthest in while not.
    private var turn: CGFloat = 0
    private var interval = Self.firstInterval
    private var next: TimeInterval = 0

    public init() {}

    /// The characters to move the cursor by at `time` (-1, 0 or 1), with the finger at `x` on a
    /// keyboard `width` wide. Call it at every tick while the space bar holds the cursor.
    public mutating func step(x: CGFloat, width: CGFloat, at time: TimeInterval) -> Int {
        let now = x <= Self.zone ? -1 : (x >= width - Self.zone ? 1 : 0)
        guard now != 0 else {
            side = 0
            return 0
        }
        // How far out the finger is; only differences matter.
        let out = now < 0 ? -x : x
        if now != side {
            side = now
            start(at: time, from: out)
            return 0
        }
        guard isScrolling else {
            turn = min(turn, out)
            if out >= turn + Self.turnDistance { start(at: time, from: out) }
            return 0
        }
        turn = max(turn, out)
        if out <= turn - Self.turnDistance {
            // Moving back in: from here the drag alone moves the cursor.
            isScrolling = false
            turn = out
            return 0
        }
        guard time >= next else { return 0 }
        interval = max(Self.fastestInterval, interval * Self.speedUp)
        // From when this one was due, not from the tick that did it, so the speed is the same
        // whatever the screen's refresh rate.
        next = max(next + interval, time)
        return side
    }

    private mutating func start(at time: TimeInterval, from out: CGFloat) {
        isScrolling = true
        turn = out
        interval = Self.firstInterval
        next = time + interval
    }
}
