import KeyboardCore
import UIKit

/// What the key area reports. The controller decides what each one means (normal typing or
/// typing into the emoji search).
@MainActor
protocol KeyAreaViewDelegate: AnyObject {
    /// Key frames were recomputed for a new size or layout, in this view's coordinates.
    func keyArea(_ keyArea: KeyAreaView, didUpdate frames: [KeyFrame])
    /// A finger touched down on a key.
    func keyArea(_ keyArea: KeyAreaView, beganTouchOn key: KeyFrame)
    /// A key was tapped. For letters, `point` is where the finger aimed
    /// (`LayoutGeometry.aim`).
    func keyArea(_ keyArea: KeyAreaView, tapped key: KeyFrame, at point: CGPoint)
    func keyArea(_ keyArea: KeyAreaView, swiped direction: SwipeDirection)
    func keyAreaSwipedSpaceBar(_ keyArea: KeyAreaView, direction: SwipeDirection)
    func keyAreaBeganCursorMovement(_ keyArea: KeyAreaView)
    func keyArea(_ keyArea: KeyAreaView, movedCursorBy characters: Int)
    /// The space bar let go of the cursor.
    func keyAreaEndedCursorMovement(_ keyArea: KeyAreaView)
    /// Backspace pressed or still held. `wholeWord` once it has been held a while.
    func keyArea(_ keyArea: KeyAreaView, backspace wholeWord: Bool)
    func keyArea(_ keyArea: KeyAreaView, choseAlternate text: String)
    /// A touch on the globe key, to pass to `handleInputModeList(from:with:)`.
    func keyArea(_ keyArea: KeyAreaView, globeTouchedWith event: UIEvent?)
}

/// Draws the keys and turns touches into taps, swipes, long-presses and space-bar gestures.
/// Each finger has its own `TouchTracker`; a display link drives the trackers while any finger
/// is down, so a still finger can become a long-press or start cursor mode.
final class KeyAreaView: UIView {
    weak var delegate: KeyAreaViewDelegate?
    /// The view popups and alternates are drawn in. It covers the suggestion strip too, so a
    /// top-row popup can rise above the keys and still stay inside the keyboard.
    weak var overlay: UIView?

    private(set) var frames: [KeyFrame] = []
    private var keyboardLayout: KeyboardLayout?
    private var layoutMetrics = LayoutMetrics.standard
    private var framesSize: CGSize = .zero
    /// Rows in the current layout, for row shading.
    private var rowCount = 0
    /// Goes up whenever the key frames are rebuilt, so the row bands know to redraw.
    private var framesGeneration = 0
    /// What the row bands were last drawn for; they are redrawn only when this changes.
    private var rowBandsKey: RowBandsKey?

    /// What the keys and the hairlines between them were last drawn for. Every tap publishes the
    /// engine's state, often more than once, and drawing every key again each time is slow.
    private var keysKey: KeysKey?
    private var dividersKey: RowBandsKey?

    private struct KeysKey: Equatable {
        var framesGeneration: Int
        var style: KeyboardStyle
        var language: KeyboardLanguage
        var shift: ShiftState
        var returnKey: FieldReturnKey
        var dimsLetters: Bool
        var fadesRelease: Bool
    }

    private struct RowBandsKey: Equatable {
        var framesGeneration: Int
        var size: CGSize
        var keyStyle: KeyStyle
        var colour: UIColor
        var scale: CGFloat
    }
    private var keyViews: [KeyCapView] = []
    private var state = TypingState()
    private var style: KeyboardStyle?
    var showsKeyPopups = true
    /// When false (Reduce Motion), popups and pressed keys go at once instead of fading, and
    /// the swipe glow only fades (no growing).
    var animatesEffects = true
    /// Makes the key area non-interactive, for the settings preview.
    var isStatic = false

    /// Hairlines between keys, for the Joined key style.
    private let dividers = CAShapeLayer()
    /// Full-width bands behind every other row, when rows are shaded.
    private let rowBands = CAShapeLayer()
    /// A soft glow across the whole middle row of letters, shown for a moment when a swipe is
    /// recognised.
    private let glowView = SwipeGlowView()
    private var swipeGlow: CAGradientLayer { glowView.gradient }
    /// Popups not in use. Each finger gets its own, and a released one fades out on its own, so
    /// fast typing leaves a short trail of fading letters.
    private var idlePopups: [KeyPopupView] = []
    /// Popups still fading out, oldest first.
    private var fadingPopups: [KeyPopupView] = []
    private lazy var alternatesView = AlternatesBubbleView()

