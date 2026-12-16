import Foundation

/// Keeps what several fingers do in the order they touched down, while an earlier finger's
/// meaning is still open.
///
/// A finger that has drifted further than a tap but not as far as a swipe may still turn out to
/// be either (`TouchTracker.isUndecided`). What later fingers do meanwhile (a tap, a swipe) waits
/// here, and goes ahead once every finger that touched down before it is decided: it lifted (its
/// own action goes first), went as far as a swipe, or was down too long to be a tap. Nothing is
/// dropped or done twice: each action added comes out of `next` exactly once.
///
/// `Touch` identifies a finger (the key area uses the touch object's identity); `Action` is
/// whatever the caller does for it.
public struct TouchActionQueue<Touch: Hashable, Action> {
    /// Fingers down, by the order they touched down in.
    private var order: [Touch: Int] = [:]
    private var nextOrder = 0
    /// Actions waiting, with the touch-down order of the finger that did them, in the order added.
    private var waiting: [(order: Int, action: Action)] = []

    public init() {}

    /// Actions still waiting.
    public var count: Int { waiting.count }

    /// A finger touched down. It comes after every finger already down.
    public mutating func touchBegan(_ touch: Touch) {
        order[touch] = nextOrder
        nextOrder += 1
    }

    /// The finger lifted or was cancelled. Its actions already added still come out in order.
    public mutating func touchEnded(_ touch: Touch) {
        order[touch] = nil
    }

    /// Adds what a finger does. A finger not known (already ended) counts as touching down now.
    public mutating func add(_ action: Action, by touch: Touch) {
        if order[touch] == nil { touchBegan(touch) }
        waiting.append((order[touch]!, action))
    }

    /// The next action that can go ahead, given the fingers still undecided, taken out of the
    /// queue; nil if none can yet. Actions come out by the touch-down order of their fingers, and
    /// a finger's own actions in the order added. Take them one at a time, since doing one may
    /// change what else is waiting.
    public mutating func next(undecided: Set<Touch>) -> Action? {
        guard let first = waiting.indices.min(by: { waiting[$0].order < waiting[$1].order }) else { return nil }
        let entry = waiting[first]
        let blocked = undecided.contains { touch in
            guard let earlier = order[touch] else { return false }
            return earlier < entry.order
        }
        guard !blocked else { return nil }
        waiting.remove(at: first)
        return entry.action
    }
}
