import KeyboardCore
import UIKit

/// One drawn key. Touches are handled by `KeyAreaView`, so this view ignores them.
///
/// - Separate: flat and rounded, with a thin darker edge along the bottom.
/// - Joined: square, filling its cell; `KeyAreaView` draws the hairlines between keys.
/// - No outlines: no fill or edge, only the label or symbol (accent fills for an active shift
///   or action return key).
///
/// A press shows a highlight layer over the cap that eases in very quickly and fades out
/// softly, the same way in every style. With outlines it covers the cap in the pressed key
/// colour; without, it is a soft rounded shape behind the label.
final class KeyCapView: UIView {
    private let label = UILabel()
    private let symbol = UIImageView()
    private let highlight = CALayer()
    private(set) var definition: KeyDefinition?
    private var cornerRadius = KeyboardMetrics.keyCornerRadius
    private var usesRoundHighlight = false
    /// Where the label and symbol are centred, in this view's coordinates. Nil for the whole
    /// view; a joined cap can be wider than its key, but its label stays over the key.
    var contentRect: CGRect? {
        didSet { if contentRect != oldValue { setNeedsLayout() } }
    }

    /// Eases the highlight in and out instead of snapping (off with Reduce Motion).
    var fadesRelease = true

    /// The highlight takes this long to appear: short enough that a tap never feels late,
    /// long enough to soften the change.
    static let pressDuration: CFTimeInterval = 0.05
    static let releaseDuration: CFTimeInterval = 0.2

    var isPressed = false {
        didSet {
            guard isPressed != oldValue else { return }
            let target: Float = isPressed ? 1 : 0
            let current = highlight.presentation()?.opacity ?? highlight.opacity
            highlight.removeAnimation(forKey: "press")
            highlight.opacity = target
            guard fadesRelease, current != target else { return }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = current
            fade.toValue = target
            fade.duration = isPressed ? Self.pressDuration : Self.releaseDuration
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            highlight.add(fade, forKey: "press")
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.cornerRadius = KeyboardMetrics.keyCornerRadius
        layer.cornerCurve = .continuous
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowRadius = 0
        layer.shadowOpacity = 1
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        label.baselineAdjustment = .alignCenters
        symbol.contentMode = .center
        highlight.opacity = 0
        highlight.cornerCurve = .continuous
        // No implicit animations: frames and colours change at once; presses are animated by hand.
        highlight.actions = ["opacity": NSNull(), "bounds": NSNull(), "position": NSNull(), "backgroundColor": NSNull(), "cornerRadius": NSNull()]
        layer.addSublayer(highlight)
        addSubview(label)
        addSubview(symbol)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let content = contentRect ?? bounds
        label.frame = content.insetBy(dx: 2, dy: 0)
        symbol.frame = content
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: cornerRadius).cgPath
        layoutHighlight()
    }

    /// With outlines the highlight is the cap itself. Without, it is a rounded shape a little
    /// inside the key, so it reads as a soft glow behind the letter rather than a box.
    private func layoutHighlight() {
        if usesRoundHighlight {
            let content = contentRect ?? bounds
            let shape = content.insetBy(dx: min(2, content.width * 0.06), dy: min(4, content.height * 0.08))
            highlight.frame = shape
            highlight.cornerRadius = min(shape.width, shape.height) * 0.4
        } else {
            highlight.frame = bounds
            highlight.cornerRadius = cornerRadius
        }
    }

    /// Text shown on the key, for the key popup.
    var displayedText: String? { label.isHidden ? nil : label.text }

