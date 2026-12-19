import UIKit

/// The enlarged letter shown above a key while it's held.
final class KeyPopupView: UIView {
    private let label = UILabel()
    /// When it was last shown, as `CACurrentMediaTime`.
    private(set) var shownAt: CFTimeInterval = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.cornerRadius = 9
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.shadowOffset = CGSize(width: 0, height: 2)
        layer.shadowRadius = 4
        layer.shadowOpacity = 0.18
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.5
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds.insetBy(dx: 3, dy: 0)
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 9).cgPath
    }

    /// Shows `text` above `keyRect` (both in the overlay's coordinates), kept inside `bounds`.
    /// It appears at once, fully shown, as Fleksy's do.
    func show(_ text: String, above keyRect: CGRect, within container: CGRect, style: KeyboardStyle, animated: Bool) {
        stopFading()
        backgroundColor = style.key
        // A one-pixel accent edge: enough to lift it off a key of the same colour.
        layer.borderWidth = 1 / max(traitCollection.displayScale, 1)
        layer.borderColor = style.accent.withAlphaComponent(0.5).cgColor
        layer.shadowColor = UIColor.black.cgColor
        // Grows gently with the key size, so it stays bigger than the letter on the key.
        let grow = style.functionSize(1)
        label.font = style.font(.medium, 32 * grow)
        label.textColor = style.text
        label.text = text
        let width = max(keyRect.width + 16, 44)
        let height = (52 * grow).rounded()
        var rect = CGRect(x: keyRect.midX - width / 2, y: keyRect.minY - height - 4, width: width, height: height)
        rect.origin.x = min(max(rect.minX, container.minX + 2), container.maxX - width - 2)
        rect.origin.y = max(rect.minY, container.minY + 1)
        frame = rect
        isHidden = false
        alpha = 1
        shownAt = CACurrentMediaTime()
    }

    private var fadeGeneration = 0

    /// After `delay`, fades out while sinking and shrinking a little, then hides and calls
    /// `completion`. With no duration it hides at the end of the delay.
    func fadeOut(after delay: TimeInterval, duration: TimeInterval, completion: @escaping () -> Void) {
        fadeGeneration += 1
        let generation = fadeGeneration
        guard duration > 0 else {
            guard delay > 0 else {
                stopFading()
                completion()
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                // A popup taken back into use meanwhile has a new generation; leave it alone.
                guard let self, self.fadeGeneration == generation else { return }
                self.stopFading()
                completion()
            }
            return
        }
        // The fade says where it starts (fully shown) rather than carrying on from what is on
        // screen. A quick tap can touch down and lift before the screen is redrawn, and a popup
        // used before is then still on screen as it ended last time: faded out. Starting from
        // that, the popup never showed at all.
        let sunk = CGAffineTransform(translationX: 0, y: 2).scaledBy(x: 0.94, y: 0.94)
        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 1
        opacity.toValue = 0
        let sink = CABasicAnimation(keyPath: "transform")
        sink.fromValue = CATransform3DIdentity
        sink.toValue = CATransform3DMakeAffineTransform(sunk)
        let fade = CAAnimationGroup()
        fade.animations = [opacity, sink]
        fade.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        fade.duration = duration
        // Shown as it starts until the delay is over.
        fade.fillMode = .backwards
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                // A popup taken back into use meanwhile has a new generation; leave it alone.
                guard let self, self.fadeGeneration == generation else { return }
                self.stopFading()
                completion()
            }
        }
        alpha = 0
        transform = sunk
        layer.add(fade, forKey: "fade")
        CATransaction.commit()
    }

    /// Ends any fade at once, leaving the popup hidden and ready to show again.
    func stopFading() {
        fadeGeneration += 1
        layer.removeAllAnimations()
        transform = .identity
        alpha = 1
        isHidden = true
    }
}

/// The row shown after a long-press: the key's own character first (selected), then its
/// alternates. The finger slides to choose.
final class AlternatesBubbleView: UIView {
    private(set) var alternates: [String] = []
    private(set) var selectedIndex = 0
    private var cells: [UILabel] = []
    private let highlight = UIView()
    private var cellWidth: CGFloat = 36
    private var style: KeyboardStyle?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.cornerRadius = 10
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.shadowOffset = CGSize(width: 0, height: 2)
        layer.shadowRadius = 5
        layer.shadowOpacity = 0.2
        highlight.layer.cornerRadius = 7
        highlight.layer.cornerCurve = .continuous
        addSubview(highlight)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var selectedAlternate: String? { alternates.indices.contains(selectedIndex) ? alternates[selectedIndex] : nil }

    /// Shows the alternates above `keyRect`, in the overlay's coordinates, kept inside `container`.
    func show(_ alternates: [String], above keyRect: CGRect, within container: CGRect, style: KeyboardStyle) {
        self.alternates = alternates
        self.style = style
        selectedIndex = 0
        anchorX = nil
        backgroundColor = style.key
        layer.borderColor = style.accent.withAlphaComponent(0.55).cgColor
        layer.shadowColor = UIColor.black.cgColor
        highlight.backgroundColor = style.accent

        let longest = alternates.map(\.count).max() ?? 1
        cellWidth = max(min(keyRect.width + 4, 42), longest > 2 ? CGFloat(longest) * 11 + 12 : 34)
        let padding: CGFloat = 4
        let height: CGFloat = 50
        let maxCells = max(1, Int((container.width - padding * 2 - 4) / cellWidth))
        if alternates.count > maxCells {
            cellWidth = (container.width - padding * 2 - 4) / CGFloat(alternates.count)
        }
        let width = cellWidth * CGFloat(alternates.count) + padding * 2

        cells.forEach { $0.removeFromSuperview() }
        cells = alternates.enumerated().map { index, text in
            let label = UILabel(frame: CGRect(x: padding + CGFloat(index) * cellWidth, y: padding, width: cellWidth, height: height - padding * 2))
            label.text = text
            label.textAlignment = .center
            label.font = style.font(.medium, text.count > 2 ? 16 : 24)
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.5
            addSubview(label)
            return label
        }

        // Start over the key, so the first item (the key's own character) is under the finger.
        var rect = CGRect(x: keyRect.minX - padding, y: keyRect.minY - height - 4, width: width, height: height)
        rect.origin.x = min(max(rect.minX, container.minX + 2), container.maxX - width - 2)
        rect.origin.y = max(rect.minY, container.minY + 1)
        frame = rect
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 10).cgPath
        isHidden = false
        updateSelection()
    }

    /// Where the finger was when tracking began. Selection follows how far the finger has moved
    /// from here, so the first item stays chosen until the finger slides, even when the bubble
    /// had to be shifted to fit at the screen edge.
    private var anchorX: CGFloat?

    /// Picks the alternate the finger has slid to (`x` in the overlay's coordinates).
    func track(x: CGFloat) {
        guard !alternates.isEmpty else { return }
        guard let anchorX else { anchorX = x; return }
        let moved = x - anchorX
        let steps = moved < cellWidth / 2 ? 0 : Int((moved + cellWidth / 2) / cellWidth)
        let index = min(max(steps, 0), alternates.count - 1)
        if index != selectedIndex {
            selectedIndex = index
            updateSelection()
        }
    }

    private func updateSelection() {
        guard let style, cells.indices.contains(selectedIndex) else { return }
        highlight.frame = cells[selectedIndex].frame.insetBy(dx: 1, dy: 0)
        for (index, cell) in cells.enumerated() {
            cell.textColor = index == selectedIndex ? style.onAccent : style.text
        }
    }
}
