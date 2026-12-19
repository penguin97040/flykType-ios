import KeyboardCore
import UIKit

/// What the keyboard needs from whoever shows it: the extension's input view controller, or the
/// app's playground.
@MainActor
protocol KeyboardHost: AnyObject {
    /// iOS wants the keyboard to draw its own globe key.
    var needsInputModeSwitchKey: Bool { get }
    /// Full Access is on (haptics and sounds are only used then, in the extension).
    var hasFullAccess: Bool { get }
    /// The host asks for a dark keyboard (for the "system" appearance setting).
    var hostPrefersDarkKeyboard: Bool { get }
    /// The globe key was touched.
    func handleInputModeList(from view: UIView, with event: UIEvent)
}

extension Notification.Name {
    /// Posted on the main queue when the shared settings change in any process.
    static let flykSettingsChanged = Notification.Name("app.flyktype.settingsChanged.local")
    /// Posted on the main queue when the app changes words or recent emojis.
    static let flykWordsChanged = Notification.Name("app.flyktype.wordsChanged.local")
}

/// Owns the typing engine, the text document and the keyboard view, and connects them. The
/// extension and the in-app playground both use one of these.
@MainActor
final class KeyboardController {
    let inputView = KeyboardInputView()
    let engine: TypingEngine
    let settingsStore: SettingsStore
    private(set) var settings: KeyboardSettings
    private let document: any TextDocument
    private weak var host: KeyboardHost?
    private let recents: RecentEmojiStore

    private var root: KeyboardRootView { inputView.root }
    private var style: KeyboardStyle
    private var layoutKey: LayoutKey?
    /// Nil when not searching emojis; otherwise the query typed so far.
    private var searchQuery: String?
    private var isRepeatingWordDelete = false
    /// The tap being typed was already felt and heard when the finger touched down.
    private var gaveFeedbackOnTouch = false
    /// What the appearance was last worked out for.
    private var environmentKey: EnvironmentKey?

    /// What can change the keyboard's look from outside the settings.
    private struct EnvironmentKey: Equatable {
        var isDark: Bool
        var isLandscape: Bool
        var reducesMotion: Bool
        var allowsHaptics: Bool
        var screenHeight: CGFloat?
    }
    /// Quick inserts shown instead of the saved ones (sample data for the playground).
    var quickInsertsOverride: [QuickInsert]? {
        didSet { root.strip.setQuickInserts(quickInserts) }
    }
    private var quickInserts: [QuickInsert] { quickInsertsOverride ?? settings.quickInserts }
    private var settingsObserver: NSObjectProtocol?
    private var wordsObserver: NSObjectProtocol?
    private var isListeningForSettings = false
    private let lightImpact = UIImpactFeedbackGenerator(style: .light)
    private let mediumImpact = UIImpactFeedbackGenerator(style: .medium)

    /// What the key layout depends on; the layout is only rebuilt when this changes.
    private struct LayoutKey: Equatable {
        var language: KeyboardLanguage
        var page: KeyboardPage
        var options: LayoutOptions
        var landscape: Bool
        var keyScale: Double
        var keyStyle: KeyStyle
        var screenHeight: CGFloat?
    }
    /// The key scale in use after the screen-height cap; set with the layout.
    private var effectiveKeyScale: CGFloat = 1
    /// Adjusts settings after every load, without saving (the playground's launch arguments).
    var settingsAdjustment: ((inout KeyboardSettings) -> Void)? {
        didSet {
            settings = settingsStore.load()
            settingsAdjustment?(&settings)
            engine.updateSettings(settings)
            if engine.language != settings.currentLanguage { engine.setLanguage(settings.currentLanguage) }
            refreshAppearance()
        }
    }

