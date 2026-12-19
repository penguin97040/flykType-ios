import CoreGraphics
import Foundation

public enum SwipeDirection: String, Hashable, Sendable, CaseIterable {
    case left, right, up, down
}

/// One position of a touch, with the time it was seen (seconds, any fixed origin).
public struct TouchSample: Hashable, Sendable {
    public var point: CGPoint
    public var time: TimeInterval

    public init(_ point: CGPoint, _ time: TimeInterval) {
        self.point = point
        self.time = time
    }

    public init(x: CGFloat, y: CGFloat, time: TimeInterval) {
        self.init(CGPoint(x: x, y: y), time)
    }
}

/// What a touch meant.
public enum GestureEvent: Hashable, Sendable {
    /// A tap at the touch-down point.
    case tap(CGPoint)
    case swipe(SwipeDirection, fingers: Int)
    /// The touch was held still on a key with alternates. The point is where the touch went down.
    case longPress(CGPoint)
    /// A quick sideways swipe on the space bar (switches language).
    case spaceQuickSwipe(SwipeDirection)
    /// The space bar was held and the cursor-moving mode started.
    case spaceCursorModeBegan
    /// Move the cursor by this many characters (negative is left).
    case spaceCursorDrag(deltaCharacters: Int)
    /// Nothing recognisable: too diagonal for a swipe, or a slow or wandering move too short
    /// for one.
    case none
}

/// Distances in points and times in seconds used to tell gestures apart.
public struct GestureThresholds: Hashable, Sendable {
    /// A tap moves less than this.
    public var tapMaxMovement: CGFloat = 18
    /// A quick tap is shorter than this. A longer still touch is still a tap unless it becomes
    /// a long-press.
    public var tapMaxDuration: TimeInterval = 0.35
    /// Holding still this long on a key with alternates shows them (a long-press).
    public var longPressDuration: TimeInterval = 0.45
    /// A swipe left or right covers at least this distance (and so does a diagonal move, for
    /// it to count as anything but a tap).
    public var swipeMinDistance: CGFloat = 30
    /// A swipe up or down covers at least this distance, so a tap that drifts upward isn't
    /// read as a swipe up.
    public var swipeMinDistanceVertical: CGFloat = 40
    /// A quick touch on a key that types (see `TouchTracker.typesOnDrift`) that drifts further
    /// than `tapMaxMovement` but ends short of a swipe is still a tap if it lasts less than this.
    public var driftTapMaxDuration: TimeInterval = 0.3
    /// The largest angle from the nearest axis for a swipe to count, in degrees.
    public var swipeMaxAngle: Double = 35
    /// Holding the space bar this long without moving starts cursor mode.
    public var cursorHoldDuration: TimeInterval = 0.3
    /// Horizontal drag per character in cursor mode.
    public var cursorPointsPerCharacter: CGFloat = 9

    public init() {}
    public static let standard = GestureThresholds()
}

/// Follows one touch as it happens. Feed it samples from `touchesBegan`, `touchesMoved` and
/// `touchesEnded`, and call `tick` from a timer so a still touch can become a long-press or
/// enter cursor mode without moving.
///
/// Only a key with alternates latches into a long-press. On any other key a pause changes
/// nothing: a still touch is a tap however long it lasts, and a touch that pauses and then
/// moves far enough is a swipe.
public struct TouchTracker: Sendable {
    public let thresholds: GestureThresholds
    public let startedOnSpaceBar: Bool
    /// The touched key has alternates to show on a long-press.
    public let keyHasAlternates: Bool
    /// The touched key only types a character (a letter or the full stop, say), so a quick touch
    /// that drifts short of a swipe still types it rather than being lost. Not for keys that act
    /// (return, shift, the page keys, backspace, the space bar): a flick that starts on return
    /// must never send a message.
    public let typesOnDrift: Bool
    public private(set) var touchCount: Int
    public private(set) var start: TouchSample
    public private(set) var last: TouchSample
    /// Furthest the touch has been from where it started.
    public private(set) var maxDistance: CGFloat = 0
    public private(set) var isLongPress = false
    public private(set) var isInCursorMode = false
    private var cursorAnchorX: CGFloat = 0
    private var cursorReported = 0
    /// Total characters moved in cursor mode so far.
    public var cursorCharacters: Int { cursorReported }

