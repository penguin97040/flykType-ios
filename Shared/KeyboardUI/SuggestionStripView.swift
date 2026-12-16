import KeyboardCore
import UIKit

/// The strip above the keys. It has two pages, switched by a sideways swipe on the strip that
/// follows the finger:
///
/// - **Suggestions:** two rows. The top row holds up to three predictions of the next word (or
///   of the word being typed), best in the middle; tapping one types it. The smaller bottom row
///   lists the corrections that swiping down and up step through, with the letters as typed
///   first and the selected one in a soft accent capsule. It hangs over the top of the key area,
///   to save height, and ignores touches, so taps there reach the keys. The selected
///   word is always at the strip's centre: changing the selection slides the whole row under a
///   fixed capsule, and words near the edges fade out.
/// - **Quick inserts:** the user's saved snippets (email, phone number and so on), in the top
///   row's height.
///
/// A hairline in a faint text colour divides the top row from the keys below, in every theme
/// and key style. It stays put while the pages slide.
///
/// It also shows brief "added"/"removed" confirmations, and the query and results while
/// searching emojis.
final class SuggestionStripView: UIView, UIGestureRecognizerDelegate {
    enum Mode { case suggestions, quickInserts }

    /// A prediction in the top row was tapped; the index is into the predictions, best first.
    var onSelectPrediction: ((Int) -> Void)?
    /// A correction was chosen with VoiceOver (the row ignores touches otherwise).
    var onSelectSuggestion: ((Int) -> Void)?
    var onSelectEmoji: ((String) -> Void)?
    var onQuickInsert: ((QuickInsert) -> Void)?
    var animates = true
    private(set) var mode: Mode = .suggestions

    private let suggestionsPage = UIView()
    private let predictionRow = UIView()
    private var predictionSlots: [PredictionSlot] = []
    private var predictionSeparators: [UIView] = []
    /// Between the top row and the keys.
    private let bottomDivider = UIView()
    private var predictions: [String] = []
    /// Clips and fades the corrections at its edges. It doesn't move.
    private let correctionClip = UIView()
    private let correctionFade = CAGradientLayer()
    /// The corrections and the capsule. Its bounds' x origin slides the row (set in code only).
    private let correctionRow = UIView()
    /// Width of the laid-out corrections, from the first word's left edge to the last's right.
    private var correctionRowWidth: CGFloat = 0
    private let capsule = UIView()
    private var labels: [CorrectionLabel] = []
    private var suggestions: [String] = []
    private var selectedIndex: Int?
    private var style: KeyboardStyle?
    private var language: KeyboardLanguage = .enNZ

    private let quickPage = UIView()
    private let quickScroll = UIScrollView()
    private let quickEmptyLabel = UILabel()
    private var quickInserts: [QuickInsert] = []
    private var quickButtons: [QuickInsertButton] = []
    private let pageChevron = PageChevronView()
    private lazy var modePan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
    /// Which way the page being dragged in comes from: +1 from the right, -1 from the left.
    private var dragSide: CGFloat = 0
    /// Goes up with every page move, so the end of an older one leaves a newer one alone.
    private var pageMoveGeneration = 0

    private let noticeView = UIView()
    private let noticeIcon = UIImageView()
    private let noticeLabel = UILabel()
    private var noticeGeneration = 0

    private let searchView = UIView()
    private let searchPill = UIView()
    private let searchIcon = UIImageView()
    private let searchLabel = UILabel()
    private let searchCaret = UIView()
    private let resultsView = UIScrollView()
    private var resultButtons: [UIButton] = []
    private var results: [String] = []
    private(set) var isSearching = false

    static let horizontalInset: CGFloat = 6
    static let itemPadding: CGFloat = 10
    static let itemSpacing: CGFloat = 2
    /// Height of the corrections row at the bottom of the strip, which lies over the keys.
    var correctionRowHeight: CGFloat = 22 {
        didSet { if correctionRowHeight != oldValue { setNeedsLayout() } }
    }
    /// The top row's height: the part of the strip above the keys.
    private var topRowHeight: CGFloat { max(0, bounds.height - correctionRowHeight) }
    /// The top row: the only part of the strip that takes touches.
    private var topRow: CGRect { CGRect(x: 0, y: 0, width: bounds.width, height: topRowHeight) }
    /// Display order of the predictions, left to right: the best in the middle.
    static let predictionOrder = [1, 0, 2]
    /// Room kept at the right edge for the page chevron.
    static let chevronWidth: CGFloat = 14

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true

