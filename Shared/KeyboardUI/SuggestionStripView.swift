import KeyboardCore
import UIKit

/// The row above the keys. It has two pages, switched by a sideways swipe on the strip:
///
/// - **Suggestions:** words left to right with the letters as typed first, centred as a group
///   when they fit. The selected one sits in an accent capsule; when the words don't fit, the
///   row scrolls with the capsule so the selection stays at the strip's centre, like words
///   rolling past a fixed point.
/// - **Quick inserts:** the user's saved snippets (email, phone number and so on).
///
/// It also shows brief "added"/"removed" confirmations, and the query and results while
/// searching emojis.
final class SuggestionStripView: UIView, UIGestureRecognizerDelegate {
    enum Mode { case suggestions, quickInserts }

    var onSelectSuggestion: ((Int) -> Void)?
    var onSelectEmoji: ((String) -> Void)?
    var onQuickInsert: ((QuickInsert) -> Void)?
    var animates = true
    private(set) var mode: Mode = .suggestions

    private let suggestionsPage = UIView()
    private let scrollView = UIScrollView()
    private let capsule = UIView()
    private var labels: [UILabel] = []
    private var suggestions: [String] = []
    private var selectedIndex: Int?
    private var style: KeyboardStyle?
    private var language: KeyboardLanguage = .enNZ