    init(document: any TextDocument, host: KeyboardHost) {
        KeyboardFonts.ensureRegistered()
        self.document = document
        self.host = host
        // Without Full Access the keyboard may not see the shared settings, so it never decides
        // the app was freshly installed.
        let store = SettingsStore.forMainBundle(canSeeSharedSettings: host.hasFullAccess)
        settingsStore = store
        settings = store.load()
        // Without Full Access the keyboard can't write to the App Group container, and the
        // container may be missing (for example in an unsigned build). Learned words and recent
        // emojis are then kept in memory only, never written anywhere else.
        let container = host.hasFullAccess ? store.containerURL : nil
        if let container, let legacy = Self.legacyLocalFolder() {
            LegacyLocalData.migrate(from: legacy, into: container)
        }
        recents = container.map { RecentEmojiStore(folder: $0) } ?? .inMemory()
        let resources = BundleLanguageResources(bundle: .main, subdirectory: "Assets/Dictionaries", containerURL: container)
        engine = TypingEngine(resources: resources, settings: settings)
        style = KeyboardStyle(settings: settings, isDark: false)

        inputView.onWindowChange = { [weak self] in self?.refreshAppearance() }
        root.keyArea.delegate = self
        root.strip.onSelectPrediction = { [weak self] index in
            self?.root.keyArea.stopHeldDeletes()
            self?.engine.selectPrediction(at: index)
        }
        root.strip.onSelectSuggestion = { [weak self] index in
            self?.root.keyArea.stopHeldDeletes()
            self?.engine.selectSuggestion(at: index)
        }
        root.strip.onSelectEmoji = { [weak self] emoji in
            self?.root.keyArea.stopHeldDeletes()
            self?.insertEmoji(emoji)
        }
        root.strip.onQuickInsert = { [weak self] item in
            guard let self else { return }
            self.root.keyArea.stopHeldDeletes()
            self.root.strip.setMode(.suggestions, animated: true, slidingLeft: false)
            self.engine.insertQuickInsert(item.text)
        }
        engine.onStateChange = { [weak self] state in self?.render(state) }
        engine.onFeedback = { [weak self] feedback in self?.playFeedback(feedback) }
        engine.setDocument(document)

        Self.startListeningForSettingsChanges()
        isListeningForSettings = true
        settingsObserver = NotificationCenter.default.addObserver(forName: .flykSettingsChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadSettings() }
        }
        // Sent by the app after changing, deleting or erasing words and recent emojis. Not
        // sent for settings, so switching language on the space bar doesn't re-read the words.
        wordsObserver = NotificationCenter.default.addObserver(forName: .flykWordsChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadSharedData() }
        }
        refreshAppearance()
    }

    isolated deinit {
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
        if let wordsObserver { NotificationCenter.default.removeObserver(wordsObserver) }
        if isListeningForSettings { Self.stopListeningForSettingsChanges() }
    }

    // MARK: Lifecycle

    /// The keyboard is about to show (for a new field or after being hidden).
    func keyboardWillAppear() {
        // A Keychain failure is only retried when the keyboard comes back.
        settingsStore.retryKeychain()
        reloadSettings()
        engine.reloadUserDictionaries()
        recents.reload()
        engine.setDocument(document)
        switch document.traits.keyboardType {
        case .numberPad, .decimalPad, .phonePad, .asciiCapableNumberPad, .numbersAndPunctuation:
            engine.setPage(.symbols)
        default:
            if engine.page != .letters { engine.setPage(.letters) }
        }
        if root.showsEmojiPanel { setEmojiPanel(visible: false) }
        refreshAppearance()
    }

    /// The keyboard went away: save learning.
    func keyboardWillDisappear() {
        root.keyArea.cancelAllTouches()
        engine.flush()
    }

    /// The text or selection changed outside the keyboard (or the field changed).
    func documentDidChange() {
        engine.documentDidChange()
        refreshLayout()
    }

    /// Size, orientation or the host's appearance may have changed. The extension calls this every
    /// time the text changes, so after every key: nothing is redrawn unless something did.
    func environmentDidChange() {
        guard currentEnvironment != environmentKey else { return }
        refreshAppearance()
    }

    private var currentEnvironment: EnvironmentKey {
        let landscape = isLandscape
        return EnvironmentKey(
            isDark: KeyboardStyle.isDark(settings.appearance, hostIsDark: host?.hostPrefersDarkKeyboard ?? false),
            isLandscape: landscape,
            reducesMotion: UIAccessibility.isReduceMotionEnabled,
            allowsHaptics: hapticsAllowed,
            screenHeight: Self.screenHeight(of: inputView, landscape: landscape)
        )
    }

    /// Re-reads the words and recent emojis the app may have changed.
    private func reloadSharedData() {
        engine.reloadUserDictionaries()
        recents.reload()
    }

    func reloadSettings() {
        var latest = settingsStore.load()
        settingsAdjustment?(&latest)
        guard latest != settings else { return }
        let languageChanged = latest.currentLanguage != settings.currentLanguage
        settings = latest
        engine.updateSettings(latest)
        if languageChanged || !latest.enabledLanguages.contains(engine.language) {
            let language = latest.enabledLanguages.contains(latest.currentLanguage) ? latest.currentLanguage : (latest.enabledLanguages.first ?? .enNZ)
            engine.setLanguage(language)
        }
        refreshAppearance()
    }

    func refreshAppearance() {
        let environment = currentEnvironment
        environmentKey = environment
        let isDark = environment.isDark
        style = KeyboardStyle(settings: settings, isDark: isDark)
        root.backgroundColor = style.board
        inputView.overrideUserInterfaceStyle = isDark ? .dark : .light
        let reduceMotion = environment.reducesMotion
        root.keyArea.animatesEffects = !reduceMotion
        root.strip.animates = !reduceMotion
        root.keyArea.showsKeyPopups = settings.keyPopups
        root.keyArea.allowsHaptics = environment.allowsHaptics
        layoutKey = nil
        render(engine.state)
        root.strip.setQuickInserts(quickInserts)
    }

    /// Haptics are used only with Full Access, and never when the setting is Off.
    private var hapticsAllowed: Bool { settings.haptics != .off && (host?.hasFullAccess ?? false) }

    /// A small tap (keys, deleting); softer with the Light setting.
    private func tapHaptic() {
        guard hapticsAllowed else { return }
        lightImpact.impactOccurred(intensity: settings.haptics == .light ? 0.45 : 1)
        // Keeps the haptic engine awake for the next key, so it answers without a delay.
        lightImpact.prepare()
    }

    // MARK: Rendering

    private func render(_ state: TypingState) {
        refreshLayout()
        root.strip.apply(state: state, style: style)
        root.keyArea.apply(state: state, style: style)
        if root.showsEmojiPanel { root.emojiPanel.apply(style: style, language: state.language) }
    }

    private var isLandscape: Bool { inputView.traitCollection.verticalSizeClass == .compact }

    /// Rebuilds the key layout and the keyboard's height if anything they depend on changed.
    private func refreshLayout() {
        let state = engine.state
        let options = LayoutOptions(
            showNumberRow: settings.showNumberRow,
            needsNextKeyboardKey: host?.needsInputModeSwitchKey ?? false,
            isURLOrEmailField: state.traits.isAddressField
        )
        let page = searchQuery != nil ? .letters : state.page
        let landscape = isLandscape
        let key = LayoutKey(
            language: state.language, page: page, options: options, landscape: landscape,
            keyScale: settings.keyScale, keyStyle: settings.keyStyle, screenHeight: Self.screenHeight(of: inputView, landscape: landscape)
        )
        guard key != layoutKey else {
            style.keyScale = effectiveKeyScale
            return
        }
        layoutKey = key
        let layout = LayoutProvider.layout(for: state.language, page: page, options: options)
        // Keep the height steady across pages: size it for the letters page.
        let letterRows = LayoutProvider.layout(for: state.language, page: .letters, options: options).rows.count
        effectiveKeyScale = KeyboardMetrics.effectiveKeyScale(
            key.keyScale, rows: letterRows, landscape: landscape, style: key.keyStyle, screenHeight: key.screenHeight
        )
        style.keyScale = effectiveKeyScale
        root.stripHeight = KeyboardMetrics.stripHeight(landscape: landscape)
        root.correctionRowHeight = KeyboardMetrics.correctionRowHeight(landscape: landscape)
        root.keyArea.setLayout(layout, metrics: KeyboardMetrics.layoutMetrics(landscape: landscape, style: key.keyStyle))
        let height = root.stripHeight + KeyboardMetrics.keyAreaHeight(rows: letterRows, landscape: landscape, style: key.keyStyle, scale: effectiveKeyScale)
        inputView.setContentHeight(height)
    }

    /// The height of the screen the view is on, in the current orientation, if it is on one.
    static func screenHeight(of view: UIView, landscape: Bool) -> CGFloat? {
        guard let size = view.window?.windowScene?.screen.bounds.size, size.width > 0 else { return nil }
        return landscape ? min(size.width, size.height) : max(size.width, size.height)
    }

    /// Total height for the given settings, for hosts that need it up front. The key scale is
    /// capped for `screenHeight` when given.
    static func preferredHeight(for settings: KeyboardSettings, landscape: Bool = false, screenHeight: CGFloat? = nil) -> CGFloat {
        let rows = LayoutProvider.layout(for: settings.currentLanguage, page: .letters, options: LayoutOptions(showNumberRow: settings.showNumberRow)).rows.count
        let scale = KeyboardMetrics.effectiveKeyScale(settings.keyScale, rows: rows, landscape: landscape, style: settings.keyStyle, screenHeight: screenHeight)
        return KeyboardMetrics.stripHeight(landscape: landscape)
            + KeyboardMetrics.keyAreaHeight(rows: rows, landscape: landscape, style: settings.keyStyle, scale: scale)
    }

    // MARK: Feedback

    private func playFeedback(_ feedback: TypingFeedback) {
        if gaveFeedbackOnTouch, feedback == .keyTap { return }
        var feedback = feedback
        if isRepeatingWordDelete && feedback == .gesture { feedback = .delete }
        if hapticsAllowed {
            switch feedback {
            case .keyTap, .delete: tapHaptic()
            case .gesture, .wordAdded, .wordRemoved, .languageChanged:
                if settings.haptics == .light {
                    lightImpact.impactOccurred()
                } else {
                    mediumImpact.impactOccurred()
                }
            }
        }
        if settings.keyClickSound, feedback == .keyTap || feedback == .delete {
            UIDevice.current.playInputClick()
        }
    }

    /// Taps the centre of each letter's key in turn, for screenshots of a word in progress.
    /// A `>` swipes down to the next suggestion instead, and a space types a space. Waits (up to
    /// about five seconds) for the keys to be laid out first.
    func tapKeyCentres(for letters: String, attempts: Int = 25) {
        guard !root.keyArea.frames.isEmpty else {
            guard attempts > 0 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                self?.tapKeyCentres(for: letters, attempts: attempts - 1)
            }
            return
        }
        for letter in letters {
            if letter == ">" {
                engine.swipe(.down)
                continue
            }
            if letter == " " {
                engine.space()
                continue
            }
            let wanted = String(letter).lowercased()
            guard let key = root.keyArea.frames.first(where: { frame in
                if case .character(let c) = frame.key.kind { return c == wanted }
                return false
            }) else { continue }
            engine.tap(at: key.centre)
        }
    }

    /// Shows the quick inserts in the strip (as a sideways swipe on it would).
    func showQuickInserts() {
        root.strip.setMode(.quickInserts, animated: false)
    }

    // MARK: Emoji panel

    func setEmojiPanel(visible: Bool) {
        searchQuery = nil
        root.strip.setSearch(query: nil, results: [])
        root.strip.setMode(.suggestions, animated: false)
        if visible {
            let panel = root.emojiPanel
            panel.delegate = self
            panel.apply(style: style, language: engine.language)
            panel.reload(recents: recents.recents)
        }
        root.showsEmojiPanel = visible
        layoutKey = nil
        refreshLayout()
    }

    private func insertEmoji(_ emoji: String) {
        engine.insertEmoji(emoji)
        recents.record(emoji)
    }

    private func beginSearch() {
        searchQuery = ""
        root.showsEmojiPanel = false
        layoutKey = nil
        refreshLayout()
        updateSearch()
    }

    private func endSearch() {
        setEmojiPanel(visible: true)
    }

    private func updateSearch() {
        guard let searchQuery else { return }
        let trimmed = searchQuery.trimmingCharacters(in: .whitespaces)
        let results = trimmed.isEmpty ? [] : EmojiLibrary.shared.search(trimmed, language: engine.language)
        root.strip.setSearch(query: searchQuery, results: results)
    }

    /// A key tapped while searching emojis: letters go into the query, as tapped.
    private func searchTapped(_ key: KeyFrame, at point: CGPoint) {
        guard var query = searchQuery else { return }
        switch key.key.kind {
        case .character(let c):
            if key.key.isLetter, let nearest = LayoutGeometry.key(at: point, in: root.keyArea.frames.filter(\.key.isLetter)),
               case .character(let letter) = nearest.key.kind {
                query += letter
            } else {
                query += c
            }
        case .period: query += "."
        case .space: query += " "
        case .returnKey, .emoji, .page: endSearch(); return
        case .shift, .backspace, .nextKeyboard: return
        }
        searchQuery = query
        updateSearch()
    }

    // MARK: Settings change notifications

    /// Controllers listening; the Darwin observer is added for the first and removed after the last.
    private static var listenerCount = 0
    /// Identifies this process's Darwin observer, so it can be removed again.
    private nonisolated(unsafe) static let darwinObserverToken = UnsafeMutableRawPointer.allocate(byteCount: 1, alignment: 1)

    /// Turns the cross-process Darwin notifications into local ones on the main queue.
    private static func startListeningForSettingsChanges() {
        listenerCount += 1
        guard listenerCount == 1 else { return }
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterAddObserver(
            center, darwinObserverToken,
            { _, _, _, _, _ in
                DispatchQueue.main.async { NotificationCenter.default.post(name: .flykSettingsChanged, object: nil) }
            },
            SettingsStore.changeNotification as CFString, nil, .deliverImmediately
        )
        CFNotificationCenterAddObserver(
            center, darwinObserverToken,
            { _, _, _, _, _ in
                DispatchQueue.main.async { NotificationCenter.default.post(name: .flykWordsChanged, object: nil) }
            },
            SettingsStore.wordsChangeNotification as CFString, nil, .deliverImmediately
        )
    }

    private static func stopListeningForSettingsChanges() {
        listenerCount = max(0, listenerCount - 1)
        guard listenerCount == 0 else { return }
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        for name in [SettingsStore.changeNotification, SettingsStore.wordsChangeNotification] {
            CFNotificationCenterRemoveObserver(center, darwinObserverToken, CFNotificationName(name as CFString), nil)
        }
    }

    /// Saves the language chosen on the keyboard, so it reopens in the last-used language.
    private func rememberLanguage(_ language: KeyboardLanguage) {
        // Note it in our copy first, so the change notification this save sends back to us
        // doesn't count as a language change and switch the engine again.
        settings.currentLanguage = language
        var latest = settingsStore.load()
        guard latest.currentLanguage != language else { return }
        latest.currentLanguage = language
        settingsStore.save(latest)
    }

    /// Where earlier builds kept recents and learned words without the shared container. Only
    /// read, to move anything there into the shared container; never created.
    private static func legacyLocalFolder() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("flykType", isDirectory: true)
    }
}