    public init(
        start: TouchSample,
        startedOnSpaceBar: Bool,
        keyHasAlternates: Bool = false,
        typesOnDrift: Bool = false,
        touchCount: Int = 1,
        thresholds: GestureThresholds = .standard
    ) {
        self.thresholds = thresholds
        self.startedOnSpaceBar = startedOnSpaceBar
        self.keyHasAlternates = keyHasAlternates && !startedOnSpaceBar
        self.typesOnDrift = typesOnDrift && !startedOnSpaceBar
        self.touchCount = max(1, touchCount)
        self.start = start
        self.last = start
    }

    /// More fingers joined the touch.
    public mutating func updateTouchCount(_ count: Int) {
        touchCount = max(touchCount, count)
    }

    /// Call when time passes without movement. Returns `.longPress` (keys with alternates only)
    /// or `.spaceCursorModeBegan` once, at the moment the hold is recognised.
    public mutating func tick(at time: TimeInterval) -> GestureEvent? {
        let held = time - start.time
        guard maxDistance < thresholds.tapMaxMovement, touchCount == 1 else { return nil }
        if startedOnSpaceBar {
            if !isInCursorMode && held >= thresholds.cursorHoldDuration {
                isInCursorMode = true
                cursorAnchorX = last.point.x
                return .spaceCursorModeBegan
            }
        } else if keyHasAlternates && !isLongPress && held >= thresholds.longPressDuration {
            isLongPress = true
            return .longPress(start.point)
        }
        return nil
    }

    /// Call for each new position. Returns any events that happen now: a hold being recognised,
    /// or cursor movement while in cursor mode.
    public mutating func move(to sample: TouchSample) -> [GestureEvent] {
        var events: [GestureEvent] = []
        // A hold is only recognised if the touch is still close to where it started; if it has
        // moved away, it could have started moving any time since the last sample.
        if Self.distance(start.point, sample.point) < thresholds.tapMaxMovement, let held = tick(at: sample.time) {
            events.append(held)
        }
        last = sample
        maxDistance = max(maxDistance, Self.distance(start.point, sample.point))
        if isInCursorMode {
            let characters = Int(((sample.point.x - cursorAnchorX) / thresholds.cursorPointsPerCharacter).rounded(.towardZero))
            if characters != cursorReported {
                events.append(.spaceCursorDrag(deltaCharacters: characters - cursorReported))
                cursorReported = characters
            }
        }
        return events
    }

    /// Call when the touch lifts. Returns the final meaning of the touch. In cursor mode this is
    /// `.spaceCursorDrag` with any movement not yet reported (often zero).
    public mutating func end(at sample: TouchSample) -> GestureEvent {
        let moveEvents = move(to: sample)
        if isInCursorMode {
            let pending = moveEvents.reduce(0) { sum, event in
                if case .spaceCursorDrag(let d) = event { return sum + d }
                return sum
            }
            return .spaceCursorDrag(deltaCharacters: pending)
        }
        if isLongPress { return .longPress(start.point) }

        let duration = sample.time - start.time
        let dx = sample.point.x - start.point.x
        let dy = sample.point.y - start.point.y
        let distance = Self.distance(start.point, sample.point)

        if maxDistance < thresholds.tapMaxMovement {
            // Held still on the space bar long enough for cursor mode (which, with no movement,
            // does nothing), or on a key with alternates long enough for them, though no timer fired.
            if startedOnSpaceBar && duration >= thresholds.tapMaxDuration { return .spaceCursorDrag(deltaCharacters: 0) }
            if keyHasAlternates && duration >= thresholds.longPressDuration { return .longPress(start.point) }
            // Any other still touch is a tap, however long it was held.
            return .tap(start.point)
        }
        let direction = Self.direction(dx: dx, dy: dy, maxAngle: thresholds.swipeMaxAngle)
        let swipeDistance = (direction == .up || direction == .down)
            ? thresholds.swipeMinDistanceVertical : thresholds.swipeMinDistance
        guard distance >= swipeDistance, let direction else {
            // A quick touch that drifted but never went as far as a swipe is a tap where it went
            // down, so fast typing doesn't lose letters. Only on keys that type; any other key
            // ignores it.
            if typesOnDrift && touchCount == 1 && maxDistance < swipeDistance
                && duration < thresholds.driftTapMaxDuration {
                return .tap(start.point)
            }
            return .none
        }
        if startedOnSpaceBar && touchCount == 1 && (direction == .left || direction == .right) {
            return .spaceQuickSwipe(direction)
        }
        return .swipe(direction, fingers: touchCount)
    }