        // The corrections only slide to follow the selection; a finger drag switches pages instead.
        correctionRow.isUserInteractionEnabled = false
        correctionRow.addSubview(capsule)
        capsule.layer.cornerCurve = .continuous
        correctionClip.isUserInteractionEnabled = false
        correctionClip.addSubview(correctionRow)
        correctionFade.startPoint = CGPoint(x: 0, y: 0.5)
        correctionFade.endPoint = CGPoint(x: 1, y: 0.5)
        correctionFade.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        correctionFade.actions = ["bounds": NSNull(), "position": NSNull(), "locations": NSNull()]
        correctionClip.layer.mask = correctionFade
        suggestionsPage.addSubview(correctionClip)
        for position in 0..<Self.predictionOrder.count {
            let slot = PredictionSlot()
            slot.addAction(UIAction { [weak self] _ in self?.predictionTapped(position) }, for: .touchUpInside)
            predictionRow.addSubview(slot)
            predictionSlots.append(slot)
            if position > 0 {
                let separator = UIView()
                separator.isUserInteractionEnabled = false
                predictionRow.addSubview(separator)
                predictionSeparators.append(separator)
            }
        }
        suggestionsPage.addSubview(predictionRow)
        addSubview(suggestionsPage)

        quickScroll.showsHorizontalScrollIndicator = false
        quickScroll.delaysContentTouches = false
        quickScroll.alwaysBounceHorizontal = false
        Self.hideEdgeEffects(of: quickScroll)
        quickPage.addSubview(quickScroll)
        quickEmptyLabel.textAlignment = .center
        quickEmptyLabel.adjustsFontSizeToFitWidth = true
        quickEmptyLabel.minimumScaleFactor = 0.7
        quickPage.addSubview(quickEmptyLabel)
        quickPage.isHidden = true
        addSubview(quickPage)