    private let quickPage = UIView()
    private let quickScroll = UIScrollView()
    private let quickEmptyLabel = UILabel()
    private var quickInserts: [QuickInsert] = []
    private var quickButtons: [QuickInsertButton] = []
    private let pageDots = PageDotsView()
    private lazy var modePan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))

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
    static let itemPadding: CGFloat = 14
    static let itemSpacing: CGFloat = 2
    /// Room kept at the right edge for the page dots.
    static let dotsWidth: CGFloat = 14

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true

        // Suggestions only scroll to follow the selection; a finger drag switches pages instead.
        scrollView.isScrollEnabled = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.addSubview(capsule)
        capsule.layer.cornerCurve = .continuous
        suggestionsPage.addSubview(scrollView)
        addSubview(suggestionsPage)
        scrollView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))

        quickScroll.showsHorizontalScrollIndicator = false
        quickScroll.delaysContentTouches = false
        quickScroll.alwaysBounceHorizontal = false
        quickPage.addSubview(quickScroll)
        quickEmptyLabel.textAlignment = .center
        quickEmptyLabel.adjustsFontSizeToFitWidth = true
        quickEmptyLabel.minimumScaleFactor = 0.7
        quickPage.addSubview(quickEmptyLabel)
        quickPage.isHidden = true
        addSubview(quickPage)

        pageDots.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(dotsTapped)))
        addSubview(pageDots)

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
        resultsView.delaysContentTouches = false
        searchView.addSubview(resultsView)
        addSubview(searchView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var pageFrame: CGRect {
        CGRect(x: 0, y: 0, width: max(0, bounds.width - Self.dotsWidth), height: bounds.height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let page = pageFrame
        if suggestionsPage.transform == .identity { suggestionsPage.frame = page }
        if quickPage.transform == .identity { quickPage.frame = page }
        scrollView.frame = suggestionsPage.bounds
        quickScroll.frame = quickPage.bounds
        // Inset by the dots' width on both sides, so the message is centred on the strip.
        quickEmptyLabel.frame = quickPage.bounds.inset(by: UIEdgeInsets(top: 0, left: Self.dotsWidth + 6, bottom: 0, right: 6))
        pageDots.frame = CGRect(x: page.maxX, y: 0, width: Self.dotsWidth, height: bounds.height)
        noticeView.frame = bounds
        searchView.frame = bounds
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
        capsule.backgroundColor = style.accent
        pageDots.colour = style.text
        pageDots.language = state.language
        let sameWords = state.suggestions == suggestions && !styleChanged
        suggestions = state.suggestions
        let oldSelection = selectedIndex
        selectedIndex = state.selectedIndex

        if !sameWords {
            rebuildLabels()
            layoutItems()
            moveSelection(animated: false)
        } else if oldSelection != selectedIndex {
            moveSelection(animated: animates && oldSelection != nil && selectedIndex != nil)
        }
        colourLabels()
        if styleChanged || languageChanged { rebuildQuickInserts() }

        switch state.notice {
        case .wordAdded(let word): showNotice(.added(word))
        case .wordRemoved(let word): showNotice(.removed(word))
        case .wordSaveFailed: showNotice(.saveFailed)
        case .wordKeptForNow(let word, let added): showNotice(.keptForNow(word, added: added))
        default: break
        }
        if isSearching { styleSearch() }
    }

    private func rebuildLabels() {
        guard let style else { return }
        while labels.count < suggestions.count {
            let label = UILabel()
            label.textAlignment = .center
            scrollView.addSubview(label)
            labels.append(label)
        }
        for (index, label) in labels.enumerated() {
            if index < suggestions.count {
                label.isHidden = false
                label.text = suggestions[index]
                label.font = style.font(.regular, 17)
                label.accessibilityTraits = .button
            } else {
                label.isHidden = true
                label.text = nil
            }
        }
    }

    private func colourLabels() {
        guard let style else { return }
        for (index, label) in labels.enumerated() where index < suggestions.count {
            label.textColor = index == selectedIndex ? style.onAccent : style.text
        }
    }

    /// The strip's centre, in the scroll view's frame coordinates. The page stops short of the
    /// dots on the right, so this is right of the page's own centre.
    private var centreX: CGFloat { bounds.width / 2 }

    /// Lays the words out in a row. When the whole row fits, it doesn't scroll and is centred on
    /// the strip, or as near as it can be without reaching the dots; otherwise it starts at the
    /// left and scrolls to follow the selection.
    private func layoutItems() {
        let height = bounds.height
        var widths: [CGFloat] = []
        for (index, label) in labels.enumerated() where index < suggestions.count {
            let width = ceil(label.sizeThatFits(CGSize(width: .greatestFiniteMagnitude, height: height)).width) + Self.itemPadding * 2
            widths.append(max(width, 40))
        }
        let rowWidth = widths.reduce(0, +) + Self.itemSpacing * CGFloat(max(0, widths.count - 1))
        let pageWidth = scrollView.bounds.width
        let fits = rowWidth <= pageWidth - 2 * Self.horizontalInset
        var x = Self.horizontalInset
        if fits {
            let centred = centreX - rowWidth / 2
            x = min(max(Self.horizontalInset, centred), pageWidth - Self.horizontalInset - rowWidth).rounded()
        }
        for (label, width) in zip(labels, widths) {
            label.frame = CGRect(x: x, y: 0, width: width, height: height)
            x += width + Self.itemSpacing
        }
        let contentWidth = fits ? scrollView.bounds.width : rowWidth + Self.horizontalInset * 2
        scrollView.contentSize = CGSize(width: max(contentWidth, scrollView.bounds.width), height: height)
    }

    private func capsuleFrame() -> CGRect? {
        guard let selectedIndex, labels.indices.contains(selectedIndex), selectedIndex < suggestions.count else { return nil }
        let height = min(32, bounds.height - 8)
        let label = labels[selectedIndex].frame
        return CGRect(x: label.minX, y: (bounds.height - height) / 2, width: label.width, height: height)
    }

    /// The scroll offset that puts the selected word at the strip's centre, clamped so the row
    /// never scrolls past either end. Zero when the row fits without scrolling.
    private func targetOffset(for capsule: CGRect?) -> CGFloat {
        let maxOffset = max(0, scrollView.contentSize.width - scrollView.bounds.width)
        guard let capsule, maxOffset > 0 else { return 0 }
        return min(max(0, (capsule.midX - centreX).rounded()), maxOffset)
    }

    /// Moves the capsule to the selected word and scrolls (in code only) to keep it centred.
    /// Both move with the same spring, so the words appear to roll through the centre.
    private func moveSelection(animated: Bool) {
        let target = capsuleFrame()
        let offset = CGPoint(x: targetOffset(for: target), y: 0)
        let apply = {
            if let target { self.capsule.frame = target }
            self.scrollView.contentOffset = offset
        }
        if let target { capsule.layer.cornerRadius = target.height / 2 }
        if animated && target != nil && !capsule.isHidden {
            UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.84, initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState], animations: apply)
        } else {
            capsule.layer.removeAllAnimations()
            scrollView.layer.removeAllAnimations()
            apply()
        }
        capsule.isHidden = target == nil
    }

    @objc private func tapped(_ recogniser: UITapGestureRecognizer) {
        let point = recogniser.location(in: scrollView)
        guard let index = labels.indices.first(where: { $0 < suggestions.count && labels[$0].frame.contains(point) }) else { return }
        onSelectSuggestion?(index)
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
        let height = bounds.height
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
        // Centred on the strip when they all fit clear of the dots; otherwise from the left.
        let rowWidth = widths.map { min($0, available) }.reduce(0, +) + spacing * CGFloat(quickButtons.count - 1)
        let fits = rowWidth <= bounds.width - 2 * (Self.dotsWidth + Self.horizontalInset)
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
        pageDots.selected = newMode == .suggestions ? 0 : 1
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
        incoming.alpha = 0
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            incoming.transform = .identity
            incoming.alpha = 1
            outgoing.transform = CGAffineTransform(translationX: -distance * 0.35, y: 0)
            outgoing.alpha = 0
        } completion: { _ in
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

    @objc private func panned(_ recogniser: UIPanGestureRecognizer) {
        guard recogniser.state == .ended else { return }
        let translation = recogniser.translation(in: self)
        let velocity = recogniser.velocity(in: self)
        guard abs(translation.x) > 24 || abs(velocity.x) > 300 else { return }
        let fingerMovedLeft = translation.x < 0
        setMode(mode == .suggestions ? .quickInserts : .suggestions, animated: true, slidingLeft: fingerMovedLeft)
    }

    @objc private func dotsTapped() {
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
        let labelSize = noticeLabel.sizeThatFits(CGSize(width: bounds.width - 60, height: bounds.height))
        let total = 20 + 6 + min(labelSize.width, bounds.width - 60)
        let x = (bounds.width - total) / 2
        noticeIcon.frame = CGRect(x: x, y: 0, width: 20, height: bounds.height)
        noticeLabel.frame = CGRect(x: x + 26, y: 0, width: total - 26, height: bounds.height)
    }

    // MARK: Emoji search

    /// Shows the emoji search query and its results in place of the suggestions. Nil ends it.
    func setSearch(query: String?, results: [String]) {
        isSearching = query != nil
        searchView.isHidden = !isSearching
        suggestionsPage.alpha = isSearching ? 0 : 1
        quickPage.alpha = isSearching ? 0 : 1
        pageDots.isHidden = isSearching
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
        let height = bounds.height
        let pillHeight = min(32, height - 8)
        let textWidth = min(ceil(searchLabel.sizeThatFits(CGSize(width: .greatestFiniteMagnitude, height: pillHeight)).width), bounds.width * 0.4)
        let pillWidth = 28 + textWidth + 14
        searchPill.frame = CGRect(x: Self.horizontalInset, y: (height - pillHeight) / 2, width: pillWidth, height: pillHeight)
        searchIcon.frame = CGRect(x: 4, y: 0, width: 24, height: pillHeight)
        searchLabel.frame = CGRect(x: 28, y: 0, width: textWidth, height: pillHeight)
        let caretX = searchLabel.alpha < 1 ? 28 : 28 + textWidth + 1
        searchCaret.frame = CGRect(x: caretX, y: 8, width: 2, height: pillHeight - 16)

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

/// Two small dots at the strip's edge, one filled, showing which page is showing.
final class PageDotsView: UIView {
    var selected = 0 { didSet { setNeedsDisplay() } }
    var colour: UIColor = .label { didSet { setNeedsDisplay() } }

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
        let size: CGFloat = 4.5
        let gap: CGFloat = 4
        let x = bounds.midX - size / 2 - 2
        let top = bounds.midY - size - gap / 2
        for index in 0..<2 {
            let dot = CGRect(x: x, y: top + CGFloat(index) * (size + gap), width: size, height: size)
            let path = UIBezierPath(ovalIn: dot)
            if index == selected {
                colour.withAlphaComponent(0.6).setFill()
                path.fill()
            } else {
                colour.withAlphaComponent(0.3).setStroke()
                path.lineWidth = 1
                UIBezierPath(ovalIn: dot.insetBy(dx: 0.5, dy: 0.5)).stroke()
            }
        }
    }
}
