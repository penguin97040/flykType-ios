import KeyboardCore
import UIKit

@MainActor
protocol EmojiPanelViewDelegate: AnyObject {
    func emojiPanel(_ panel: EmojiPanelView, chose emoji: String)
    func emojiPanelBackspace(_ panel: EmojiPanelView)
    func emojiPanelShowLetters(_ panel: EmojiPanelView)
    func emojiPanelBeginSearch(_ panel: EmojiPanelView)
}

/// The emoji panel that replaces the keys: a search field, a sideways-scrolling grid (recents,
/// then each group) and a bar of group buttons with a letters key and backspace.
final class EmojiPanelView: UIView, UICollectionViewDataSource, UICollectionViewDelegate, UICollectionViewDelegateFlowLayout {
    weak var delegate: EmojiPanelViewDelegate?
    /// Where the skin-tone picker is drawn.
    weak var overlay: UIView?

    private let searchButton = UIButton(type: .custom)
    private let searchIcon = UIImageView()
    private let searchText = UILabel()
    private let flowLayout = UICollectionViewFlowLayout()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: flowLayout)
    private let loadingIndicator = UIActivityIndicatorView(style: .medium)
    private let bottomBar = UIView()
    private let lettersButton = UIButton(type: .custom)
    private let backspaceButton = RepeatingButton()
    private var groupButtons: [UIButton] = []
    private lazy var tonePicker = AlternatesBubbleView()
    private var toneEmojiIndex: IndexPath?

    private var sections: [EmojiSection] = []
    private var style: KeyboardStyle?
    private var language: KeyboardLanguage = .enNZ
    private var currentSection = 0

    static let searchBarHeight: CGFloat = 40
    static let bottomBarHeight: CGFloat = 42

    override init(frame: CGRect) {
        super.init(frame: frame)
        searchButton.layer.cornerRadius = 8
        searchButton.layer.cornerCurve = .continuous
        searchIcon.contentMode = .center
        searchIcon.isUserInteractionEnabled = false
        searchText.isUserInteractionEnabled = false
        searchButton.addSubview(searchIcon)
        searchButton.addSubview(searchText)
        searchButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.delegate?.emojiPanelBeginSearch(self)
        }, for: .touchUpInside)
        addSubview(searchButton)

        flowLayout.scrollDirection = .horizontal
        flowLayout.minimumLineSpacing = 0
        flowLayout.minimumInteritemSpacing = 0
        collectionView.backgroundColor = .clear
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(EmojiCell.self, forCellWithReuseIdentifier: EmojiCell.reuseID)
        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(longPressed(_:)))
        longPress.minimumPressDuration = 0.35
        collectionView.addGestureRecognizer(longPress)
        addSubview(collectionView)
        addSubview(loadingIndicator)

        addSubview(bottomBar)
        lettersButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.delegate?.emojiPanelShowLetters(self)
        }, for: .touchUpInside)
        bottomBar.addSubview(lettersButton)
        backspaceButton.onRepeat = { [weak self] in
            guard let self else { return }
            self.delegate?.emojiPanelBackspace(self)
        }
        bottomBar.addSubview(backspaceButton)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Content

    func apply(style: KeyboardStyle, language: KeyboardLanguage) {
        self.style = style
        self.language = language
        searchButton.backgroundColor = style.functionKey
        let small = UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        searchIcon.image = UIImage(systemName: "magnifyingglass", withConfiguration: small)
        searchIcon.tintColor = style.text.withAlphaComponent(0.6)
        searchText.text = language == .ruRU ? "Поиск эмодзи" : "Search emoji"
        searchText.font = style.font(.regular, 15)
        searchText.textColor = style.text.withAlphaComponent(0.55)
        searchButton.accessibilityLabel = searchText.text

        lettersButton.setTitle(language == .ruRU ? "АБВ" : "ABC", for: .normal)
        lettersButton.titleLabel?.font = style.font(.medium, 15)
        lettersButton.setTitleColor(style.text, for: .normal)
        lettersButton.backgroundColor = style.functionKey
        lettersButton.layer.cornerRadius = KeyboardMetrics.keyCornerRadius
        lettersButton.layer.cornerCurve = .continuous
        let symbol = UIImage.SymbolConfiguration(pointSize: 17, weight: .regular)
        backspaceButton.setImage(UIImage(systemName: "delete.left", withConfiguration: symbol), for: .normal)
        backspaceButton.tintColor = style.text
        backspaceButton.backgroundColor = style.functionKey
        backspaceButton.layer.cornerRadius = KeyboardMetrics.keyCornerRadius
        backspaceButton.layer.cornerCurve = .continuous
        backspaceButton.accessibilityLabel = language == .ruRU ? "Удалить" : "Delete"
        loadingIndicator.color = style.text
        colourGroupButtons()
        collectionView.reloadData()
    }

    /// Reloads recents and the groups. Call when the panel opens.
    func reload(recents: [String]) {
        let library = EmojiLibrary.shared
        guard library.isLoaded else {
            loadingIndicator.startAnimating()
            library.load { [weak self] in
                self?.loadingIndicator.stopAnimating()
                self?.reload(recents: recents)
            }
            return
        }
        let recentEmojis = recents.filter { library.isShown($0) }.map { library.emoji(for: $0) ?? Emoji(character: $0) }
        let recentSection = EmojiSection(id: "recents", symbolName: "clock", emojis: recentEmojis)
        let showRecents = !recentEmojis.isEmpty
        sections = (showRecents ? [recentSection] : []) + library.sections
        rebuildGroupButtons(hasRecents: showRecents)
        collectionView.reloadData()
        collectionView.layoutIfNeeded()
        collectionView.setContentOffset(.zero, animated: false)
        currentSection = 0
        colourGroupButtons()
    }

    private func rebuildGroupButtons(hasRecents: Bool) {
        groupButtons.forEach { $0.removeFromSuperview() }
        let configuration = UIImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        groupButtons = sections.enumerated().map { index, section in
            let button = UIButton(type: .custom)
            button.setImage(UIImage(systemName: section.symbolName, withConfiguration: configuration), for: .normal)
            button.accessibilityLabel = section.id == "recents"
                ? (language == .ruRU ? "Недавние" : "Recent")
                : EmojiLibrary.shared.catalogue?.groups.first { $0.id == section.id }?.name(for: language)
            button.addAction(UIAction { [weak self] _ in self?.jump(to: index) }, for: .touchUpInside)
            bottomBar.addSubview(button)
            return button
        }
        setNeedsLayout()
    }

    private func colourGroupButtons() {
        guard let style else { return }
        for (index, button) in groupButtons.enumerated() {
            button.tintColor = index == currentSection ? style.accent : style.text.withAlphaComponent(0.5)
        }
    }

    private func jump(to section: Int) {
        guard sections.indices.contains(section), !sections[section].emojis.isEmpty else { return }
        let attributes = collectionView.layoutAttributesForItem(at: IndexPath(item: 0, section: section))
        let x = min(max(0, (attributes?.frame.minX ?? 0) - flowLayout.sectionInset.left),
                    max(0, collectionView.contentSize.width - collectionView.bounds.width))
        collectionView.setContentOffset(CGPoint(x: x, y: 0), animated: false)
        currentSection = section
        colourGroupButtons()
    }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        let inset: CGFloat = 6
        searchButton.frame = CGRect(x: inset, y: 6, width: bounds.width - inset * 2, height: Self.searchBarHeight - 8)
        searchIcon.frame = CGRect(x: 6, y: 0, width: 24, height: searchButton.bounds.height)
        searchText.frame = CGRect(x: 32, y: 0, width: searchButton.bounds.width - 40, height: searchButton.bounds.height)

        let gridTop = Self.searchBarHeight
        let gridHeight = bounds.height - gridTop - Self.bottomBarHeight
        collectionView.frame = CGRect(x: 0, y: gridTop, width: bounds.width, height: max(0, gridHeight))
        loadingIndicator.center = collectionView.center
        let rows = max(3, Int(gridHeight / 44))
        let cell = floor(gridHeight / CGFloat(rows))
        if flowLayout.itemSize.height != cell {
            flowLayout.itemSize = CGSize(width: cell + 2, height: cell)
            flowLayout.sectionInset = UIEdgeInsets(top: 0, left: 4, bottom: gridHeight - cell * CGFloat(rows), right: 8)
            flowLayout.invalidateLayout()
        }

        bottomBar.frame = CGRect(x: 0, y: bounds.height - Self.bottomBarHeight, width: bounds.width, height: Self.bottomBarHeight)
        let keyHeight = Self.bottomBarHeight - 8
        let sideWidth: CGFloat = 50
        lettersButton.frame = CGRect(x: inset, y: 2, width: sideWidth, height: keyHeight)
        backspaceButton.frame = CGRect(x: bounds.width - inset - sideWidth, y: 2, width: sideWidth, height: keyHeight)
        let groupsX = lettersButton.frame.maxX + 4
        let groupsWidth = backspaceButton.frame.minX - 4 - groupsX
        let each = groupButtons.isEmpty ? 0 : groupsWidth / CGFloat(groupButtons.count)
        for (index, button) in groupButtons.enumerated() {
            button.frame = CGRect(x: groupsX + CGFloat(index) * each, y: 2, width: each, height: keyHeight)
        }
    }

    // MARK: Collection view

    func numberOfSections(in collectionView: UICollectionView) -> Int { sections.count }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].emojis.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: EmojiCell.reuseID, for: indexPath) as! EmojiCell
        let emoji = sections[indexPath.section].emojis[indexPath.item]
        cell.configure(emoji.character, size: min(32, flowLayout.itemSize.height * 0.68), highlight: style?.functionKey ?? .gray)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        delegate?.emojiPanel(self, chose: sections[indexPath.section].emojis[indexPath.item].character)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let probe = CGPoint(x: scrollView.contentOffset.x + 20, y: flowLayout.itemSize.height / 2)
        guard let indexPath = collectionView.indexPathForItem(at: probe) ?? collectionView.indexPathsForVisibleItems.min(),
              indexPath.section != currentSection else { return }
        currentSection = indexPath.section
        colourGroupButtons()
    }

    // MARK: Skin tones

    @objc private func longPressed(_ recogniser: UILongPressGestureRecognizer) {
        guard let overlay, let style else { return }
        switch recogniser.state {
        case .began:
            let point = recogniser.location(in: collectionView)
            guard let indexPath = collectionView.indexPathForItem(at: point),
                  let cell = collectionView.cellForItem(at: indexPath) else { return }
            let emoji = sections[indexPath.section].emojis[indexPath.item]
            let base = EmojiLibrary.shared.emoji(for: emoji.character) ?? emoji
            let variants = EmojiLibrary.shared.toneVariants(of: base)
            guard variants.count > 1 else { return }
            toneEmojiIndex = indexPath
            if tonePicker.superview !== overlay { overlay.addSubview(tonePicker) }
            tonePicker.show(variants, above: cell.convert(cell.bounds, to: overlay), within: overlay.bounds, style: style)
        case .changed:
            guard toneEmojiIndex != nil else { return }
            tonePicker.track(x: recogniser.location(in: overlay).x)
        case .ended:
            guard toneEmojiIndex != nil else { return }
            tonePicker.isHidden = true
            toneEmojiIndex = nil
            if let choice = tonePicker.selectedAlternate {
                delegate?.emojiPanel(self, chose: choice)
            }
        default:
            tonePicker.isHidden = true
            toneEmojiIndex = nil
        }
    }
}

