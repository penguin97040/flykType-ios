import KeyboardCore
import UIKit

/// One drawn key. Touches are handled by `KeyAreaView`, so this view ignores them.
///
/// - Separate: flat and rounded, with a thin darker edge along the bottom.
/// - Joined: square, filling its cell; `KeyAreaView` draws the hairlines between keys.
/// - No outlines: no fill or edge, only the label or symbol (accent fills for an active shift
///   or action return key, and a faint fill while pressed).
final class KeyCapView: UIView {
    private let label = UILabel()
    private let symbol = UIImageView()
    private(set) var definition: KeyDefinition?
    private var baseColour: UIColor = .clear
    private var pressedColour: UIColor = .clear
    private var cornerRadius = KeyboardMetrics.keyCornerRadius
    /// Where the label and symbol are centred, in this view's coordinates. Nil for the whole
    /// view; a joined cap can be wider than its key, but its label stays over the key.
    var contentRect: CGRect? {
        didSet { if contentRect != oldValue { setNeedsLayout() } }
    }

    /// Fades the pressed colour out on release instead of snapping back (off with Reduce Motion).
    var fadesRelease = true
    /// The colour a release fade is heading for, while one runs.
    private var releaseTarget: UIColor?

    var isPressed = false {
        didSet {
            guard isPressed != oldValue else { return }
            layer.removeAnimation(forKey: "backgroundColor")
            releaseTarget = nil
            if isPressed || !fadesRelease {
                backgroundColor = isPressed ? pressedColour : baseColour
            } else {
                // Let go softly rather than snapping back.
                let target = baseColour
                releaseTarget = target
                UIView.animate(withDuration: 0.14, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                    self.backgroundColor = target
                } completion: { _ in
                    if self.releaseTarget === target { self.releaseTarget = nil }
                }
            }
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
    }

    /// Text shown on the key, for the key popup.
    var displayedText: String? { label.isHidden ? nil : label.text }

    /// Sets the key's look from the layout, the engine state and the style.
    func configure(_ key: KeyDefinition, state: TypingState, style: KeyboardStyle, dimLetters: Bool) {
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
        if useAccent {
            baseColour = style.accent
            pressedColour = KeyboardStyle.blend(style.accent, with: style.board, amount: 0.3)
            foreground = style.onAccent
        } else if outlineFree {
            baseColour = .clear
            pressedColour = style.text.withAlphaComponent(style.isDark ? 0.14 : 0.1)
            if isFunction { alpha = 0.7 }
        } else if isFunction {
            baseColour = style.functionKey
            pressedColour = style.functionKeyPressed
        } else {
            baseColour = style.key
            pressedColour = style.keyPressed
        }
        // Leave a release fade running if it already ends on the right colour. If the key's own
        // tap changed its colour (shift turning on), go straight to the new one.
        if isPressed || releaseTarget == nil || releaseTarget != baseColour {
            if !isPressed, releaseTarget != nil {
                layer.removeAnimation(forKey: "backgroundColor")
                releaseTarget = nil
            }
            backgroundColor = isPressed ? pressedColour : baseColour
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