// MARK: - Key area

extension KeyboardController: KeyAreaViewDelegate {
    func keyArea(_ keyArea: KeyAreaView, didUpdate frames: [KeyFrame]) {
        engine.updateLayout(frames: frames)
    }

    func keyArea(_ keyArea: KeyAreaView, beganTouchOn key: KeyFrame) {
        // Typing anything brings the suggestions back.
        root.strip.setMode(.suggestions, animated: true, slidingLeft: false)
        // Keys are felt and heard as the finger lands, not when it lifts. Delete acts as the finger
        // lands and gives its own feedback.
        switch key.key.kind {
        case .backspace where searchQuery == nil, .nextKeyboard: break
        default:
            playFeedback(.keyTap)
            // The touch may turn out to be a swipe.
            if hapticsAllowed, settings.haptics == .normal { mediumImpact.prepare() }
        }
    }

    func keyArea(_ keyArea: KeyAreaView, tapped key: KeyFrame, at point: CGPoint) {
        if searchQuery != nil {
            searchTapped(key, at: point)
            return
        }
        gaveFeedbackOnTouch = true
        defer { gaveFeedbackOnTouch = false }
        switch key.key.kind {
        case .emoji: setEmojiPanel(visible: true)
        case .nextKeyboard: break
        default: engine.tap(at: point)
        }
    }