    /// Sets the key's look from the layout, the engine state and the style.
    func configure(_ key: KeyDefinition, state: TypingState, style: KeyboardStyle, dimLetters: Bool, shadedRow: Bool = false) {
        definition = key
        var text: String?
        var font = style.font(.medium, style.letterSize)
        var symbolName: String?
        var isFunction = true
        var foreground = style.text
        var useAccent = false
        var alpha: CGFloat = 1

        switch key.kind {
        case .character(let c):
            isFunction = false
            if key.isLetter {
                text = state.shift == .off ? c : c.uppercased()
            } else {
                text = key.label.isEmpty ? c : key.label
                font = style.font(.regular, 22 * style.keyScale)
            }
            if dimLetters { alpha = 0.25 }
        case .shift:
            switch state.shift {
            case .off: symbolName = "shift"
            case .on: symbolName = "shift.fill"; useAccent = true
            case .capsLock: symbolName = "capslock.fill"; useAccent = true
            }
        case .backspace:
            symbolName = "delete.left"
        case .space:
            isFunction = false
            text = state.language.displayName
            font = style.font(.regular, style.functionSize(14))
            alpha = 0.55
        case .returnKey:
            let (name, isAction) = Self.returnSymbol(for: state.traits.returnKey)
            symbolName = name
            useAccent = isAction
        case .period:
            isFunction = false
            text = key.label.isEmpty ? "." : key.label
            if dimLetters { alpha = 0.25 }
        case .page:
            text = key.label
            font = style.font(.medium, style.functionSize(16))
        case .emoji:
            symbolName = "face.smiling"
        case .nextKeyboard:
            symbolName = "globe"
        }

        let outlineFree = style.keyStyle == .outlineFree
        var baseColour: UIColor
        var pressedColour: UIColor
        if useAccent {
            baseColour = style.accent
            pressedColour = KeyboardStyle.blend(style.accent, with: style.board, amount: 0.3)
            foreground = style.onAccent
        } else if outlineFree {
            baseColour = .clear
            pressedColour = style.text.withAlphaComponent(style.isDark ? 0.13 : 0.09)
            if isFunction { alpha = 0.7 }
        } else if isFunction {
            baseColour = style.functionKey
            pressedColour = style.functionKeyPressed
        } else {
            baseColour = style.key
            pressedColour = style.keyPressed
        }
        // Joined caps hide the row band behind them, so a shaded row tints the caps instead.
        if shadedRow && style.keyStyle == .joined && !useAccent {
            baseColour = style.shaded(baseColour)
            pressedColour = style.shaded(pressedColour)
        }
        backgroundColor = baseColour
        highlight.backgroundColor = pressedColour.cgColor
        // An accent cap keeps a full-cap highlight even without outlines.
        let roundHighlight = outlineFree && !useAccent
        if roundHighlight != usesRoundHighlight {
            usesRoundHighlight = roundHighlight
            setNeedsLayout()
        }

        // Joined keys are square and edgeless; the hairlines between them do the work.
        let radius = style.keyStyle == .joined ? 0 : KeyboardMetrics.keyCornerRadius
        if radius != cornerRadius {
            cornerRadius = radius
            layer.cornerRadius = radius
            setNeedsLayout()
        }
        layer.shadowOpacity = style.keyStyle == .separate ? 1 : 0
        layer.shadowColor = style.keyEdge.cgColor

        if let symbolName {
            let configuration = UIImage.SymbolConfiguration(pointSize: style.functionSize(18), weight: .regular)
            symbol.image = UIImage(systemName: symbolName, withConfiguration: configuration)
            symbol.tintColor = foreground.withAlphaComponent(alpha)
            symbol.isHidden = false
            label.isHidden = true
        } else {
            symbol.isHidden = true
            label.isHidden = false
            label.font = font
            label.textColor = foreground.withAlphaComponent(alpha)
            if label.text != text { label.text = text }
        }
        accessibilityLabel = Self.accessibilityName(for: key, text: text)
    }

    /// Fades the space bar's label to a new language name.
    func crossFadeLabel(animated: Bool) {
        guard animated else { return }
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.25
        label.layer.add(fade, forKey: "fade")
    }

    static func returnSymbol(for type: FieldReturnKey) -> (name: String, isAction: Bool) {
        switch type {
        case .default: ("arrow.turn.down.left", false)
        case .go, .route, .join, .continue: ("arrow.right", true)
        case .google, .yahoo, .search: ("magnifyingglass", true)
        case .send: ("arrow.up", true)
        case .done: ("checkmark", true)
        case .next: ("arrow.right.to.line", false)
        case .emergencyCall: ("phone.fill", true)
        }
    }

    private static func accessibilityName(for key: KeyDefinition, text: String?) -> String? {
        switch key.kind {
        case .shift: "Shift"
        case .backspace: "Delete"
        case .returnKey: "Return"
        case .emoji: "Emoji"
        case .nextKeyboard: "Next keyboard"
        default: text
        }
    }
}