    /// The swipe the touch has already made, though the finger is still down: as far from the start,
    /// and as straight, as a finished swipe must be. Acting on it now rather than when the finger
    /// lifts is what makes swipes feel immediate. Not for the space bar, where a sideways move
    /// may still be told apart by how it ends.
    public var swipeSoFar: SwipeDirection? {
        guard !startedOnSpaceBar, touchCount == 1, !isLongPress else { return nil }
        let dx = last.point.x - start.point.x, dy = last.point.y - start.point.y
        guard let direction = Self.direction(dx: dx, dy: dy, maxAngle: thresholds.swipeMaxAngle) else { return nil }
        let needed = (direction == .up || direction == .down)
            ? thresholds.swipeMinDistanceVertical : thresholds.swipeMinDistance
        return Self.distance(start.point, last.point) >= needed ? direction : nil
    }

    /// The touch so far is a quick drift that would type its key if it lifted at `time`: on a key
    /// that types on a drift, under `driftTapMaxDuration`, and never as far from where it started
    /// as the shorter swipe distance, so a swipe under way is never taken for one.
    public func isDriftTap(at time: TimeInterval) -> Bool {
        typesOnDrift && touchCount == 1 && !isLongPress && !isInCursorMode
            && maxDistance < min(thresholds.swipeMinDistance, thresholds.swipeMinDistanceVertical)
            && time - start.time < thresholds.driftTapMaxDuration
    }

    /// The touch has drifted further than a tap, but if it lifted at `time` it could still type
    /// its key as a quick drift, or it could go on to be a swipe: what it means is open until it
    /// lifts, goes as far as the longer swipe distance, or is down for `driftTapMaxDuration`.
    /// What later fingers do waits for it meanwhile (`TouchActionQueue`), so letters stay in
    /// order without the start of a real swipe being typed as a letter.
    public func isUndecided(at time: TimeInterval) -> Bool {
        typesOnDrift && touchCount == 1 && !isLongPress && !isInCursorMode
            && maxDistance >= thresholds.tapMaxMovement
            && maxDistance < max(thresholds.swipeMinDistance, thresholds.swipeMinDistanceVertical)
            && time - start.time < thresholds.driftTapMaxDuration
    }

    /// The swipe direction for a movement, or nil if it is too diagonal. Doesn't check the
    /// distance.
    public static func swipeDirection(dx: CGFloat, dy: CGFloat, maxAngle: Double) -> SwipeDirection? {
        direction(dx: dx, dy: dy, maxAngle: maxAngle)
    }

    /// The swipe direction, or nil if the movement is too diagonal.
    static func direction(dx: CGFloat, dy: CGFloat, maxAngle: Double) -> SwipeDirection? {
        let ax = abs(Double(dx)), ay = abs(Double(dy))
        let angleFromHorizontal = atan2(ay, ax) * 180 / .pi
        if angleFromHorizontal <= maxAngle { return dx > 0 ? .right : .left }
        if 90 - angleFromHorizontal <= maxAngle { return dy > 0 ? .down : .up }
        return nil
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(b.x - a.x, b.y - a.y)
    }
}

/// Turns a finished touch into a gesture.
public enum GestureClassifier {
    /// Classifies a whole touch from its samples (first sample is touch-down, last is lift-off).
    /// A still hold counts as if a timer had ticked at every sample.
    public static func classify(
        _ samples: [TouchSample],
        startedOnSpaceBar: Bool,
        keyHasAlternates: Bool = false,
        typesOnDrift: Bool = false,
        touchCount: Int = 1,
        thresholds: GestureThresholds = .standard
    ) -> GestureEvent {
        guard let first = samples.first else { return .none }
        var tracker = TouchTracker(
            start: first, startedOnSpaceBar: startedOnSpaceBar, keyHasAlternates: keyHasAlternates,
            typesOnDrift: typesOnDrift, touchCount: touchCount, thresholds: thresholds
        )
        guard samples.count > 1 else { return tracker.end(at: first) }
        var cursorTotal = 0
        for sample in samples.dropFirst().dropLast() {
            for event in tracker.move(to: sample) {
                if case .spaceCursorDrag(let d) = event { cursorTotal += d }
            }
        }
        let final = tracker.end(at: samples[samples.count - 1])
        if case .spaceCursorDrag(let d) = final { return .spaceCursorDrag(deltaCharacters: cursorTotal + d) }
        return final
    }
}