    func keyArea(_ keyArea: KeyAreaView, swiped direction: SwipeDirection) {
        if searchQuery != nil {
            if direction == .left {
                searchQuery = ""
                updateSearch()
            }
            return
        }
        engine.swipe(direction)
    }

    func keyAreaSwipedSpaceBar(_ keyArea: KeyAreaView, direction: SwipeDirection) {
        guard searchQuery == nil else { return }
        let before = engine.language
        engine.cycleLanguage(forward: direction == .right)
        if engine.language != before { rememberLanguage(engine.language) }
    }

    func keyAreaBeganCursorMovement(_ keyArea: KeyAreaView) {
        guard searchQuery == nil else { return }
        engine.beginCursorMovement()
    }

    func keyArea(_ keyArea: KeyAreaView, movedCursorBy characters: Int) {
        guard searchQuery == nil else { return }
        engine.moveCursor(by: characters)
    }

    func keyAreaEndedCursorMovement(_ keyArea: KeyAreaView) {
        guard searchQuery == nil else { return }
        engine.endCursorMovement()
    }

    func keyArea(_ keyArea: KeyAreaView, backspace wholeWord: Bool) {
        if var query = searchQuery {
            if !query.isEmpty { query.removeLast() }
            searchQuery = query
            updateSearch()
            return
        }
        if wholeWord {
            isRepeatingWordDelete = true
            engine.swipe(.left)
            isRepeatingWordDelete = false
        } else {
            engine.backspace()
        }
    }

    func keyArea(_ keyArea: KeyAreaView, choseAlternate text: String) {
        if searchQuery != nil {
            searchQuery? += text
            updateSearch()
            return
        }
        gaveFeedbackOnTouch = true
        defer { gaveFeedbackOnTouch = false }
        engine.insertAlternate(text)
    }

    func keyArea(_ keyArea: KeyAreaView, globeTouchedWith event: UIEvent?) {
        guard let event else { return }
        host?.handleInputModeList(from: keyArea, with: event)
    }
}

// MARK: - Emoji panel

extension KeyboardController: EmojiPanelViewDelegate {
    func emojiPanel(_ panel: EmojiPanelView, chose emoji: String) {
        insertEmoji(emoji)
    }

    func emojiPanelBackspace(_ panel: EmojiPanelView) {
        engine.backspace()
    }

    func emojiPanelShowLetters(_ panel: EmojiPanelView) {
        setEmojiPanel(visible: false)
    }

    func emojiPanelBeginSearch(_ panel: EmojiPanelView) {
        beginSearch()
    }
}