        pageChevron.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(chevronTapped)))
        addSubview(pageChevron)

        modePan.delegate = self
        addGestureRecognizer(modePan)
        quickScroll.panGestureRecognizer.require(toFail: modePan)

        noticeView.alpha = 0
        noticeView.isUserInteractionEnabled = false
        noticeIcon.contentMode = .center
        noticeView.addSubview(noticeIcon)
        noticeView.addSubview(noticeLabel)
        addSubview(noticeView)

        searchView.isHidden = true
        searchPill.layer.cornerRadius = 8
        searchPill.layer.cornerCurve = .continuous
        searchIcon.contentMode = .center
        searchPill.addSubview(searchIcon)
        searchPill.addSubview(searchLabel)
        searchPill.addSubview(searchCaret)
        searchView.addSubview(searchPill)
        resultsView.showsHorizontalScrollIndicator = false
        Self.hideEdgeEffects(of: resultsView)
        resultsView.delaysContentTouches = false
        searchView.addSubview(resultsView)
        addSubview(searchView)

        // Last, so a notice or the search doesn't cover it.
        bottomDivider.isUserInteractionEnabled = false
        addSubview(bottomDivider)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var pageFrame: CGRect {
        CGRect(x: 0, y: 0, width: max(0, bounds.width - Self.chevronWidth), height: bounds.height)
    }

    /// Only the top row takes touches; the corrections row below it lies over the keys.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        topRow.contains(point)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let page = pageFrame
        if suggestionsPage.transform == .identity { suggestionsPage.frame = page }
        if quickPage.transform == .identity { quickPage.frame = CGRect(x: page.minX, y: page.minY, width: page.width, height: topRowHeight) }
        let correctionHeight = min(correctionRowHeight, bounds.height)
        let predictionHeight = topRowHeight
        // Centred on the strip, clear of the chevron on both sides.
        predictionRow.frame = CGRect(x: Self.chevronWidth, y: 0, width: max(0, suggestionsPage.bounds.width - Self.chevronWidth), height: predictionHeight)
        correctionClip.frame = CGRect(x: 0, y: predictionHeight, width: suggestionsPage.bounds.width, height: correctionHeight)
        // Keep the slide (the bounds' origin) while resizing.
        correctionRow.bounds.size = correctionClip.bounds.size
        correctionRow.center = CGPoint(x: correctionClip.bounds.midX, y: correctionClip.bounds.midY)
        correctionFade.frame = correctionClip.bounds
        let fade = min(0.2, Self.correctionFadeWidth / max(correctionClip.bounds.width, 1))
        correctionFade.locations = [0, NSNumber(value: Double(fade)), NSNumber(value: Double(1 - fade)), 1]
        // One physical pixel, on the pixel grid, along the bottom of the top row.
        let pixel = 1 / max(traitCollection.displayScale, 1)
        bottomDivider.frame = CGRect(x: 0, y: predictionHeight - pixel, width: bounds.width, height: pixel)
        pageChevron.centreY = (predictionHeight / 2).rounded()
        layoutPredictions()
        quickScroll.frame = quickPage.bounds
        // Inset by the chevron's width on both sides, so the message is centred on the strip.
        quickEmptyLabel.frame = quickPage.bounds.inset(by: UIEdgeInsets(top: 0, left: Self.chevronWidth + 6, bottom: 0, right: 6))
        pageChevron.frame = CGRect(x: page.maxX, y: 0, width: Self.chevronWidth, height: predictionHeight)
        noticeView.frame = topRow
        searchView.frame = topRow
        layoutItems()
        moveSelection(animated: false)
        layoutQuickInserts()
        layoutNotice()
        layoutSearch()
    }

    // MARK: Suggestions

    func apply(state: TypingState, style: KeyboardStyle) {
        let styleChanged = self.style.map { $0.text != style.text || $0.accent != style.accent || $0.font != style.font } ?? true
        let languageChanged = state.language != language
        self.style = style
        language = state.language
        // A soft tint rather than solid accent, so the selection reads without shouting.
        capsule.backgroundColor = style.accent.withAlphaComponent(0.3)
        bottomDivider.backgroundColor = style.divider
        pageChevron.colour = style.text
        pageChevron.language = state.language
        if state.predictions != predictions || styleChanged {
            predictions = state.predictions
            updatePredictions()
        }
        let sameWords = state.suggestions == suggestions && !styleChanged
        suggestions = state.suggestions
        let oldSelection = selectedIndex
        selectedIndex = state.selectedIndex

        var slides = false
        if !sameWords {
            rebuildLabels()
            layoutItems()
            moveSelection(animated: false)
        } else if oldSelection != selectedIndex {
            slides = animates && oldSelection != nil && selectedIndex != nil
            moveSelection(animated: slides)
        }
        colourLabels(fading: slides ? [oldSelection, selectedIndex].compactMap { $0 } : [])
        if styleChanged || languageChanged { rebuildQuickInserts() }

        switch state.notice {
        case .wordAdded(let word): showNotice(.added(word))
        case .wordRemoved(let word): showNotice(.removed(word))
        case .wordSaveFailed: showNotice(.saveFailed)
        case .wordKeptForNow(let word, let added): showNotice(.keptForNow(word, added: added))
        case .swipeUpAgainToAdd(let word): showNotice(.confirmAdd(word))
        default: break
        }
        if isSearching { styleSearch() }
    }

    private func rebuildLabels() {
        guard let style else { return }
        while labels.count < suggestions.count {
            let label = CorrectionLabel()
            label.textAlignment = .center
            let index = labels.count
            label.onActivate = { [weak self] in
                guard let self, index < self.suggestions.count else { return false }
                self.onSelectSuggestion?(index)
                return true
            }
            correctionRow.addSubview(label)
            labels.append(label)
        }
        for (index, label) in labels.enumerated() {
            if index < suggestions.count {
                label.isHidden = false
                label.text = suggestions[index]
                label.font = style.font(.regular, 13)
                // Touches don't reach this row, but VoiceOver can still pick a word from it.
                label.accessibilityTraits = .button
            } else {
                label.isHidden = true
                label.text = nil
            }
        }
    }

    /// Colours the corrections. The words in `fading` (the old and new selection, while the
    /// row slides) change colour over the slide, so neither word flashes as it passes the capsule.
    private func colourLabels(fading: [Int] = []) {
        guard let style else { return }
        for (index, label) in labels.enumerated() where index < suggestions.count {
            let colour = index == selectedIndex ? style.text.withAlphaComponent(0.9) : style.text.withAlphaComponent(0.55)
            guard label.textColor != colour else { continue }
            if fading.contains(index) {
                UIView.transition(with: label, duration: Self.slideDuration, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                    label.textColor = colour
                }
            } else {
                label.textColor = colour
            }
        }
    }

    // MARK: Predictions

    private func updatePredictions() {
        guard let style else { return }
        for (position, slot) in predictionSlots.enumerated() {
            let index = Self.predictionOrder[position]
            let word = predictions.indices.contains(index) ? predictions[index] : nil
            slot.configure(word, style: style, isBest: index == 0)
        }
        for separator in predictionSeparators {
            separator.backgroundColor = style.text.withAlphaComponent(0.14)
        }
        layoutPredictions()
    }

    private func layoutPredictions() {
        let row = predictionRow.bounds
        let count = CGFloat(predictionSlots.count)
        guard count > 0, row.width > 0 else { return }
        let width = row.width / count
        for (position, slot) in predictionSlots.enumerated() {
            slot.frame = CGRect(x: (CGFloat(position) * width).rounded(), y: 0, width: width.rounded(), height: row.height)
        }
        let pixel = 1 / max(traitCollection.displayScale, 1)
        let lineHeight = (row.height * 0.46).rounded()
        for (offset, separator) in predictionSeparators.enumerated() {
            let x = (CGFloat(offset + 1) * width).rounded()
            // Only between two words, so a lone prediction doesn't sit between lines.
            separator.isHidden = predictionSlots[offset].isEmpty || predictionSlots[offset + 1].isEmpty
            separator.frame = CGRect(x: x, y: (row.height - lineHeight) / 2, width: pixel, height: lineHeight)
        }
    }

    private func predictionTapped(_ position: Int) {
        let index = Self.predictionOrder[position]
        guard predictions.indices.contains(index) else { return }
        onSelectPrediction?(index)
    }

    /// The strip's centre, in the corrections' clip coordinates. The page stops short of the
    /// chevron on the right, so this is right of the page's own centre.
    private var centreX: CGFloat { bounds.width / 2 }

    /// How long the corrections take to slide to a new selection.
    static let slideDuration: TimeInterval = 0.18

    /// How far in from each side the corrections fade out.
    static let correctionFadeWidth: CGFloat = 28

    /// Lays the words out in a row at their natural widths, from x = 0 in the row's own
    /// coordinates. Where the row sits on screen is set by its slide (see `targetOffset`).
    private func layoutItems() {
        let height = correctionRow.bounds.height
        var x: CGFloat = 0
        for (index, label) in labels.enumerated() where index < suggestions.count {
            let width = max(ceil(label.sizeThatFits(CGSize(width: .greatestFiniteMagnitude, height: height)).width) + Self.itemPadding * 2, 32)
            label.frame = CGRect(x: x, y: 0, width: width, height: height)
            x += width + Self.itemSpacing
        }
        correctionRowWidth = max(0, x - Self.itemSpacing)
    }

    private func capsuleFrame() -> CGRect? {
        guard let selectedIndex, labels.indices.contains(selectedIndex), selectedIndex < suggestions.count else { return nil }
        let rowHeight = correctionRow.bounds.height
        // Room above and below, so it touches neither the line above nor the keys below.
        let height = max(0, min(18, rowHeight - 6))
        let label = labels[selectedIndex].frame
        return CGRect(x: label.minX, y: (rowHeight - height) / 2, width: label.width, height: height)
    }

    /// The slide that puts the selected word's centre at the strip's centre, however far that
    /// pushes the other words off either side. With nothing selected, the row is centred.
    private func targetOffset(for capsule: CGRect?) -> CGFloat {
        let midX = capsule?.midX ?? correctionRowWidth / 2
        return (midX - centreX).rounded()
    }

    /// Moves the capsule to the selected word and slides the row by the same amount, in one
    /// short ease, so the capsule stays at the centre and the words pass under it.
    private func moveSelection(animated: Bool) {
        let target = capsuleFrame()
        let offset = targetOffset(for: target)
        let apply = {
            if let target { self.capsule.frame = target }
            self.correctionRow.bounds.origin.x = offset
        }
        if let target { capsule.layer.cornerRadius = target.height / 2 }
        if animated && target != nil && !capsule.isHidden {
            UIView.animate(withDuration: Self.slideDuration, delay: 0, options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState], animations: apply)
        } else {
            capsule.layer.removeAllAnimations()
            correctionRow.layer.removeAllAnimations()
            apply()
        }
        capsule.isHidden = target == nil
    }

    /// iOS blurs the edges of a scroll view where it meets the keyboard's frame. The strip's rows
    /// are only as tall as that blur, so in the real keyboard it covered every chip.
    private static func hideEdgeEffects(of scrollView: UIScrollView) {
        for effect in [scrollView.topEdgeEffect, scrollView.leftEdgeEffect, scrollView.bottomEdgeEffect, scrollView.rightEdgeEffect] {
            effect.isHidden = true
        }
    }

    // MARK: Quick inserts

    func setQuickInserts(_ items: [QuickInsert]) {
        guard items != quickInserts else { return }
        quickInserts = items
        rebuildQuickInserts()
    }

    private func rebuildQuickInserts() {
        guard let style else { return }
        quickButtons.forEach { $0.removeFromSuperview() }
        quickButtons = quickInserts.map { item in
            let button = QuickInsertButton(item: item, style: style)
            button.addAction(UIAction { [weak self] _ in self?.onQuickInsert?(item) }, for: .touchUpInside)
            quickScroll.addSubview(button)
            return button
        }
        quickEmptyLabel.isHidden = !quickInserts.isEmpty
        quickEmptyLabel.text = language == .ruRU
            ? "Быстрых вставок пока нет. Добавьте их в приложении flykType."
            : "No quick inserts yet. Add them in the flykType app."
        quickEmptyLabel.font = style.font(.regular, 14)
        quickEmptyLabel.textColor = style.text.withAlphaComponent(0.55)
        quickScroll.setContentOffset(.zero, animated: false)
        layoutQuickInserts()
    }

    private func layoutQuickInserts() {
        let height = topRowHeight
        let available = quickPage.bounds.width - Self.horizontalInset * 2
        guard !quickButtons.isEmpty, available > 0 else {
            quickScroll.contentSize = .zero
            return
        }
        // Share the width out: short items get what they need, longer ones split the rest and
        // truncate their preview. Nothing goes below 96 pt; past that the row scrolls.
        let spacing: CGFloat = 6
        var remaining = available - spacing * CGFloat(quickButtons.count - 1)
        var widths = [CGFloat](repeating: 0, count: quickButtons.count)
        let order = quickButtons.indices.sorted { quickButtons[$0].naturalWidth < quickButtons[$1].naturalWidth }
        for (position, index) in order.enumerated() {
            let share = remaining / CGFloat(order.count - position)
            let width = max(96, min(quickButtons[index].naturalWidth, share))
            widths[index] = width
            remaining -= width
        }
        // Centred on the strip when they all fit clear of the chevron; otherwise from the left.
        let rowWidth = widths.map { min($0, available) }.reduce(0, +) + spacing * CGFloat(quickButtons.count - 1)
        let fits = rowWidth <= bounds.width - 2 * (Self.chevronWidth + Self.horizontalInset)
        var x = fits ? (bounds.width / 2 - rowWidth / 2).rounded() : Self.horizontalInset
        let capsuleHeight = min(34, height - 8)
        for (button, width) in zip(quickButtons, widths) {
            button.frame = CGRect(x: x, y: (height - capsuleHeight) / 2, width: min(width, available), height: capsuleHeight)
            x += button.frame.width + spacing
        }
        quickScroll.contentSize = fits ? quickScroll.bounds.size : CGSize(width: x - spacing + Self.horizontalInset, height: height)
    }

    /// Switches between suggestions and quick inserts, sliding in the direction of the swipe.
    func setMode(_ newMode: Mode, animated: Bool, slidingLeft: Bool? = nil) {
        guard newMode != mode else { return }
        mode = newMode
        pageMoveGeneration += 1
        pageChevron.selected = newMode == .suggestions ? 0 : 1
        let incoming = newMode == .suggestions ? suggestionsPage : quickPage
        let outgoing = newMode == .suggestions ? quickPage : suggestionsPage
        incoming.layer.removeAllAnimations()
        outgoing.layer.removeAllAnimations()
        incoming.isHidden = false
        guard animated && animates else {
            incoming.transform = .identity
            outgoing.transform = .identity
            outgoing.isHidden = true
            setNeedsLayout()
            return
        }
        // Quick inserts sit to the right of suggestions.
        let left = slidingLeft ?? (newMode == .quickInserts)
        let distance = pageFrame.width * (left ? 1 : -1)
        incoming.transform = CGAffineTransform(translationX: distance, y: 0)
        slide(incoming: incoming, outgoing: outgoing, distance: distance, velocity: 0)
    }

    /// Finishes moving `incoming` into place and `outgoing` off by `distance`, quickly, carrying
    /// on at the finger's speed when it was dragged.
    private func slide(incoming: UIView, outgoing: UIView, distance: CGFloat, velocity: CGFloat) {
        pageMoveGeneration += 1
        let generation = pageMoveGeneration
        let remaining = abs(incoming.transform.tx)
        let springVelocity = remaining > 1 ? min(abs(velocity) / remaining, 30) : 0
        UIView.animate(withDuration: 0.2, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: springVelocity, options: [.allowUserInteraction, .beginFromCurrentState]) {
            incoming.transform = .identity
            incoming.alpha = 1
            outgoing.transform = CGAffineTransform(translationX: -distance, y: 0)
            outgoing.alpha = 0.4
        } completion: { _ in
            // A drag or another switch since then owns the pages now.
            guard self.pageMoveGeneration == generation else { return }
            outgoing.isHidden = self.mode == (outgoing === self.suggestionsPage ? .quickInserts : .suggestions)
            outgoing.transform = .identity
            outgoing.alpha = 1
            self.setNeedsLayout()
        }
    }

    override func gestureRecognizerShouldBegin(_ recogniser: UIGestureRecognizer) -> Bool {
        guard recogniser === modePan else { return super.gestureRecognizerShouldBegin(recogniser) }
        guard !isSearching else { return false }
        let velocity = modePan.velocity(in: self)
        guard abs(velocity.x) > abs(velocity.y) * 1.2 else { return false }
        // A long row of quick inserts scrolls; only switch pages from its ends.
        if mode == .quickInserts, quickScroll.contentSize.width > quickScroll.bounds.width + 1 {
            let atStart = quickScroll.contentOffset.x <= 0.5
            let atEnd = quickScroll.contentOffset.x >= quickScroll.contentSize.width - quickScroll.bounds.width - 0.5
            return velocity.x > 0 ? atStart : atEnd
        }
        return true
    }

    /// The page on show and the other one, for a drag between them.
    private var currentPage: UIView { mode == .suggestions ? suggestionsPage : quickPage }
    private var otherPage: UIView { mode == .suggestions ? quickPage : suggestionsPage }

    /// The pages follow the finger; letting go past a short distance, or with a flick, finishes
    /// the switch, otherwise they spring back.
    @objc private func panned(_ recogniser: UIPanGestureRecognizer) {
        let width = pageFrame.width
        guard width > 0 else { return }
        let translation = recogniser.translation(in: self).x
        let current = currentPage, other = otherPage
        switch recogniser.state {
        case .began, .changed:
            if dragSide == 0 || (translation != 0 && (translation < 0) != (dragSide > 0)) {
                // The other page comes in from the side the finger moves away from.
                dragSide = translation < 0 ? 1 : -1
                pageMoveGeneration += 1
                current.layer.removeAllAnimations()
                other.layer.removeAllAnimations()
                current.alpha = 1
                other.alpha = 1
                current.isHidden = false
                other.isHidden = false
            }
            let offset = animates ? translation : 0
            current.transform = CGAffineTransform(translationX: offset, y: 0)
            other.transform = CGAffineTransform(translationX: dragSide * width + offset, y: 0)
        case .ended, .cancelled, .failed:
            let velocity = recogniser.velocity(in: self).x
            let side = dragSide
            dragSide = 0
            let towardsOther = side > 0 ? -1.0 : 1.0
            pageMoveGeneration += 1
            let generation = pageMoveGeneration
            let finishes = recogniser.state == .ended
                && (translation * towardsOther > 24 || velocity * towardsOther > 300)
                && velocity * towardsOther > -200
            if finishes {
                mode = mode == .suggestions ? .quickInserts : .suggestions
                pageChevron.selected = mode == .suggestions ? 0 : 1
                guard animates else {
                    current.transform = .identity
                    other.transform = .identity
                    current.isHidden = true
                    setNeedsLayout()
                    return
                }
                slide(incoming: other, outgoing: current, distance: side * width, velocity: velocity)
            } else {
                let springVelocity = abs(translation) > 1 ? min(abs(velocity) / abs(translation), 30) : 0
                UIView.animate(withDuration: animates ? 0.2 : 0, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: springVelocity, options: [.allowUserInteraction, .beginFromCurrentState]) {
                    current.transform = .identity
                    other.transform = CGAffineTransform(translationX: side * width, y: 0)
                } completion: { _ in
                    guard self.pageMoveGeneration == generation else { return }
                    other.isHidden = true
                    other.transform = .identity
                    self.setNeedsLayout()
                }
            }
        default:
            break
        }
    }

    @objc private func chevronTapped() {
        setMode(mode == .suggestions ? .quickInserts : .suggestions, animated: true)
    }

    // MARK: Notices

    private enum Notice {
        case added(String)
        case removed(String)
        /// Adding or removing a word couldn't be saved (usually no Full Access).
        case saveFailed
        /// Added or removed until the keyboard closes; saving needs Full Access.
        case keptForNow(String, added: Bool)
        /// A first swipe up: a second one adds the word.
        case confirmAdd(String)
    }

    private func showNotice(_ notice: Notice) {
        guard let style else { return }
        let russian = language == .ruRU
        let symbolName: String
        let displayTime: Double
        switch notice {
        case .added(let word):
            noticeLabel.text = "\(russian ? "Добавлено" : "Added") \(word)"
            symbolName = "plus.circle.fill"
            displayTime = 1.2
        case .removed(let word):
            noticeLabel.text = "\(russian ? "Удалено" : "Removed") \(word)"
            symbolName = "minus.circle.fill"
            displayTime = 1.2
        case .saveFailed:
            noticeLabel.text = russian
                ? "Не удалось сохранить слово"
                : "Couldn't save that word"
            symbolName = "exclamationmark.circle.fill"
            displayTime = 2.4
        case .keptForNow(let word, let added):
            if russian {
                noticeLabel.text = "\(added ? "Добавлено" : "Удалено") \(word) до закрытия · для сохранения нужен полный доступ"
            } else {
                noticeLabel.text = "\(added ? "Added" : "Removed") \(word) for now · Full Access keeps it"
            }
            symbolName = added ? "plus.circle" : "minus.circle"
            displayTime = 2.4
        case .confirmAdd(let word):
            noticeLabel.text = russian
                ? "Смахните вверх ещё раз, чтобы добавить «\(word)»"
                : "Swipe up again to add \u{201C}\(word)\u{201D}"
            symbolName = "arrow.up.circle"
            // Shown for as long as the second swipe up is waited for.
            displayTime = TypingEngine.addConfirmationInterval
        }
        noticeLabel.font = style.font(.regular, 15)
        noticeLabel.textColor = style.text
        noticeLabel.adjustsFontSizeToFitWidth = true
        noticeLabel.minimumScaleFactor = 0.75
        let configuration = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        noticeIcon.image = UIImage(systemName: symbolName, withConfiguration: configuration)
        noticeIcon.tintColor = style.accent
        noticeView.backgroundColor = style.board
        setMode(.suggestions, animated: false)
        layoutNotice()

        noticeGeneration += 1
        let generation = noticeGeneration
        let duration = animates ? 0.15 : 0
        UIView.animate(withDuration: duration) {
            self.noticeView.alpha = 1
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(displayTime))
            guard let self, self.noticeGeneration == generation else { return }
            UIView.animate(withDuration: duration) {
                self.noticeView.alpha = 0
            }
        }
    }

    private func layoutNotice() {
        let height = topRowHeight
        let labelSize = noticeLabel.sizeThatFits(CGSize(width: bounds.width - 60, height: height))
        let total = 20 + 6 + min(labelSize.width, bounds.width - 60)
        let x = (bounds.width - total) / 2
        noticeIcon.frame = CGRect(x: x, y: 0, width: 20, height: height)
        noticeLabel.frame = CGRect(x: x + 26, y: 0, width: total - 26, height: height)
    }

    // MARK: Emoji search

    /// Shows the emoji search query and its results in place of the suggestions. Nil ends it.
    func setSearch(query: String?, results: [String]) {
        isSearching = query != nil
        searchView.isHidden = !isSearching
        suggestionsPage.alpha = isSearching ? 0 : 1
        quickPage.alpha = isSearching ? 0 : 1
        pageChevron.isHidden = isSearching
        guard let query else {
            searchCaret.layer.removeAllAnimations()
            return
        }
        setMode(.suggestions, animated: false)
        if query.isEmpty {
            searchLabel.text = language == .ruRU ? "Поиск эмодзи" : "Search emoji"
            searchLabel.alpha = 0.5
        } else {
            searchLabel.text = query
            searchLabel.alpha = 1
        }
        if results != self.results || resultButtons.isEmpty != (results.isEmpty && query.isEmpty) {
            self.results = results
            rebuildResults(emptyQuery: query.isEmpty)
            resultsView.setContentOffset(.zero, animated: false)
        }
        styleSearch()
        layoutSearch()
        searchCaret.layer.removeAllAnimations()
        if animates {
            let blink = CABasicAnimation(keyPath: "opacity")
            blink.fromValue = 1
            blink.toValue = 0
            blink.duration = 0.5
            blink.autoreverses = true
            blink.repeatCount = .infinity
            blink.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            searchCaret.layer.add(blink, forKey: "blink")
        }
    }

    private func rebuildResults(emptyQuery: Bool) {
        resultButtons.forEach { $0.removeFromSuperview() }
        resultButtons = results.map { emoji in
            let button = UIButton(type: .custom)
            button.setTitle(emoji, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 28)
            button.accessibilityLabel = emoji
            button.addAction(UIAction { [weak self] _ in self?.onSelectEmoji?(emoji) }, for: .touchUpInside)
            resultsView.addSubview(button)
            return button
        }
        if results.isEmpty && !emptyQuery {
            let label = UIButton(type: .custom)
            label.isUserInteractionEnabled = false
            label.setTitle(language == .ruRU ? "Ничего не найдено" : "No matches", for: .normal)
            resultButtons = [label]
            resultsView.addSubview(label)
        }
    }

    private func styleSearch() {
        guard let style else { return }
        searchPill.backgroundColor = style.functionKey
        searchLabel.font = style.font(.regular, 16)
        searchLabel.textColor = style.text
        searchCaret.backgroundColor = style.accent
        let configuration = UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        searchIcon.image = UIImage(systemName: "magnifyingglass", withConfiguration: configuration)
        searchIcon.tintColor = style.text.withAlphaComponent(0.6)
        for button in resultButtons where !button.isUserInteractionEnabled {
            button.titleLabel?.font = style.font(.regular, 15)
            button.setTitleColor(style.text.withAlphaComponent(0.5), for: .normal)
        }
    }

    private func layoutSearch() {
        guard isSearching else { return }
        let height = topRowHeight
        let pillHeight = min(32, height - 8)
        let textWidth = min(ceil(searchLabel.sizeThatFits(CGSize(width: .greatestFiniteMagnitude, height: pillHeight)).width), bounds.width * 0.4)
        let pillWidth = 28 + textWidth + 14
        searchPill.frame = CGRect(x: Self.horizontalInset, y: (height - pillHeight) / 2, width: pillWidth, height: pillHeight)
        searchIcon.frame = CGRect(x: 4, y: 0, width: 24, height: pillHeight)
        searchLabel.frame = CGRect(x: 28, y: 0, width: textWidth, height: pillHeight)
        let caretX = searchLabel.alpha < 1 ? 28 : 28 + textWidth + 1
        searchCaret.frame = CGRect(x: caretX, y: 6, width: 2, height: max(0, pillHeight - 12))

        let resultsX = searchPill.frame.maxX + 4
        resultsView.frame = CGRect(x: resultsX, y: 0, width: bounds.width - resultsX, height: height)
        var x: CGFloat = 0
        for button in resultButtons {
            let width: CGFloat = button.isUserInteractionEnabled ? 44 : ceil(button.intrinsicContentSize.width) + 16
            button.frame = CGRect(x: x, y: 0, width: width, height: height)
            x += width
        }
        resultsView.contentSize = CGSize(width: x, height: height)
    }
}