    private var records: [ObjectIdentifier: TouchRecord] = [:]
    /// What fingers do, waiting behind an earlier finger whose meaning is still open, so taps and
    /// swipes reach the delegate in the order the fingers touched down.
    private var actions = TouchActionQueue<ObjectIdentifier, TouchAction>()
    /// Waiting actions are being done (`performWaitingActions`). One of them may change the
    /// layout and so cancel every touch; the loop already under way then does the rest, in order.
    private var isPerforming = false
    private var displayLink: CADisplayLink?
    private var isInCursorMode = false {
        didSet { if isInCursorMode != oldValue { refreshKeys() } }
    }
    private let selectionFeedback = UISelectionFeedbackGenerator()
    var allowsHaptics = false

    static let backspaceRepeatDelay: TimeInterval = 0.4
    static let backspaceRepeatInterval: TimeInterval = 0.08
    static let backspaceWordDelay: TimeInterval = 1.5
    static let backspaceWordInterval: TimeInterval = 0.2
    /// A tapped key's popup stays fully shown at least this long after it appears, then fades
    /// over `popupFadeDuration`.
    static let popupMinimumShow: TimeInterval = 0.2
    static let popupFadeDuration: TimeInterval = 0.15
    /// A finger that moves less than this counts as held still, for a held swipe left.
    static let holdStillDistance: CGFloat = 8
    /// Most popups shown at once (pressed and fading).
    static let maxPopups = 6

    /// A delegate call for something a finger did.
    private enum TouchAction {
        case tapped(KeyFrame, CGPoint)
        case swiped(SwipeDirection)
        case swipedSpaceBar(SwipeDirection)
        case beganCursorMovement
        case movedCursor(Int)
        case endedCursorMovement
        case backspace(wholeWord: Bool)
        case choseAlternate(String)
    }

    private final class TouchRecord {
        let id: ObjectIdentifier
        var tracker: TouchTracker
        let key: KeyFrame
        /// Where a tap counts as landing (`LayoutGeometry.aim`).
        let aimedPoint: CGPoint
        /// Already acted on (an earlier tap finished early by a later finger).
        var isFinished = false
        var showsAlternates = false
        var nextBackspace: TimeInterval = 0
        /// The popup over this finger's key, if any.
        var popup: KeyPopupView?
        /// Where and when the finger last moved more than `holdStillDistance`; a held swipe
        /// counts from then, so a slow swipe still moving doesn't.
        var stillSince: (point: CGPoint, time: TimeInterval)
        /// Set once the finger has swiped left: holding it there deletes more words.
        var heldDelete: HeldSwipeDelete?
        /// Moves the cursor on while a space-bar drag rests at the side of the screen.
        var edgeScroll = CursorEdgeScroll()

        init(id: ObjectIdentifier, tracker: TouchTracker, key: KeyFrame, aimedPoint: CGPoint) {
            self.id = id
            self.tracker = tracker
            self.key = key
            self.aimedPoint = aimedPoint
            self.stillSince = (tracker.start.point, tracker.start.time)
        }

        var isStillTapLike: Bool {
            tracker.maxDistance < tracker.thresholds.tapMaxMovement && !tracker.isLongPress && !tracker.isInCursorMode
        }

        /// Lifting the finger at `time` would type the key: it is still, or a quick drift short
        /// of a swipe on a key that types (`TouchTracker.isDriftTap`).
        func wouldTap(at time: TimeInterval) -> Bool {
            isStillTapLike || tracker.isDriftTap(at: time)
        }

        /// Whether the finger may still turn out to be a tap or a swipe (`TouchTracker.isUndecided`).
        func isUndecided(at time: TimeInterval) -> Bool {
            !isFinished && !showsAlternates && tracker.isUndecided(at: time)
        }
    }