/// One emoji in the grid.
final class EmojiCell: UICollectionViewCell {
    static let reuseID = "EmojiCell"
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.textAlignment = .center
        contentView.addSubview(label)
        selectedBackgroundView = UIView()
        selectedBackgroundView?.layer.cornerRadius = 8
        selectedBackgroundView?.layer.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = contentView.bounds
        selectedBackgroundView?.frame = bounds.insetBy(dx: 2, dy: 2)
    }

    func configure(_ emoji: String, size: CGFloat, highlight: UIColor) {
        label.text = emoji
        if label.font.pointSize != size { label.font = .systemFont(ofSize: size) }
        selectedBackgroundView?.backgroundColor = highlight
        accessibilityLabel = emoji
    }
}

/// A button that fires once when pressed and then repeats while held (for backspace).
final class RepeatingButton: UIButton {
    var onRepeat: (() -> Void)?
    private var repeating: Task<Void, Never>?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        onRepeat?()
        repeating?.cancel()
        repeating = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(KeyAreaView.backspaceRepeatDelay))
            while !Task.isCancelled {
                do {
                    // Hold the button only while firing, not while sleeping.
                    guard let self else { return }
                    self.onRepeat?()
                }
                try? await Task.sleep(for: .seconds(KeyAreaView.backspaceRepeatInterval))
            }
        }
    }

    isolated deinit {
        repeating?.cancel()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        stop()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        stop()
    }

    private func stop() {
        repeating?.cancel()
        repeating = nil
    }
}