/// One quick insert in the strip: its label, then a faint one-line preview of the text.
final class QuickInsertButton: UIControl {
    private let titleLabel = UILabel()
    private let previewLabel = UILabel()
    private let normalColour: UIColor
    private let pressedColour: UIColor
    let naturalWidth: CGFloat

    init(item: QuickInsert, style: KeyboardStyle) {
        normalColour = style.functionKey
        pressedColour = style.functionKeyPressed
        titleLabel.text = item.label
        titleLabel.font = style.font(.medium, 15)
        titleLabel.textColor = style.text
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        previewLabel.text = item.text.replacingOccurrences(of: "\n", with: " ")
        previewLabel.font = style.font(.regular, 13)
        previewLabel.textColor = style.text.withAlphaComponent(0.55)
        previewLabel.lineBreakMode = .byTruncatingTail
        let titleWidth = ceil(titleLabel.intrinsicContentSize.width)
        let previewWidth = ceil(previewLabel.intrinsicContentSize.width)
        naturalWidth = 12 + titleWidth + 7 + previewWidth + 14
        super.init(frame: .zero)
        backgroundColor = normalColour
        layer.cornerCurve = .continuous
        titleLabel.isUserInteractionEnabled = false
        previewLabel.isUserInteractionEnabled = false
        addSubview(titleLabel)
        addSubview(previewLabel)
        isAccessibilityElement = true
        accessibilityLabel = item.label
        accessibilityValue = item.text
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isHighlighted: Bool {
        didSet { backgroundColor = isHighlighted ? pressedColour : normalColour }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        let titleWidth = min(ceil(titleLabel.intrinsicContentSize.width), bounds.width - 24)
        titleLabel.frame = CGRect(x: 12, y: 0, width: titleWidth, height: bounds.height)
        let previewX = titleLabel.frame.maxX + 7
        previewLabel.frame = CGRect(x: previewX, y: 0, width: max(0, bounds.width - previewX - 12), height: bounds.height)
        previewLabel.isHidden = previewLabel.frame.width < 16
    }
}

/// A small chevron at the strip's edge pointing to the other page: right (quick inserts) on the
/// suggestions page, left (back to suggestions) on the quick inserts page. Tapping it switches.
final class PageChevronView: UIView {
    /// 0 is the suggestions page, 1 the quick inserts page.
    var selected = 0 { didSet { if selected != oldValue { setNeedsDisplay() } } }
    var colour: UIColor = .label { didSet { setNeedsDisplay() } }
    /// Where the chevron is centred on the suggestions page, in this view's coordinates (the
    /// strip's row divider, so the line leads into it). Nil, and always on the quick inserts
    /// page, centres it in the view.
    var centreY: CGFloat? { didSet { if centreY != oldValue { setNeedsDisplay() } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = Self.label(for: language)
    }

    /// The language of the spoken label.
    var language: KeyboardLanguage = .enNZ {
        didSet { accessibilityLabel = Self.label(for: language) }
    }

    private static func label(for language: KeyboardLanguage) -> String {
        language == .ruRU
            ? "Переключить подсказки и быстрые вставки"
            : "Switch between suggestions and quick inserts"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func draw(_ rect: CGRect) {
        let halfHeight: CGFloat = 4.5
        let depth: CGFloat = 4
        let midX = bounds.midX
        let midY = (selected == 0 ? centreY : nil) ?? bounds.midY
        // Pointing right on the suggestions page, left on the quick inserts page.
        let direction: CGFloat = selected == 0 ? 1 : -1
        let path = UIBezierPath()
        path.move(to: CGPoint(x: midX - direction * depth / 2, y: midY - halfHeight))
        path.addLine(to: CGPoint(x: midX + direction * depth / 2, y: midY))
        path.addLine(to: CGPoint(x: midX - direction * depth / 2, y: midY + halfHeight))
        path.lineWidth = 1.5
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        colour.withAlphaComponent(0.45).setStroke()
        path.stroke()
    }
}

/// One prediction in the strip's top row. The best prediction is a little bolder.
final class PredictionSlot: UIControl {
    private let label = UILabel()
    private let highlight = UIView()
    private var pressedColour: UIColor = .clear
    private(set) var isEmpty = true

    override init(frame: CGRect) {
        super.init(frame: frame)
        highlight.isUserInteractionEnabled = false
        highlight.layer.cornerCurve = .continuous
        highlight.alpha = 0
        addSubview(highlight)
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        label.isUserInteractionEnabled = false
        addSubview(label)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(_ word: String?, style: KeyboardStyle, isBest: Bool) {
        label.text = word
        label.font = style.font(isBest ? .semiBold : .regular, 18)
        label.textColor = style.text
        pressedColour = style.functionKeyPressed
        highlight.backgroundColor = pressedColour
        isEmpty = word == nil
        isEnabled = word != nil
        accessibilityLabel = word
        isAccessibilityElement = word != nil
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            UIView.animate(withDuration: isHighlighted ? 0.05 : 0.18, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.highlight.alpha = self.isHighlighted ? 1 : 0
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds.insetBy(dx: 6, dy: 0)
        let height = min(34, bounds.height - 6)
        highlight.frame = CGRect(x: 3, y: (bounds.height - height) / 2, width: bounds.width - 6, height: height)
        highlight.layer.cornerRadius = 9
    }
}

/// A word in the corrections row. Touches don't reach it, but VoiceOver can activate it.
final class CorrectionLabel: UILabel {
    /// Chooses this word; returns false if there is nothing to choose.
    var onActivate: (() -> Bool)?

    override func accessibilityActivate() -> Bool {
        onActivate?() ?? false
    }
}
