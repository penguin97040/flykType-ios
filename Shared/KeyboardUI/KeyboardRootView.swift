import KeyboardCore
import UIKit

/// The input view used by both the extension and the in-app playground. It plays input clicks
/// and holds the keyboard's height constraint.
final class KeyboardInputView: UIInputView, UIInputViewAudioFeedback {
    let root = KeyboardRootView()
    private var heightConstraint: NSLayoutConstraint?

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 400, height: 260), inputViewStyle: .keyboard)
        allowsSelfSizing = true
        translatesAutoresizingMaskIntoConstraints = false
        root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: leadingAnchor),
            root.trailingAnchor.constraint(equalTo: trailingAnchor),
            root.topAnchor.constraint(equalTo: topAnchor),
            root.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var enableInputClicksWhenVisible: Bool { true }

    /// Called when the view moves to a window (or off one), so the height cap can use the
    /// screen's size.
    var onWindowChange: (() -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        deliverEdgeTouchesAtOnce()
        onWindowChange?()
    }

    /// iOS puts gesture recognisers of its own on the keyboard's window that hold back touches near
    /// the sides of the screen while they work out whether a system gesture is starting. The
    /// outermost keys then answer late, or get the touch and its lift together. Call it again
    /// once the keyboard is on screen, as iOS may add them after the view has its window.
    func deliverEdgeTouchesAtOnce() {
        for recogniser in window?.gestureRecognizers ?? [] where recogniser.delaysTouchesBegan {
            recogniser.delaysTouchesBegan = false
        }
    }

    private var contentHeight: CGFloat = 0

    /// Sets the height of the strip and keys. Any bottom safe area inside this view (the home
    /// indicator, when used as an in-app input view) is added on top. Priority 999 so it gives
    /// way while iOS sets up the view.
    func setContentHeight(_ height: CGFloat) {
        contentHeight = height
        let total = height + safeAreaInsets.bottom
        if let heightConstraint {
            if heightConstraint.constant != total { heightConstraint.constant = total }
            return
        }
        let constraint = heightAnchor.constraint(equalToConstant: total)
        constraint.priority = UILayoutPriority(999)
        constraint.isActive = true
        heightConstraint = constraint
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        if contentHeight > 0 { setContentHeight(contentHeight) }
    }
}

/// The suggestion strip on top, then the keys or the emoji panel, with an overlay for popups.
/// The strip's corrections row lies over the top of the keys.
final class KeyboardRootView: UIView {
    let strip = SuggestionStripView()
    let keyArea = KeyAreaView()
    private(set) lazy var emojiPanel: EmojiPanelView = {
        let panel = EmojiPanelView()
        panel.overlay = overlay
        panel.isHidden = true
        insertSubview(panel, belowSubview: overlay)
        return panel
    }()
    private var hasEmojiPanel = false
    let overlay = PassthroughView()
    var stripHeight: CGFloat = KeyboardMetrics.stripHeight(landscape: false) {
        didSet { if stripHeight != oldValue { setNeedsLayout() } }
    }
    /// The corrections row, which hangs below the strip over the top of the keys.
    var correctionRowHeight: CGFloat = KeyboardMetrics.correctionRowHeight(landscape: false) {
        didSet { if correctionRowHeight != oldValue { setNeedsLayout() } }
    }

    var showsEmojiPanel = false {
        didSet {
            guard showsEmojiPanel != oldValue else { return }
            if showsEmojiPanel {
                hasEmojiPanel = true
                emojiPanel.isHidden = false
            } else if hasEmojiPanel {
                emojiPanel.isHidden = true
            }
            keyArea.isHidden = showsEmojiPanel
            keyArea.cancelAllTouches()
            setNeedsLayout()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        addSubview(keyArea)
        // Above the keys: its corrections row hangs over the first row of keys.
        addSubview(strip)
        addSubview(overlay)
        keyArea.overlay = overlay
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let content = bounds.inset(by: UIEdgeInsets(top: 0, left: safeAreaInsets.left, bottom: 0, right: safeAreaInsets.right))
        strip.correctionRowHeight = correctionRowHeight
        strip.frame = CGRect(x: content.minX, y: 0, width: content.width, height: stripHeight + correctionRowHeight)
        let keysFrame = CGRect(x: content.minX, y: stripHeight, width: content.width, height: max(0, bounds.height - stripHeight - safeAreaInsets.bottom))
        keyArea.frame = keysFrame
        if hasEmojiPanel { emojiPanel.frame = keysFrame }
        overlay.frame = bounds
    }
}

/// A view that draws on top but lets touches through.
final class PassthroughView: UIView {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { false }
}