    /// Keys that only type a character, so a quick touch that drifts still types it. Keys that
    /// act (return, shift, the page keys) ignore a drift, so a flick never sends a message.
    static func typesOnDrift(_ key: KeyFrame) -> Bool {
        switch key.key.kind {
        case .character, .period: true
        default: false
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isExclusiveTouch = false
        rowBands.actions = ["path": NSNull(), "fillColor": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer.addSublayer(rowBands)
        dividers.fillColor = nil
        dividers.actions = ["path": NSNull(), "strokeColor": NSNull(), "lineWidth": NSNull()]
        addSubview(glowView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Content

    func setLayout(_ layout: KeyboardLayout, metrics: LayoutMetrics) {
        guard layout != keyboardLayout || metrics != layoutMetrics else { return }
        keyboardLayout = layout
        layoutMetrics = metrics
        cancelAllTouches()
        rebuildFrames()
    }

    func apply(state: TypingState, style: KeyboardStyle) {
        let languageChanged = state.language != self.state.language
        let styleChanged = self.style?.keyStyle != style.keyStyle
        let accentChanged = self.style?.accent != style.accent
        self.state = state
        self.style = style
        backgroundColor = .clear
        if styleChanged { placeKeyViews() }
        if accentChanged {
            let accent = style.accent
            swipeGlow.colors = [accent.withAlphaComponent(0).cgColor, accent.cgColor, accent.cgColor, accent.withAlphaComponent(0).cgColor]
        }
        refreshKeys()
        updateDividers()
        updateRowBands()
        if languageChanged, case .languageChanged? = state.notice,
           let space = keyViews.first(where: { $0.definition?.kind == .space }) {
            space.crossFadeLabel(animated: animatesEffects)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != framesSize { rebuildFrames() }
        placeGlow()
    }

    /// Lays the glow over the middle row of letters (the a–l row in English, with or without
    /// the number row), the full width of the keyboard and as tall as the row's touch areas.
    private func placeGlow() {
        let middle = (rowCount - 1) / 2
        let row = frames.filter { $0.row == middle }.map(\.hitFrame)
        guard let top = row.map(\.minY).min(), let bottom = row.map(\.maxY).max() else {
            glowView.frame = .zero
            return
        }
        glowView.frame = CGRect(x: 0, y: top, width: bounds.width, height: bottom - top)
    }

    private func rebuildFrames() {
        framesSize = bounds.size
        guard let keyboardLayout, bounds.width > 0, bounds.height > 0 else { return }
        frames = LayoutGeometry.frames(for: keyboardLayout, in: bounds.size, metrics: layoutMetrics)
        rowCount = keyboardLayout.rows.count
        framesGeneration += 1
        while keyViews.count < frames.count {
            let view = KeyCapView()
            insertSubview(view, belowSubview: glowView)
            keyViews.append(view)
        }
        while keyViews.count > frames.count {
            keyViews.removeLast().removeFromSuperview()
        }
        placeKeyViews()
        refreshKeys()
        updateDividers()
        updateRowBands()
        placeGlow()
        delegate?.keyArea(self, didUpdate: frames)
    }

    /// What a key's cap covers. Joined caps fill the key's whole touch area, so rows narrower
    /// than the keyboard (such as a–l) reach the edges with no board showing, except that the
    /// first row's caps start at the key's own top, leaving the board clear under the
    /// corrections row (its touch area still reaches the top). Other styles draw the key's
    /// own frame.
    private func capRect(for key: KeyFrame) -> CGRect {
        guard style?.keyStyle == .joined else { return key.frame }
        var cap = key.hitFrame
        if key.row == 0 {
            cap.size.height = cap.maxY - key.frame.minY
            cap.origin.y = key.frame.minY
        }
        return cap
    }

    /// Sizes the caps and keeps each label centred on the key's own frame, which is where the
    /// autocorrect expects fingers to aim.
    private func placeKeyViews() {
        for (view, key) in zip(keyViews, frames) {
            let cap = capRect(for: key)
            view.frame = cap
            view.contentRect = key.frame.offsetBy(dx: -cap.minX, dy: -cap.minY)
        }
    }

    private func refreshKeys() {
        guard let style else { return }
        let key = KeysKey(
            framesGeneration: framesGeneration, style: style, language: state.language, shift: state.shift,
            returnKey: state.traits.returnKey, dimsLetters: isInCursorMode, fadesRelease: animatesEffects
        )
        guard key != keysKey else { return }
        keysKey = key
        for (view, frame) in zip(keyViews, frames) {
            view.fadesRelease = animatesEffects
            view.configure(frame.key, state: state, style: style, dimLetters: isInCursorMode, shadedRow: Self.isShaded(row: frame.row, of: rowCount, style: style))
        }
    }

    /// Draws a one-pixel line along every edge where two joined keys meet, snapped to the
    /// pixel grid so the lines stay crisp. Hidden for the other styles.
    private func updateDividers() {
        guard let style, style.keyStyle == .joined, !frames.isEmpty else {
            dividers.removeFromSuperlayer()
            dividersKey = nil
            return
        }
        let key = RowBandsKey(
            framesGeneration: framesGeneration, size: bounds.size, keyStyle: style.keyStyle,
            colour: style.board, scale: max(traitCollection.displayScale, 1)
        )
        guard key != dividersKey else { return }
        dividersKey = key
        // Re-inserted each time so keys added since stay underneath.
        layer.insertSublayer(dividers, below: glowView.layer)
        let scale = max(traitCollection.displayScale, 1)
        let pixel = 1 / scale
        // The line fills the one pixel just after the shared edge, rounded to the pixel grid.
        func snap(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale + pixel / 2 }
        let path = UIBezierPath()
        let rows = Dictionary(grouping: frames, by: \.row)
        for (row, keys) in rows {
            let sorted = keys.sorted { $0.column < $1.column }
            let caps = sorted.map(capRect(for:))
            for (a, b) in zip(caps, caps.dropFirst()) where abs(a.maxX - b.minX) < 0.5 {
                let x = snap(a.maxX)
                path.move(to: CGPoint(x: x, y: a.minY))
                path.addLine(to: CGPoint(x: x, y: a.maxY))
            }
            // Along the top of this row, wherever a key of the row above sits over it.
            guard let above = rows[row - 1]?.map(capRect(for:)), let first = caps.first, let last = caps.last else { continue }
            let y = snap(first.minY)
            let left = max(first.minX, above.map(\.minX).min() ?? 0)
            let right = min(last.maxX, above.map(\.maxX).max() ?? 0)
            if right > left {
                path.move(to: CGPoint(x: left, y: y))
                path.addLine(to: CGPoint(x: right, y: y))
            }
        }
        dividers.frame = bounds
        dividers.path = path.cgPath
        dividers.lineWidth = pixel
        dividers.strokeColor = style.board.cgColor
    }

    /// Rows are counted from the bottom, which every page shares: the bottom row (123, space,
    /// return) is shaded, the one above it isn't, and so on upwards. So the bottom row looks
    /// the same on every page, whether or not the letters page has a number row on top.
    static func isShaded(row: Int, of rowCount: Int, style: KeyboardStyle) -> Bool {
        style.shadesAlternateRows && (rowCount - 1 - row) % 2 == 0
    }

    /// Fills a full-width band behind each shaded row, from the top of its touch area to the
    /// bottom, so neighbouring bands meet the unshaded rows with no gap. Joined caps cover the
    /// band, so for them the caps are tinted instead (see `KeyCapView`).
    private func updateRowBands() {
        guard let style, style.shadesAlternateRows, style.keyStyle != .joined, !frames.isEmpty else {
            rowBands.isHidden = true
            rowBandsKey = nil
            return
        }
        let scale = max(traitCollection.displayScale, 1)
        let key = RowBandsKey(
            framesGeneration: framesGeneration, size: bounds.size, keyStyle: style.keyStyle,
            colour: style.rowShade, scale: scale
        )
        // Called on every keystroke; the bands only change with the frames, style or theme.
        guard key != rowBandsKey else { return }
        rowBandsKey = key
        func snap(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
        let path = UIBezierPath()
        for (row, keys) in Dictionary(grouping: frames, by: \.row) where Self.isShaded(row: row, of: rowCount, style: style) {
            let top = snap(keys.map(\.hitFrame.minY).min() ?? 0)
            let bottom = snap(keys.map(\.hitFrame.maxY).max() ?? 0)
            path.append(UIBezierPath(rect: CGRect(x: 0, y: top, width: bounds.width, height: bottom - top)))
        }
        rowBands.isHidden = false
        rowBands.frame = bounds
        rowBands.path = path.cgPath
        rowBands.fillColor = style.rowShade.cgColor
    }

    private func keyView(for key: KeyFrame) -> KeyCapView? {
        guard let index = frames.firstIndex(of: key), keyViews.indices.contains(index) else { return nil }
        return keyViews[index]
    }

    // MARK: Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !isStatic else { return }
        defer { performWaitingActions() }
        for touch in touches {
            let point = touch.location(in: self)
            guard let (key, aimedPoint) = LayoutGeometry.aim(at: point, in: frames) else { continue }
            // A new finger finishes earlier still taps straight away, so fast typing stays in order.
            finishPendingTaps()
            stopHeldDeletes()
            // Only keys with alternates turn a pause into a long-press; on any other key a
            // pause followed by a swipe is still a swipe.
            let tracker = TouchTracker(
                start: TouchSample(point, touch.timestamp),
                startedOnSpaceBar: key.key.kind == .space,
                keyHasAlternates: !key.key.alternates.isEmpty,
                typesOnDrift: Self.typesOnDrift(key)
            )
            let id = ObjectIdentifier(touch)
            let record = TouchRecord(id: id, tracker: tracker, key: key, aimedPoint: aimedPoint)
            records[id] = record
            actions.touchBegan(id)
            keyView(for: key)?.isPressed = true
            delegate?.keyArea(self, beganTouchOn: key)

            switch key.key.kind {
            case .backspace:
                actions.add(.backspace(wholeWord: false), by: id)
                record.nextBackspace = touch.timestamp + Self.backspaceRepeatDelay
            case .nextKeyboard:
                delegate?.keyArea(self, globeTouchedWith: event)
            case .character, .period:
                showPopup(for: record)
            default:
                break
            }
        }
        if !records.isEmpty { startDisplayLink() }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        // A finger that has gone as far as a swipe no longer holds back later ones.
        defer { performWaitingActions() }
        for touch in touches {
            guard let record = records[ObjectIdentifier(touch)] else { continue }
            if record.isFinished {
                // Only a held swipe left still cares where the finger is.
                let point = touch.location(in: self), still = record.stillSince.point
                if hypot(point.x - still.x, point.y - still.y) >= Self.holdStillDistance {
                    record.stillSince = (point, touch.timestamp)
                }
                continue
            }
            let samples = event?.coalescedTouches(for: touch) ?? [touch]
            for sample in samples {
                let point = sample.location(in: self)
                handle(record.tracker.move(to: TouchSample(point, sample.timestamp)), for: record)
                let still = record.stillSince.point
                if hypot(point.x - still.x, point.y - still.y) >= Self.holdStillDistance {
                    record.stillSince = (point, sample.timestamp)
                }
                swipeIfFarEnough(record, at: sample.timestamp)
                if record.isFinished { break }
            }
            if record.key.key.kind == .nextKeyboard {
                delegate?.keyArea(self, globeTouchedWith: event)
            }
            if record.showsAlternates {
                alternatesView.track(x: touch.location(in: overlay ?? self).x)
            } else {
                letGoIfSwiping(record, at: touch.timestamp)
            }
        }
    }

    /// Lets go of the key and its popup once the finger can no longer type it: it has moved
    /// further than a tap, and isn't a quick drift that would still type the key (which keeps
    /// its popup, as any typed letter does).
    private func letGoIfSwiping(_ record: TouchRecord, at time: TimeInterval) {
        guard !record.showsAlternates, !record.tracker.isInCursorMode, !record.wouldTap(at: time) else { return }
        keyView(for: record.key)?.isPressed = false
        releasePopup(of: record, quickly: true)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        // The fingers lifting are no longer undecided: their own actions go first, then those
        // that waited for them.
        defer { performWaitingActions() }
        for touch in touches {
            guard let record = records.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
            defer { actions.touchEnded(record.id) }
            keyView(for: record.key)?.isPressed = false
            releasePopup(of: record, quickly: false)
            if record.key.key.kind == .nextKeyboard {
                delegate?.keyArea(self, globeTouchedWith: event)
            }
            guard !record.isFinished else { continue }
            let point = touch.location(in: self)
            let result = record.tracker.end(at: TouchSample(point, touch.timestamp))
            finish(record, with: result)
        }
        if records.isEmpty { stopDisplayLink() }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        // A cancelled finger does nothing more and holds nothing back; what it did before still
        // goes ahead in order.
        defer { performWaitingActions() }
        for touch in touches {
            guard let record = records.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
            keyView(for: record.key)?.isPressed = false
            releasePopup(of: record, quickly: true)
            if record.tracker.isInCursorMode {
                isInCursorMode = false
                actions.add(.endedCursorMovement, by: record.id)
            }
            actions.touchEnded(record.id)
        }
        alternatesView.isHidden = true
        if records.isEmpty { stopDisplayLink() }
    }

    /// Ends every touch without acting on it further (the layout changed under the fingers, or
    /// the keyboard is going away). What fingers already did and is still waiting goes ahead,
    /// in order, so nothing typed is lost, and a cursor movement under way ends in its place.
    func cancelAllTouches() {
        for record in records.values {
            keyView(for: record.key)?.isPressed = false
            if record.tracker.isInCursorMode { actions.add(.endedCursorMovement, by: record.id) }
            actions.touchEnded(record.id)
        }
        // Before the records go: the popups of fingers still down are found through them.
        hideAllPopups()
        records.removeAll()
        isInCursorMode = false
        alternatesView.isHidden = true
        stopDisplayLink()
        // With no finger down, nothing holds the waiting actions back.
        performWaitingActions()
    }

    /// Types the keys of fingers still down that would be taps if they lifted now, when a new
    /// finger lands: only fingers still held still. A finger that has drifted may be starting a
    /// swipe, so it is left to finish; what later fingers do waits for it meanwhile
    /// (`performWaitingActions`).
    private func finishPendingTaps() {
        for record in records.values where !record.isFinished && Self.typesOnDrift(record.key) && record.isStillTapLike {
            record.isFinished = true
            keyView(for: record.key)?.isPressed = false
            releasePopup(of: record, quickly: false)
            actions.add(.tapped(record.key, record.aimedPoint), by: record.id)
        }
    }

    /// Does what fingers did, in the order they touched down, as far as no earlier finger is still
    /// undecided (a drift that may yet type its key or become a swipe). Such a finger holds the
    /// others back for at most `GestureThresholds.driftTapMaxDuration`.
    private func performWaitingActions() {
        guard !isPerforming else { return }
        isPerforming = true
        defer { isPerforming = false }
        while true {
            let now = ProcessInfo.processInfo.systemUptime
            let undecided = Set(records.values.filter { $0.isUndecided(at: now) }.map(\.id))
            guard let action = actions.next(undecided: undecided) else { return }
            perform(action)
        }
    }

    private func perform(_ action: TouchAction) {
        guard let delegate else { return }
        switch action {
        case .tapped(let key, let point): delegate.keyArea(self, tapped: key, at: point)
        case .swiped(let direction): delegate.keyArea(self, swiped: direction)
        case .swipedSpaceBar(let direction): delegate.keyAreaSwipedSpaceBar(self, direction: direction)
        case .beganCursorMovement: delegate.keyAreaBeganCursorMovement(self)
        case .movedCursor(let characters): delegate.keyArea(self, movedCursorBy: characters)
        case .endedCursorMovement: delegate.keyAreaEndedCursorMovement(self)
        case .backspace(let wholeWord): delegate.keyArea(self, backspace: wholeWord)
        case .choseAlternate(let text): delegate.keyArea(self, choseAlternate: text)
        }
    }

    /// Events that happen while a finger is still down.
    private func handle(_ events: [GestureEvent], for record: TouchRecord) {
        for event in events {
            switch event {
            case .longPress:
                showAlternatesIfAny(for: record)
            case .spaceCursorModeBegan:
                isInCursorMode = true
                actions.add(.beganCursorMovement, by: record.id)
                if allowsHaptics { selectionFeedback.prepare() }
            case .spaceCursorDrag(let delta) where delta != 0:
                actions.add(.movedCursor(delta), by: record.id)
                if allowsHaptics { selectionFeedback.selectionChanged() }
            default:
                break
            }
        }
    }

    private func finish(_ record: TouchRecord, with result: GestureEvent) {
        stopHeldDeletes()
        if record.showsAlternates {
            alternatesView.isHidden = true
            if alternatesView.selectedIndex == 0 {
                // Still on the key's own character: an ordinary (slow) tap, decoded like any other.
                actions.add(.tapped(record.key, record.aimedPoint), by: record.id)
            } else if let text = alternatesView.selectedAlternate {
                actions.add(.choseAlternate(text), by: record.id)
            }
            return
        }
        switch record.key.key.kind {
        case .backspace, .nextKeyboard:
            return
        default:
            break
        }
        switch result {
        case .tap, .longPress:
            actions.add(.tapped(record.key, record.aimedPoint), by: record.id)
        case .swipe(let direction, _):
            flash()
            actions.add(.swiped(direction), by: record.id)
        case .spaceQuickSwipe(let direction):
            flash()
            actions.add(.swipedSpaceBar(direction), by: record.id)
        case .spaceCursorDrag(let delta):
            if delta != 0 { actions.add(.movedCursor(delta), by: record.id) }
            isInCursorMode = false
            actions.add(.endedCursorMovement, by: record.id)
        case .spaceCursorModeBegan, .none:
            if record.tracker.isInCursorMode {
                isInCursorMode = false
                actions.add(.endedCursorMovement, by: record.id)
            }
        }
    }

    // MARK: Timing

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func tick() {
        // A finger down too long to type its key no longer holds back later ones.
        defer { performWaitingActions() }
        let now = ProcessInfo.processInfo.systemUptime
        for record in records.values where !record.isFinished {
            if let event = record.tracker.tick(at: now) {
                handle([event], for: record)
            }
            if record.tracker.isInCursorMode {
                // No haptics: they would go on for as long as the finger rests there.
                let step = record.edgeScroll.step(x: record.tracker.last.point.x, width: bounds.width, at: now)
                if step != 0 { actions.add(.movedCursor(step), by: record.id) }
            }
            // A drift held too long to be a tap no longer shows the key pressed.
            if record.popup != nil || keyView(for: record.key)?.isPressed == true {
                letGoIfSwiping(record, at: now)
            }
            if record.key.key.kind == .backspace, now >= record.nextBackspace {
                let wholeWord = now - record.tracker.start.time >= Self.backspaceWordDelay
                actions.add(.backspace(wholeWord: wholeWord), by: record.id)
                record.nextBackspace = now + (wholeWord ? Self.backspaceWordInterval : Self.backspaceRepeatInterval)
            }
        }
        for record in records.values { deleteHeldSwipeIfDue(record, now: now) }
    }

    // MARK: Swipes

    /// Acts on a swipe as soon as the finger has gone far enough, without waiting for it to lift.
    /// Lifting it then does nothing more; holding a swipe left there deletes further words.
    private func swipeIfFarEnough(_ record: TouchRecord, at time: TimeInterval) {
        guard !record.isFinished, !record.showsAlternates, let direction = record.tracker.swipeSoFar else { return }
        switch record.key.key.kind {
        case .backspace, .nextKeyboard: return
        default: break
        }
        record.isFinished = true
        stopHeldDeletes()
        if direction == .left { record.heldDelete = HeldSwipeDelete(swipedAt: time) }
        keyView(for: record.key)?.isPressed = false
        releasePopup(of: record, quickly: true)
        flash()
        actions.add(.swiped(direction), by: record.id)
    }

    /// Deletes the next word for a swipe left that is being held (`HeldSwipeDelete`). The finger
    /// can wander once words are going; lifting it stops, and so does using another finger.
    private func deleteHeldSwipeIfDue(_ record: TouchRecord, now: TimeInterval) {
        let movedLeft = record.tracker.start.point.x - record.stillSince.point.x
        guard record.heldDelete?.deletesWord(at: now, stillSince: record.stillSince.time, movedLeft: movedLeft) == true else { return }
        flash()
        actions.add(.swiped(.left), by: record.id)
    }

    /// Another finger is typing or swiping, so a thumb left resting after its swipe left isn't
    /// holding it to delete more: it would take away what the other one types. Also called for
    /// taps on the strip, which this view doesn't see.
    func stopHeldDeletes() {
        for record in records.values { record.heldDelete = nil }
    }

    // MARK: Popups

    private var overlayContainer: CGRect { (overlay ?? self).bounds }

    private func showPopup(for record: TouchRecord) {
        guard showsKeyPopups, let style, let overlay, let view = keyView(for: record.key), let text = view.displayedText else { return }
        let popup = dequeuePopup()
        if popup.superview !== overlay { overlay.addSubview(popup) }
        overlay.bringSubviewToFront(popup)
        popup.show(text, above: convert(record.key.frame, to: overlay), within: overlayContainer, style: style, animated: animatesEffects)
        record.popup = popup
    }

    /// A popup to show: an idle one, or else the oldest one still fading.
    private func dequeuePopup() -> KeyPopupView {
        if let idle = idlePopups.popLast() { return idle }
        let inUse = records.values.compactMap(\.popup).count + fadingPopups.count
        if inUse >= Self.maxPopups, !fadingPopups.isEmpty {
            let oldest = fadingPopups.removeFirst()
            oldest.stopFading()
            return oldest
        }
        return KeyPopupView()
    }

    /// Lets go of a finger's popup. After a tap it stays until it has been up for
    /// `popupMinimumShow`, then fades; after a swipe or a cancelled touch it goes quickly.
    private func releasePopup(of record: TouchRecord, quickly: Bool) {
        guard let popup = record.popup else { return }
        record.popup = nil
        fadingPopups.append(popup)
        let delay = quickly ? 0 : max(0, Self.popupMinimumShow - (CACurrentMediaTime() - popup.shownAt))
        let duration = animatesEffects ? (quickly ? 0.08 : Self.popupFadeDuration) : 0
        popup.fadeOut(after: delay, duration: duration) { [weak self, weak popup] in
            guard let self, let popup, let index = self.fadingPopups.firstIndex(where: { $0 === popup }) else { return }
            self.fadingPopups.remove(at: index)
            self.idlePopups.append(popup)
        }
    }

    private func hideAllPopups() {
        for popup in fadingPopups {
            popup.stopFading()
            idlePopups.append(popup)
        }
        fadingPopups.removeAll()
        for record in records.values {
            guard let popup = record.popup else { continue }
            record.popup = nil
            popup.stopFading()
            idlePopups.append(popup)
        }
    }

    /// Shows the key's own character, selected, followed by its alternates. Letting go without
    /// sliding types the key's own character as a normal tap.
    private func showAlternatesIfAny(for record: TouchRecord) {
        guard let style, let overlay, !record.key.key.alternates.isEmpty else { return }
        let own: String
        switch record.key.key.kind {
        case .character(let c): own = c
        case .period: own = "."
        default: own = record.key.key.label
        }
        var alternates = [own] + record.key.key.alternates.filter { $0 != own }
        if record.key.key.isLetter && state.shift != .off {
            alternates = alternates.map { $0.uppercased() }
        }
        releasePopup(of: record, quickly: true)
        keyView(for: record.key)?.isPressed = false
        if alternatesView.superview !== overlay { overlay.addSubview(alternatesView) }
        alternatesView.show(alternates, above: convert(record.key.frame, to: overlay), within: overlayContainer, style: style)
        record.showsAlternates = true
        if allowsHaptics { selectionFeedback.selectionChanged() }
    }

    // MARK: Swipe glow

    /// A short glow in the accent colour across the whole middle row of letters, to show a
    /// swipe was recognised. Timed on Fleksy's: it comes on at once, brightens a little more
    /// over about 0.18 s, then fades out over about 0.18 s. A held swipe left glows again with
    /// each word, carrying on from the glow already showing rather than dipping first. With
    /// Reduce Motion it is fainter and only fades.
    private func flash() {
        guard style != nil else { return }
        let peak: Float = animatesEffects ? 0.2 : 0.12
        let current = swipeGlow.presentation()?.opacity ?? 0
        swipeGlow.removeAllAnimations()
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        if animatesEffects {
            fade.values = [max(current, peak * 0.7), peak, peak, 0]
            fade.keyTimes = [0, 0.45, 0.55, 1]
            fade.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .linear), CAMediaTimingFunction(name: .linear)]
            fade.duration = 0.4
        } else {
            fade.values = [max(current, peak), 0]
            fade.duration = 0.3
        }
        swipeGlow.opacity = 0
        swipeGlow.add(fade, forKey: "glow")
    }
}

/// Holds the swipe glow: a band across the middle row whose top and bottom edges soften to
/// nothing, so it has no hard outline. A view rather than a bare layer so key views can be
/// inserted below it.
private final class SwipeGlowView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }
    var gradient: CAGradientLayer { layer as! CAGradientLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        gradient.type = .axial
        gradient.startPoint = CGPoint(x: 0.5, y: 0)
        gradient.endPoint = CGPoint(x: 0.5, y: 1)
        gradient.locations = [0, 0.12, 0.88, 1]
        gradient.opacity = 0
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
