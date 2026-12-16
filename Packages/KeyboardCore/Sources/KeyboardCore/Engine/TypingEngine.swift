import CoreGraphics
import Foundation

/// The keyboard's brain: turns taps, keys and gestures into edits of a `TextDocument` and
/// publishes a `TypingState` for the view.
///
/// While a word is being typed, the nearest-key letters go straight into the text and the
/// decoder suggests what the taps probably meant. Accepting the word (space or swipe right)
/// swaps in the selected suggestion. The word just accepted stays "live" so swipes can still
/// change it until the user types on or moves the cursor.
@MainActor
public final class TypingEngine {
    // MARK: Public surface

    public private(set) var state = TypingState()
    /// Called after every change with the new state.
    public var onStateChange: ((TypingState) -> Void)?
    /// Called at moments that deserve a haptic or click.
    public var onFeedback: ((TypingFeedback) -> Void)?

    public private(set) var document: (any TextDocument)?
    public private(set) var language: KeyboardLanguage
    public private(set) var settings: KeyboardSettings
    public private(set) var page: KeyboardPage = .letters
    public private(set) var shift: ShiftState = .off

    /// Punctuation that swipe-down cycles through, in order.
    public static let punctuationCycle = [".", ",", "?", "!", ":", ";"]
    /// Most suggestions shown, including the letters as typed.
    public static let maxSuggestions = 6
    /// Predictions shown in the top row.
    public static let maxPredictions = 3
    /// Two shift taps within this time turn on caps lock.
    public static let capsLockInterval: TimeInterval = 0.3
    /// Two space taps within this time type ". ".
    public static let doubleSpaceInterval: TimeInterval = 0.45
    /// Saved learning is written to disk after this many committed words.
    public static let usesPerSave = 10
    /// After a first swipe up on letters that aren't a word yet, a second swipe up within this
    /// time adds them.
    public static let addConfirmationInterval: TimeInterval = 4
    /// Corrections the user turned down that are remembered, in memory only.
    static let maxRejectedCorrections = 32
    /// Words just committed that are remembered with their taps, in memory only.
    static let maxRecentCommits = 20
    /// The longest word swipe down or up picks up from the text.
    static let maxPickUpLength = 24
    /// A swipe inside a word waits this long for the host to show the cursor at the word's end.
    static let pickUpWaitInterval: TimeInterval = 0.5
    /// After the host shows a space-bar move, the text is changed in place only while it still
    /// shows it, for this long (`shownCursorMove`).
    static let shownMoveInterval: TimeInterval = 1
    /// After a space-bar drag that went past what the host shared, where the cursor is isn't
    /// known (`CursorMove.isLost`); once the drag has ended, what the host shows is read only
    /// after it has shown just that for this long.
    static let lostSettleInterval: TimeInterval = 1.5

    // MARK: Private state

    private let resources: LanguageResourceProvider
    private let clock: () -> TimeInterval
    private var frames: [KeyFrame] = []
    private var letterFrames: [KeyFrame] = []
    /// The space bar's key cap, kept with `letterFrames`, so a tap that landed just above it can
    /// be read as a space between two words (see `SpatialDecoder.bestSplit`).
    private var spaceBarFrame: CGRect?
    private var decoders: [KeyboardLanguage: SpatialDecoder] = [:]
    private var missingDictionaries: Set<KeyboardLanguage> = []

    private var word: ActiveWord?
    /// The word before a word being typed afresh, with the space between them as its `tail`:
    /// what swipes down and up change while the word is in progress, as Fleksy does (typing
    /// "America unt" and swiping down changes "America", not "unt"). Set when the first letter
    /// starts the word, from the word just committed or else read from the text; nil where no
    /// word comes straight before (the start of the text, a new line, punctuation), and for a
    /// word picked up again by backspace, which swipes change as before. Only used while the
    /// text still ends with it, its space and the word in progress (`wordBeforeWordInProgress`).
    private var wordBefore: LiveWord?
    private var live: LiveWord?
    private var livePunctuation: LivePunctuation?
    /// The word that an automatic ". " just ended, so backspace can take the space away and
    /// letters typed then can turn the word into an address.
    private var fullStop: FullStop?
    /// A word whose punctuation a swipe left just deleted, so the next swipe left deletes the word.
    private var wordAwaitingDelete: AwaitingDelete?
    /// The word `commitWord` last put in the text, if it wasn't kept as typed.
    private var lastCommitted: LiveWord?
    /// The text ends with a space the engine added after a word or punctuation.
    private var autoSpace = false
    private var shiftIsAuto = false
    private var lastShiftTap: TimeInterval?
    private var lastSpaceTap: TimeInterval?
    private var expectedAfterContext: String?
    private var usesSinceSave = 0
    private var pendingNotice: TypingNotice?
    private var nextWordModels: [KeyboardLanguage: BigramModel] = [:]
    private var missingNextWordModels: Set<KeyboardLanguage> = []
    /// The last predictions worked out (as stored, before capitals), and what they depended on.
    private var predictionCache: (key: PredictionKey, words: [String])?
    /// A first swipe up asked to add this word; a second one before `until` adds it.
    private var pendingAdd: PendingAdd?
    /// Corrections the user undid or swiped away, oldest first. Kept in memory only, never
    /// saved, and forgotten when the keyboard goes away.
    private var rejectedCorrections: [RejectedCorrection] = []
    /// The latest words committed, oldest first, so a word picked up from the text gets its
    /// real taps back. Kept in memory only, never from sensitive or literal fields, and
    /// forgotten when the document changes.
    private var recentCommits: [RecentCommit] = []
    /// The word last picked up from the text by reading its letters, so moving the cursor back
    /// and forth doesn't decode it again.
    private var pickUpCache: (key: PickUpKey, word: ActiveWord)?
    /// A swipe inside a word moved the cursor to its end; the word is picked up once the host
    /// shows the cursor there.
    private var pendingPickUp: PendingPickUp?
    /// The space bar is moving the cursor, so the word before it isn't shown until it stops.
    private var isMovingCursor = false
    /// The text before the cursor after the engine's last edit, to tell the user's cursor moves
    /// from the host reporting the engine's own edits.
    private var lastEditContext: String?
    /// The longest text before the cursor the host has shared for this field, in characters and
    /// in UTF-16 units (a host may cut at either). A context shorter in both wasn't cut at a host
    /// limit, so it starts where the text (or a sentence the host stops at) starts.
    private var longestContext = (characters: 0, utf16: 0)
    /// The field the engine last saw. A host may move to another field without the keyboard
    /// being set up again (`setDocument`); a change of field shows it did.
    private var contextField: FieldKey?
    /// Where the space bar last moved the cursor, until the host's context shows it. No word is
    /// read from the text meanwhile (`hostShowsCursorMove`).
    private var cursorMove: CursorMove?
    /// The space bar's last move, once the host has shown it, with the whole drag's trail. The
    /// text is changed in place only as `hostAllowsEditAfterCursorMove` allows, until
    /// `shownMoveInterval` passes or the user types, taps a key (but not a correction that
    /// isn't allowed), drags again or moves the cursor (`ShownCursorMove.isUserMove`).
    private var shownCursorMove: ShownCursorMove?
    /// Every place of the drag so far (`CursorMove.trail`), steps the host has already shown
    /// included, which a host reporting out of order may still show. Kept while the space bar
    /// holds the cursor.
    private var dragTrail = CursorMove.Trail()

    /// Tells fields apart: by the host's identifier for the document, or, where it gives none, by
    /// the traits that set what kind of text the field takes. Never by the return key or
    /// auto-capitals, which an app may change while the user types (a send button that turns on
    /// once there is text).
    enum FieldKey: Equatable {
        case identifier(UUID)
        case traits(FieldKeyboardType, FieldContentType?, isSecureEntry: Bool)

        @MainActor init(_ document: any TextDocument) {
            if let identifier = document.documentIdentifier {
                self = .identifier(identifier)
            } else {
                let traits = document.traits
                self = .traits(traits.keyboardType, traits.contentType, isSecureEntry: traits.isSecureEntry)
            }
        }
    }

    struct PendingAdd {
        var word: String
        var language: KeyboardLanguage
        var until: TimeInterval
    }

    /// Letters as typed (lowercased) whose correction (lowercased) the user turned down.
    struct RejectedCorrection: Equatable {
        var language: KeyboardLanguage
        var typed: String
        var correction: String
    }

    /// The uses `learn` recorded for a committed word, so they can be taken back exactly.
    struct RecordedUse: Equatable {
        /// The form counted; two words for a split, each counted `count` times.
        var form: String
        var count = 1
    }

    /// A word committed lately, as it went into the text.
    struct RecentCommit {
        var language: KeyboardLanguage
        var text: String
        var word: ActiveWord
    }

    /// What a word picked up from its letters depends on.
    struct PickUpKey: Equatable {
        var language: KeyboardLanguage
        var text: String
        var userRevision: Int
    }

    /// A pick-up waiting for the cursor to reach the end of `text`.
    struct PendingPickUp {
        /// The swipe: +1 down, -1 up.
        var delta: Int
        /// The whole word the cursor was inside. It was known to start where it does then, so it
        /// still does once the cursor is at its end, even if the context is then longer than any
        /// the host has shared before.
        var text: String
        /// The text before the cursor before it moved, while the host still shows it.
        var contextBefore: String?
        /// Given up after this (engine clock), if the host still hasn't shown the move.
        var until: TimeInterval
    }

    /// A word picked up from the text, as it was there.
    struct PickedUpOrigin {
        var text: String
        /// The use recorded for it then (a word committed lately), or nil.
        var use: RecordedUse?
    }

    /// What the prediction row depends on.
    private struct PredictionKey: Equatable {
        var language: KeyboardLanguage
        /// The word before, lowercased; nil at the start of a sentence.
        var previous: String?
        /// Key forms the words must start with (the word in progress); empty for the next word.
        var prefixes: [String]
        var userRevision: Int
    }

    /// One prediction: the word as stored (for learning) and how it is shown.
    private struct Prediction: Equatable {
        var stored: String
        var shown: String
    }

    /// One typed character of the current word.
    struct Part {
        var text: String
        /// Where it came from, for the decoder. Nil for apostrophes and hyphens.
        var input: DecoderInput?
        var autoCapitalised = false
        var isAlternate = false
    }

    /// The word being typed.
    struct ActiveWord {
        var parts: [Part] = []
        /// "." or ":" typed straight after the letters; kept as typed.
        var suffix = ""
        /// Set once the token stops being a plain word (an address, a number or symbols).
        /// Holds everything typed for this token, exactly as typed.
        var raw: String?
        /// Non-space text that was already before the cursor when this token started.
        var attachedPrefix = ""
        /// What this token has put into the document so far.
        var documentText = ""
        var suggestions: [String] = []
        /// The stored form of each suggestion (for learning); nil for the letters as typed.
        var bases: [String?] = []
        var selected = 0
        /// The user picked a suggestion; don't change it on re-decoding.
        var selectionLocked = false
        /// The form whose use was recorded when this word was committed, so the use can be taken
        /// back if the word is changed or committed again.
        var recordedUse: RecordedUse?
        /// Typed by tapping a prediction: chosen on purpose, so backspace doesn't undo it.
        var picked = false
        /// The user chose the letters as typed over a correction (undoing it, swiping back to
        /// them or tapping them), so committing them learns them at once.
        var keptAsTyped = false
        /// The correction the keyboard chose and backspace just undid, with the letters it was
        /// for. Committing those letters as typed then remembers it as turned down
        /// (`rememberRejection`); adding or removing a letter forgets it.
        var undoneCorrection: UndoneCorrection?
        /// Set for a word picked up from the text by a swipe (`pickUpWordBeforeCursor`) rather
        /// than just committed: backspace doesn't undo it, it isn't offered as two words, and
        /// swiping back to it as it was is only looking, so nothing is learned.
        var pickedUpOrigin: PickedUpOrigin?
        var pickedUp: Bool { pickedUpOrigin != nil }

        var isRaw: Bool { raw != nil }
        var letters: String { parts.map(\.text).joined() }
        var literal: String { raw ?? letters + suffix }
        var selectedText: String { isRaw ? literal : (suggestions.indices.contains(selected) ? suggestions[selected] : literal) }
        var firstLetterAutoCapitalised: Bool { parts.first?.autoCapitalised ?? false }
    }

    /// A correction backspace undid.
    struct UndoneCorrection: Equatable {
        /// The letters as typed then.
        var letters: String
        /// The correction, lowercased.
        var correction: String
    }

    /// The word just committed, or picked up from the text, which swipes can still change.
    struct LiveWord {
        var word: ActiveWord
        var committed: String
        /// What lies between the word and the cursor: the space after a word just committed,
        /// or "" or " " for a word picked up from the text.
        var tail = " "
    }

    /// Punctuation just typed with a space after it, which swipe-down can change.
    struct LivePunctuation {
        var mark: String
        /// The word committed just before the mark, which a second swipe left deletes after the
        /// first has taken the mark away.
        var word: LiveWord?
        /// A space tapped straight after was swallowed, since the space was already there.
        var spaceSwallowed = false
        /// The text before the cursor after the engine's last edit. A space is only swallowed
        /// while it is unchanged, so not after the user has moved the cursor or the app has
        /// changed the text.
        var context: String?
    }

    /// A word left at the end of the text after swipe left took its punctuation away.
    struct AwaitingDelete {
        var word: LiveWord
        /// The text before the cursor just after that swipe. The word is only deleted while it is
        /// unchanged, so not after typing, a tap, a cursor move or an app changing the text.
        var context: String?
    }

    /// A word ended by a full stop with an automatic space ("word. ").
    struct FullStop {
        var word: ActiveWord
        /// The word as it is in the text.
        var committed: String
        /// Backspace took the space away, leaving "word." before the cursor.
        var spaceRemoved = false
    }

    // MARK: Setup

    /// - Parameters:
    ///   - resources: supplies the dictionaries (bundled files in the app, fixtures in tests).
    ///   - settings: the user's settings.
    ///   - clock: seconds since any fixed point; used for double-taps. Tests pass their own.
    public init(
        resources: LanguageResourceProvider,
        settings: KeyboardSettings = KeyboardSettings(),
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.resources = resources
        self.settings = settings
        self.clock = clock
        self.language = settings.currentLanguage
        _ = decoder(for: language)
        publish()
    }

    /// Starts editing a new document (or the same one after the keyboard reappears).
    public func setDocument(_ document: any TextDocument) {
        self.document = document
        resetWordState()
        recentCommits = []
        pickUpCache = nil
        isMovingCursor = false
        lastEditContext = nil
        longestContext = (0, 0)
        contextField = FieldKey(document)
        forgetCursorMove()
        shift = .off
        shiftIsAuto = false
        updateAutoShift()
        publish()
    }

    /// Updates the settings the engine follows (autocorrect, auto-capitals, double-space full stop,
    /// learning and the enabled languages).
    public func updateSettings(_ settings: KeyboardSettings) {
        self.settings = settings
        if let word, !word.selectionLocked {
            self.word = word
            refreshSuggestions()
        }
        updateAutoShift()
        publish()
    }

    /// The key frames currently on screen. Letter frames are kept for decoding even while
    /// another page is showing.
    public func updateLayout(frames: [KeyFrame]) {
        self.frames = frames
        let letters = frames.filter(\.key.isLetter)
        guard !letters.isEmpty else { return }
        if var word, !letterFrames.isEmpty, letters.map(\.frame) != letterFrames.map(\.frame) {
            // Keep the word's taps meaningful on the new geometry: move each to its key's new centre.
            for i in word.parts.indices {
                if case .point(let p)? = word.parts[i].input,
                   let old = LayoutGeometry.key(at: p, in: letterFrames),
                   let new = letters.first(where: { $0.key == old.key }) {
                    word.parts[i].input = .point(new.centre)
                }
            }
            self.word = word
        }
        if letters.map(\.frame) != letterFrames.map(\.frame) { pickUpCache = nil }
        letterFrames = letters
        spaceBarFrame = frames.first { $0.key.kind == .space }?.frame
    }

    /// Re-reads every user dictionary in use (for example after the app changed or erased them).
    public func reloadUserDictionaries() {
        var reloaded = Set<ObjectIdentifier>()
        for dictionary in resources.loadedUserDictionaries + [resources.userDictionary(for: language)].compactMap({ $0 })
        where reloaded.insert(ObjectIdentifier(dictionary)).inserted {
            dictionary.reload()
        }
        if word != nil { refreshSuggestions() }
        publish()
    }

    /// Writes any learning not yet saved. Call when the keyboard goes away.
    public func flush() {
        resources.userDictionary(for: language)?.save()
        usesSinceSave = 0
    }

    // MARK: Pages and languages

    public func setPage(_ page: KeyboardPage) {
        pendingAdd = nil
        pendingPickUp = nil
        self.page = page
        publish()
    }

    /// Switches language, loading its dictionary, and forgets the word in progress.
    public func setLanguage(_ language: KeyboardLanguage) {
        flush()
        resetWordState()
        self.language = language
        _ = decoder(for: language)
        updateAutoShift()
        publish()
    }

    /// Moves to the next (or previous) language in `enabledLanguages`.
    public func cycleLanguage(forward: Bool) {
        let languages = settings.enabledLanguages.isEmpty ? [language] : settings.enabledLanguages
        guard languages.count > 1 else { return }
        let index = languages.firstIndex(of: language) ?? (forward ? languages.count - 1 : 0)
        let next = languages[(index + (forward ? 1 : -1) + languages.count) % languages.count]
        onFeedback?(.languageChanged)
        pendingNotice = .languageChanged(next)
        setLanguage(next)
    }

    // MARK: Taps and keys

    /// Handles a finished gesture from `GestureClassifier` or `TouchTracker`.
    public func handle(_ event: GestureEvent) {
        switch event {
        case .tap(let point): tap(at: point)
        case .swipe(let direction, _): swipe(direction)
        case .spaceQuickSwipe(let direction): cycleLanguage(forward: direction == .right)
        case .spaceCursorModeBegan: beginCursorMovement()
        case .spaceCursorDrag(let delta): if delta != 0 { moveCursor(by: delta) }
        case .longPress, .none: break
        }
    }

    /// A tap anywhere on the keyboard: finds the key and acts on it.
    public func tap(at point: CGPoint) {
        guard let key = LayoutGeometry.key(at: point, in: frames) else { return }
        switch key.key.kind {
        case .character(let c):
            if key.key.isLetter { tapLetter(at: point) } else { insertCharacter(c) }
        case .shift: shiftTapped()
        case .backspace: backspace()
        case .space: space()
        case .returnKey: returnKey()
        case .period: insertCharacter(".")
        case .page(let p): setPage(p)
        case .emoji, .nextKeyboard: break
        }
    }

    /// A tap in the letter area: types the nearest letter and updates the suggestions.
    public func tapLetter(at point: CGPoint) {
        pendingAdd = nil
        pendingPickUp = nil
        forgetCursorMove()
        guard let key = LayoutGeometry.key(at: point, in: letterFrames), case .character(let c) = key.key.kind else { return }
        lastSpaceTap = nil
        onFeedback?(.keyTap)
        appendLetter(c, input: .point(point), isAlternate: false)
        publish()
    }

    /// A character chosen from a long-press (for example "ā" or ".co.nz").
    public func insertAlternate(_ text: String) {
        pendingAdd = nil
        pendingPickUp = nil
        forgetCursorMove()
        lastSpaceTap = nil
        if text.count != 1 { fullStop = nil }
        if text.count == 1, let c = text.first, c.isLetter {
            onFeedback?(.keyTap)
            appendLetter(text, input: .letter(text.lowercased().first ?? c), isAlternate: true)
            publish()
        } else if text.count == 1 {
            insertCharacter(text)
        } else {
            onFeedback?(.keyTap)
            insertLiteralText(text)
            publish()
        }
    }

    /// A non-letter key: punctuation, digits or symbols.
    public func insertCharacter(_ text: String) {
        pendingAdd = nil
        pendingPickUp = nil
        forgetCursorMove()
        lastSpaceTap = nil
        onFeedback?(.keyTap)
        defer { publish() }
        guard text.count == 1, let c = text.first else {
            fullStop = nil
            insertLiteralText(text)
            return
        }
        // After "word." (backspace took the automatic space away), digits and symbols carry on
        // the address. Punctuation and closing brackets don't.
        if word == nil, !Self.punctuationCycle.contains(text), !Self.closingCharacters.contains(c) {
            continueAddress()
        }
        fullStop = nil
        if Self.punctuationCycle.contains(text) {
            insertPunctuation(text)
        } else if c == "@" || c == "/" {
            if word != nil { appendRaw(text) } else { insertPlain(text) }
        } else if Self.wordJoiners.contains(c), var w = word, !w.isRaw, w.suffix.isEmpty, !w.parts.isEmpty {
            ensureDocumentShowsLiteral()
            w = word ?? w
            w.parts.append(Part(text: text, input: nil))
            w.documentText += text
            w.keptAsTyped = false
            w.undoneCorrection = nil
            word = w
            document?.insertText(text)
            refreshSuggestions()
        } else if Self.closingCharacters.contains(c) {
            insertClosing(text)
        } else if word != nil {
            appendRaw(text)
        } else {
            insertPlain(text)
        }
    }

    /// Types an emoji, accepting the word in progress first.
    public func insertEmoji(_ emoji: String) {
        pendingAdd = nil
        pendingPickUp = nil
        forgetCursorMove()
        lastSpaceTap = nil
        fullStop = nil
        onFeedback?(.keyTap)
        if word != nil { commitWord(trailingSpace: true) }
        live = nil
        livePunctuation = nil
        document?.insertText(emoji)
        autoSpace = false
        afterEdit()
        publish()
    }

    /// Types a saved quick insert (an email address, phone number and so on) exactly as stored,
    /// accepting the word in progress first. No autocorrect or auto-space is applied to it.
    public func insertQuickInsert(_ text: String) {
        pendingAdd = nil
        pendingPickUp = nil
        forgetCursorMove()
        guard !text.isEmpty else { return }
        lastSpaceTap = nil
        fullStop = nil
        onFeedback?(.gesture)
        if word != nil { commitWord(trailingSpace: true) }
        live = nil
        livePunctuation = nil
        document?.insertText(text)
        autoSpace = false
        afterEdit()
        publish()
    }

    public func space() {
        pendingAdd = nil
        pendingPickUp = nil
        forgetCursorMove()
        let now = clock()
        let previousWord = live
        let stop = fullStop
        fullStop = nil
        onFeedback?(.keyTap)
        defer { publish() }
        if page != .letters { page = .letters }
        if word != nil {
            commitWord(trailingSpace: true)
            lastSpaceTap = now
            afterEdit()
            return
        }
        if autoSpace, var punctuation = livePunctuation, !punctuation.spaceSwallowed, contextEnds(with: punctuation.mark + " "),
           let context = document?.documentContextBeforeInput, context == punctuation.context {
            // The space after punctuation is already there: a space tapped out of habit
            // ("hello" "." space) is swallowed, once. Everything else stays as it was, so
            // swipe-down and backspace still work on the punctuation.
            punctuation.spaceSwallowed = true
            livePunctuation = punctuation
            fullStop = stop
            lastSpaceTap = nil
            afterEdit()
            return
        }
        if settings.doubleSpaceFullStop, !traits.isLiteral, let last = lastSpaceTap, now - last <= Self.doubleSpaceInterval,
           let context = document?.documentContextBeforeInput, context.hasSuffix(" ") {
            let beforeSpace = context.dropLast().last
            if let beforeSpace, beforeSpace.isLetter || beforeSpace.isNumber {
                document?.deleteBackward()
                document?.insertText(". ")
                live = nil
                livePunctuation = LivePunctuation(mark: ".", word: punctuated(previousWord, by: "."))
                autoSpace = true
                lastSpaceTap = nil
                if settings.spaceAfterFullStop, let previousWord, contextEnds(with: previousWord.committed + ". ") {
                    fullStop = FullStop(word: previousWord.word, committed: previousWord.committed)
                }
                afterEdit()
                return
            }
        }
        live = nil
        livePunctuation = nil
        document?.insertText(" ")
        autoSpace = false
        lastSpaceTap = now
        afterEdit()
    }

    public func returnKey() {
        pendingAdd = nil
        pendingPickUp = nil
        forgetCursorMove()
        lastSpaceTap = nil
        fullStop = nil
        onFeedback?(.keyTap)
        if word != nil { commitWord(trailingSpace: false) }
        live = nil
        livePunctuation = nil
        document?.insertText("\n")
        autoSpace = false
        afterEdit()
        publish()
    }

    /// Backspace: removes the last letter of the word in progress (and re-decodes), otherwise
    /// one character.
    public func backspace() {
        pendingAdd = nil
        pendingPickUp = nil
        forgetCursorMove()
        lastSpaceTap = nil
        onFeedback?(.delete)
        defer { publish() }
        let stop = fullStop
        fullStop = nil
        if word == nil, let stop, backspaceAfterFullStop(stop) { return }
        if var w = word {
            if let raw = w.raw {
                guard !raw.isEmpty else { word = nil; wordBefore = nil; return }
                w.raw = String(raw.dropLast())
                w.documentText = String(w.documentText.dropLast())
                document?.deleteBackward()
                word = w.raw!.isEmpty ? nil : w
                if word == nil { wordBefore = nil }
                if word == nil, let used = w.recordedUse { undoUses(used) }
            } else {
                ensureDocumentShowsLiteral()
                w = word ?? w
                if !w.suffix.isEmpty {
                    w.suffix.removeLast()
                } else if !w.parts.isEmpty {
                    w.parts.removeLast()
                }
                w.documentText = String(w.documentText.dropLast())
                document?.deleteBackward()
                w.selectionLocked = false
                w.keptAsTyped = false
                w.undoneCorrection = nil
                word = (w.parts.isEmpty && w.suffix.isEmpty) ? nil : w
                if word == nil { wordBefore = nil }
                if word != nil {
                    refreshSuggestions()
                } else if let used = w.recordedUse {
                    // A word picked up again and deleted letter by letter isn't learned either.
                    undoUses(used)
                }
            }
            afterEdit()
            return
        }
        // A word picked up from the text isn't undone or picked up again: backspace just deletes.
        if let current = live, !current.word.pickedUp, contextEnds(with: current.committed + " ") {
            if revertCorrection(current.word, committed: current.committed, followedBy: " ") { return }
            // Deleting the space after a word picks the word up again.
            document?.deleteBackward()
            word = reactivated(current)
            live = nil
            livePunctuation = nil
            autoSpace = false
            if word != nil { refreshSuggestions() }
            afterEdit()
            return
        }
        live = nil
        livePunctuation = nil
        autoSpace = false
        document?.deleteBackward()
        afterEdit()
    }

    /// Backspace straight after a word the keyboard corrected (or that swipe down changed),
    /// on the space after it or, once the space is gone, on its full stop: puts the letters as
    /// typed back in place of the correction and what follows it, so an unwanted correction is
    /// one tap from undone ("tge" corrected to "the ", backspace, "tge"), as Fleksy does. The
    /// letters as typed are picked up again with their taps, selected and locked (so a space
    /// keeps them), and the other corrections stay on offer; typing on re-decodes as usual. The
    /// correction's use is taken back, and the correction is remembered as turned down for
    /// these letters once the letters are committed as typed (see `rememberRejection`), not
    /// at the undo itself, which may only be on the way to deleting the word; committing the
    /// letters then learns them at once. Nothing is remembered as turned down where the user
    /// chose the word (by a swipe or a tap). False if the text shows the letters as typed or the
    /// word was a tapped prediction, which the user chose on purpose.
    private func revertCorrection(_ w: ActiveWord, committed: String, followedBy tail: String) -> Bool {
        guard !w.isRaw, !w.picked, !w.parts.isEmpty, committed != w.literal,
              replaceBeforeCursor(committed + tail, with: w.literal) else { return false }
        if let used = w.recordedUse { undoUses(used) }
        var typed = w
        typed.undoneCorrection = w.selectionLocked
            ? nil : UndoneCorrection(letters: w.letters, correction: Self.correction(in: w, committed: committed).lowercased())
        typed.recordedUse = nil
        typed.documentText = w.literal
        typed.selected = typed.suggestions.firstIndex(of: w.literal) ?? 0
        typed.selectionLocked = true
        typed.keptAsTyped = true
        word = typed
        live = nil
        livePunctuation = nil
        autoSpace = false
        afterEdit()
        return true
    }

    /// Remembers that the user turned down `correction` for `letters`, so when the same letters
    /// (or nearly the same) have that correction as their best guess again, they are kept as
    /// typed, even where nothing is learned. Another correction for them can still be chosen.
    /// Kept in memory only, the latest `maxRejectedCorrections`. Not for a change of case only
    /// ("i" → "I").
    func rememberRejection(typed letters: String, correction: String) {
        let typed = letters.lowercased()
        let correction = correction.lowercased()
        guard !typed.isEmpty, correction != typed else { return }
        let rejection = RejectedCorrection(language: language, typed: typed, correction: correction)
        rejectedCorrections.removeAll { $0 == rejection }
        rejectedCorrections.append(rejection)
        if rejectedCorrections.count > Self.maxRejectedCorrections {
            rejectedCorrections.removeFirst(rejectedCorrections.count - Self.maxRejectedCorrections)
        }
    }

    /// Swipe left on a correction the keyboard chose turns it down at once, as undoing it and
    /// keeping the letters does. Not for a word the user chose (by a swipe, a tap or a prediction).
    private func rememberDeletedCorrection(_ current: LiveWord) {
        let w = current.word
        guard !w.isRaw, !w.picked, !w.selectionLocked, !w.parts.isEmpty, current.committed != w.literal else { return }
        rememberRejection(typed: w.letters, correction: Self.correction(in: w, committed: current.committed))
    }

    /// The correction a committed word shows, as stored (without a capital it has only for
    /// its sentence), or as in the text.
    private static func correction(in w: ActiveWord, committed: String) -> String {
        let base = w.bases.indices.contains(w.selected) ? w.bases[w.selected] : nil
        return base ?? committed
    }

    /// True if the user turned down `best` for these letters, or for letters one letter
    /// different (ignoring case).
    func correctionWasRejected(typed letters: String, best: String?) -> Bool {
        guard let best = best?.lowercased() else { return false }
        let typed = letters.lowercased()
        return rejectedCorrections.contains { rejection in
            rejection.language == language && rejection.correction == best && Self.isWithinOneEdit(rejection.typed, typed)
        }
    }

    /// True if `a` and `b` differ by at most one letter added, left out or changed.
    static func isWithinOneEdit(_ a: String, _ b: String) -> Bool {
        let x = Array(a), y = Array(b)
        guard abs(x.count - y.count) <= 1 else { return false }
        var i = 0, j = 0, edits = 0
        while i < x.count, j < y.count {
            if x[i] == y[j] {
                i += 1
                j += 1
                continue
            }
            edits += 1
            if edits > 1 { return false }
            if x.count > y.count {
                i += 1
            } else if x.count < y.count {
                j += 1
            } else {
                i += 1
                j += 1
            }
        }
        return edits + (x.count - i) + (y.count - j) <= 1
    }

    /// Backspace straight after an automatic ". " takes away only the space, so the full stop
    /// stays and an address can be typed on ("google." then "com"). A second backspace takes the
    /// full stop away and picks the word up again, as deleting the space after a word does.
    /// Returns false if the text no longer matches, for the usual backspace to handle.
    private func backspaceAfterFullStop(_ stop: FullStop) -> Bool {
        if !stop.spaceRemoved, livePunctuation?.mark == ".", contextEnds(with: stop.committed + ". ") {
            document?.deleteBackward()
            live = nil
            livePunctuation = nil
            autoSpace = false
            var kept = stop
            kept.spaceRemoved = true
            fullStop = kept
            afterEdit()
            return true
        }
        if stop.spaceRemoved, contextEnds(with: stop.committed + ".") {
            if revertCorrection(stop.word, committed: stop.committed, followedBy: ".") { return true }
            document?.deleteBackward()
            live = nil
            livePunctuation = nil
            autoSpace = false
            word = reactivated(LiveWord(word: stop.word, committed: stop.committed))
            if word != nil { refreshSuggestions() }
            afterEdit()
            return true
        }
        return false
    }

    /// Letters or symbols typed straight after "word." (backspace took the automatic space
    /// away): the word and its full stop become the start of an address, put back as typed (an
    /// address is never autocorrected) and no longer counted as a use of the word.
    private func continueAddress() {
        guard let stop = fullStop, stop.spaceRemoved, word == nil else { return }
        fullStop = nil
        guard contextEnds(with: stop.committed + ".") else { return }
        var w = stop.word
        // A word the user chose by swiping or tapping stays; otherwise the letters as typed come
        // back, since an autocorrected word is unlikely to be part of an address.
        let typed = (w.selectionLocked ? w.documentText : w.literal) + "."
        guard replaceBeforeCursor(stop.committed + ".", with: typed) else { return }
        if let used = w.recordedUse { undoUses(used) }
        w.recordedUse = nil
        w.raw = typed
        w.documentText = typed
        w.suggestions = [typed]
        w.bases = [nil]
        w.selected = 0
        live = nil
        livePunctuation = nil
        autoSpace = false
        word = w
    }

    public func shiftTapped() {
        pendingAdd = nil
        pendingPickUp = nil
        let now = clock()
        lastSpaceTap = nil
        onFeedback?(.keyTap)
        if shift == .capsLock {
            shift = .off
        } else if let last = lastShiftTap, now - last <= Self.capsLockInterval {
            shift = .capsLock
        } else {
            shift = shift == .off ? .on : .off
        }
        shiftIsAuto = false
        lastShiftTap = now
        publish()
    }

    // MARK: Gestures

    public func swipe(_ direction: SwipeDirection) {
        lastSpaceTap = nil
        let armed = pendingAdd
        pendingAdd = nil
        pendingPickUp = nil
        let stop = fullStop
        fullStop = nil
        let awaiting = wordAwaitingDelete
        wordAwaitingDelete = nil
        onFeedback?(.gesture)
        // Swipes down and up read the word before the cursor, so they wait for the host to show
        // a cursor move; the others edit the text, after which the engine's own checks apply.
        if direction == .left || direction == .right { forgetCursorMove() }
        // A swipe that changes the word before "word. " keeps the full stop's state, moved to
        // the new word (see `replaceLiveWord`).
        if direction == .down || direction == .up, wordBeforePunctuation() != nil { fullStop = stop }
        switch direction {
        case .right: acceptWord()
        case .left:
            if !deleteAwaitingWord(awaiting) && !deleteWordBeforePunctuation() && !deleteWordBeforeFullStop(stop) { deleteWord() }
        case .down: cycle(by: 1)
        case .up: cycle(by: -1, armed: armed)
        }
        publish()
    }

    /// Picks a suggestion by tapping it in the suggestion bar.
    public func selectSuggestion(at index: Int) {
        pendingAdd = nil
        pendingPickUp = nil
        lastSpaceTap = nil
        let stop = fullStop
        fullStop = nil
        onFeedback?(.keyTap)
        defer { publish() }
        if let w = word, let previous = wordBeforeWordInProgress() {
            // The row shows the word before the one in progress (see `publish`).
            guard previous.word.suggestions.indices.contains(index), hostAllowsEditAfterCursorMove() else { return }
            forgetCursorMove()
            replaceLiveWord(previous, with: index, before: w.documentText)
        } else if var w = word, !w.isRaw, w.suggestions.indices.contains(index) {
            forgetCursorMove()
            w.selected = index
            w.selectionLocked = true
            w.keptAsTyped = index == 0
            word = w
            commitWord(trailingSpace: true)
            afterEdit()
        } else if let current = live, current.word.suggestions.indices.contains(index) {
            // As for a swipe, a word read from the text after a space-bar move is only changed
            // while the host still shows where the move left the cursor; otherwise nothing
            // changes and the move is kept.
            guard hostAllowsEditAfterCursorMove() else { return }
            forgetCursorMove()
            replaceLiveWord(current, with: index)
        } else if case let (punctuation, previous)? = wordBeforePunctuation() {
            fullStop = stop
            guard previous.word.suggestions.indices.contains(index), hostAllowsEditAfterCursorMove() else { return }
            forgetCursorMove()
            replaceLiveWord(previous, with: index, punctuation: punctuation)
        } else if livePunctuation != nil, Self.punctuationCycle.indices.contains(index) {
            forgetCursorMove()
            replaceLivePunctuation(with: Self.punctuationCycle[index])
        }
        // A tap that changes nothing keeps the move, so a host still catching up isn't read.
    }

    /// Types a prediction from the top row and a space. A word in progress is replaced by it.
    /// The word then stays live, so swipes can still change it.
    public func selectPrediction(at index: Int) {
        let shown = state.predictions
        guard shown.indices.contains(index),
              let prediction = currentPredictions().first(where: { $0.shown == shown[index] }) else { return }
        lastSpaceTap = nil
        pendingAdd = nil
        pendingPickUp = nil
        forgetCursorMove()
        fullStop = nil
        onFeedback?(.keyTap)
        defer { publish() }
        if var w = word {
            guard !w.isRaw else { return }
            if let existing = w.suggestions.firstIndex(of: prediction.shown) {
                w.selected = existing
            } else {
                w.suggestions.append(prediction.shown)
                w.bases.append(prediction.stored)
                w.selected = w.suggestions.count - 1
            }
            w.selectionLocked = true
            w.picked = true
            word = w
            commitWord(trailingSpace: true)
            afterEdit()
            return
        }
        guard canPredictNextWord() else { return }
        live = nil
        livePunctuation = nil
        autoSpace = false
        let text = prediction.shown
        if shift == .on {
            shift = .off
            shiftIsAuto = false
        }
        document?.insertText(text)
        // A word made of its own letters, already in the text, so committing it only adds the
        // space and learns it, and swipes can change it like any other word.
        var w = ActiveWord()
        for c in text {
            if Self.wordJoiners.contains(c) {
                w.parts.append(Part(text: String(c), input: nil))
            } else {
                w.parts.append(Part(text: String(c), input: .letter(Character(c.lowercased()))))
            }
        }
        w.documentText = text
        w.suggestions = [text]
        w.bases = [prediction.stored]
        w.selected = 0
        w.selectionLocked = true
        word = w
        // Offers the usual alternatives for swipes; the selection stays on the prediction,
        // which is the letters as typed.
        refreshSuggestions()
        if var refreshed = word, refreshed.bases.indices.contains(refreshed.selected), refreshed.bases[refreshed.selected] == nil {
            // Learn the word as stored, not with a capital it only has for this sentence.
            refreshed.bases[refreshed.selected] = prediction.stored
            word = refreshed
        }
        commitWord(trailingSpace: true)
        afterEdit()
    }

    /// The space bar went into cursor mode: the word in progress is left as typed.
    public func beginCursorMovement() {
        resetWordState()
        // A new drag after one that lost the cursor plans afresh from what the host shows if the
        // host has settled since (`hostShowsCursorMove`); a host still catching up may show a
        // place the cursor has left, so until then the new drag is lost too.
        if cursorMove?.isLost == true { _ = hostShowsCursorMove() }
        isMovingCursor = true
        dragTrail = CursorMove.Trail()
        publish()
    }

    /// The space bar let go of the cursor: if it stopped right after a word, that word's
    /// corrections are shown, so a swipe can change it.
    public func endCursorMovement() {
        isMovingCursor = false
        dragTrail = CursorMove.Trail()
        // A lost cursor's wait for the host to settle starts no earlier than now, even if the
        // finger was held still and the host showed the same thing all that time.
        if cursorMove?.isLost == true {
            cursorMove?.settledView = nil
            cursorMove?.settledSince = clock()
        }
        // What the host shows as the drag ends is the last thing seen before; anything else it
        // reports from now on that isn't on the way is a fresh report (`hostShowsCursorMove`).
        _ = hostShowsCursorMove()
        cursorMove?.dragEnded = true
        if cursorMove?.isLost == true { cursorMove?.settledSince = clock() }
        // A host that hasn't shown the last move yet still shares the text from before it (or
        // from part way), so nothing is read from that (`wordBeforeCursor`); the word is shown
        // when the host reports the move (`documentDidChange`).
        if word == nil, live == nil, livePunctuation == nil { previewWordBeforeCursor() }
        afterEdit()
        publish()
    }

    /// Moves the cursor by `characters` (negative is left), leaving the word in progress as typed.
    /// While the host may still be catching up with the moves before it (`CursorMove`), the move
    /// starts from where the engine expects them to have left the cursor (not known, if a move
    /// went past what the host shared), and otherwise from what the host shows.
    ///
    /// Each place of the run is kept with its offset in characters from where the run started,
    /// so a place reached again counts as the same place however the host cuts its context. The
    /// offsets hold while the host shows the moves or lags behind them; anything else the host
    /// shows is the user moving the cursor, and the run's places are then of unknown offset.
    /// Once a move's start or end isn't known, the cursor is lost (`CursorMove.isLost`): every
    /// later move of the run starts from an unknown place, whatever the host shows.
    public func moveCursor(by characters: Int) {
        guard characters != 0, let document else { return }
        resetWordState()
        let accepted = shownCursorMove
        shownCursorMove = nil
        let shown = shownContext(of: document)
        var start = CursorMove.start(from: shown)
        var startOffset: Int?
        var trail = dragTrail
        if let move = cursorMove, move.isLost {
            // Where the cursor is isn't known, and nothing the host shows says (`isLost`).
            start = (nil, "")
            trail = move.trail
        } else if let move = cursorMove, !move.isShown(in: shown), move.isOnTheWay(shown) || move.trail.overflowed {
            // The host lags (or shows something a long drag's trail may no longer hold).
            let exact = move.isOnTheWay(shown) ? move.exact : nil
            start = exact.map { ($0.before, $0.after) } ?? (nil, "")
            startOffset = exact == nil ? nil : move.offset
            trail = move.trail
        } else {
            // A host showing the last move, or the place the drag was last shown at, is at that
            // place; anything else is the user moving the cursor somewhere.
            if let move = cursorMove {
                startOffset = move.isShown(in: shown) ? move.offset : nil
            } else if let accepted, accepted.isAsShown(shown) {
                startOffset = accepted.offset
            }
            if startOffset == nil {
                trail.forgetOffsets()
                startOffset = 0
            }
            if let before = start.before {
                trail.append(CursorMove.Point(
                    expected: CursorMove.Expected(before: before, after: start.after), offset: startOffset, isSeen: true
                ))
            }
        }
        let plan = CursorMove.plan(characters: characters, before: start.before, after: start.after)
        document.adjustTextPosition(byCharacterOffset: plan.units)
        // The place is known only if the move stayed within what the host shared; once it
        // isn't, the cursor is lost until the run ends (`CursorMove.isLost`).
        let isExact = CursorMove.exact(plan.expected) != nil
        let offset = isExact ? startOffset.map { $0 + characters } : nil
        var move = CursorMove(
            expected: plan.expected, offset: offset, trail: trail, until: clock() + Self.pickUpWaitInterval,
            lastSeen: shownContext(of: document), isLost: !isExact || cursorMove?.isLost == true
        )
        if move.isLost { _ = move.hasSettled(on: shownContext(of: document), at: clock(), after: Self.lostSettleInterval) }
        cursorMove = move
        if isMovingCursor { dragTrail = move.trail }
        afterEdit()
        publish()
    }

    /// Whether the host's context shows where the space bar last moved the cursor, so a word may
    /// be read from it. Until it does, the host is taken to still share the text from before the
    /// move, or from part way through it, and nothing is read. Once the drag has ended, a fresh
    /// report (`CursorMove.isFresh`: the user moving the cursor, or the host at last catching
    /// up) is read, unless the drag's trail has lost places (`Trail.overflowed`). If the host
    /// hasn't shown the move after `pickUpWaitInterval`, anything it shows that is still on the
    /// way, or the last thing it showed until then, is never read; any fresh report is, and so
    /// is anything else that agrees with the move even if another place of the drag agrees with
    /// it too (`isShownAfterWait`; the text is then changed only once `ShownCursorMove` allows).
    ///
    /// While the cursor is lost (`CursorMove.isLost`) nothing the host shows is read, until the
    /// drag has ended and the host has shown just the same thing for `lostSettleInterval`; that
    /// is then read as a fresh report.
    ///
    /// While the drag's trail has lost places (`Trail.overflowed`), a context that shows the move
    /// may be a stale report of a place no longer held, so the word is shown but the text isn't
    /// changed until `pickUpWaitInterval` after the move (`ShownCursorMove.heldUntil`).
    private func hostShowsCursorMove() -> Bool {
        guard var move = cursorMove, let document else { return true }
        let shown = shownContext(of: document)
        if move.isLost {
            let settled = move.hasSettled(on: shown, at: clock(), after: Self.lostSettleInterval)
            guard settled, !isMovingCursor else {
                cursorMove = move
                return false
            }
            cursorMove = nil
            shownCursorMove = nil
            return true
        }
        if !move.isShown(in: shown) {
            if clock() <= move.until {
                guard move.dragEnded, !move.trail.overflowed, move.isFresh(shown) else {
                    cursorMove?.lastSeen = shown
                    return false
                }
            } else if !move.isFresh(shown), !move.isShownAfterWait(shown) {
                return false
            }
        }
        cursorMove = nil
        shownCursorMove = ShownCursorMove(move, shown: shown, until: clock() + Self.shownMoveInterval)
        if move.trail.overflowed { shownCursorMove?.heldUntil = move.until }
        return true
    }

    /// Whether the text may be changed in place after a space-bar move: the host has shown the
    /// move and, for `shownMoveInterval` after, still shows just what it showed then (or what the
    /// engine's own change left), which no earlier point of the drag agrees with, and not before
    /// `ShownCursorMove.heldUntil`. Checked when the text is about to change, since a host may
    /// report a stale context after the move.
    private func hostAllowsEditAfterCursorMove() -> Bool {
        guard cursorMove == nil else { return false }
        guard let shownMove = shownCursorMove, let document else { return true }
        if let held = shownMove.heldUntil, clock() <= held { return false }
        if clock() > shownMove.until {
            shownCursorMove = nil
            return true
        }
        return shownMove.allowsEdit(shownContext(of: document))
    }

    /// Forgets the space bar's last move: the user typed, tapped a key or swiped left or right,
    /// or the field changed.
    private func forgetCursorMove() {
        cursorMove = nil
        shownCursorMove = nil
        dragTrail = CursorMove.Trail()
    }

    /// Notes the field `document` now shows and says whether it is another one than before. A
    /// host may leave out its identifier some of the time (on a device, while the keyboard
    /// first loads), so a missing identifier says nothing about the field, and one that turns
    /// up for a field known so far only by its traits names the same field while those traits
    /// still match.
    private func isAnotherField(_ document: any TextDocument) -> Bool {
        let now = FieldKey(document)
        switch (contextField, now) {
        case (.identifier, .traits):
            return false
        case (.traits, .identifier):
            let traits = document.traits
            let sameTraits = contextField == .traits(traits.keyboardType, traits.contentType, isSecureEntry: traits.isSecureEntry)
            contextField = now
            return !sameTraits
        default:
            defer { contextField = now }
            return now != contextField
        }
    }

    private func shownContext(of document: any TextDocument) -> CursorMove.Context {
        CursorMove.Context(before: document.documentContextBeforeInput, after: document.documentContextAfterInput)
    }

    /// Call from the input view controller's `textDidChange` and `selectionDidChange`. Forgets
    /// the word in progress if the text no longer matches what the engine last did. When the
    /// user has moved the cursor to just after a word, shows that word's corrections.
    public func documentDidChange() {
        guard let document else { return }
        if isAnotherField(document) {
            // Another field, which a host may move to without the keyboard being set up again
            // (`setDocument`): nothing about the word, the cursor or how much context the host
            // shares carries over, and words committed there can't vouch for where a word
            // starts here.
            resetWordState()
            forgetCursorMove()
            longestContext = (0, 0)
            recentCommits = []
            pickUpCache = nil
        }
        noteContextLength()
        // Notes whether the host now shows the space bar's last move.
        let wasLost = cursorMove?.isLost == true
        _ = hostShowsCursorMove()
        // The host has settled after a move that lost the cursor: what it shows is read as if
        // the user had moved the cursor there.
        let settled = wasLost && cursorMove == nil
        // The user moved the cursor since the host showed it: the text may be changed there.
        if let shownMove = shownCursorMove, shownMove.isUserMove(shownContext(of: document)) { shownCursorMove = nil }
        if let pending = pendingPickUp {
            let expired = clock() > pending.until
            if !expired, finishPendingPickUp() {
                publish()
                return
            }
            // Still the text from before the cursor moved: wait a moment for the host to catch up.
            if !expired, document.documentContextBeforeInput == pending.contextBefore {
                publish()
                return
            }
            pendingPickUp = nil
        }
        let hasState = word != nil || live != nil || livePunctuation != nil || autoSpace || fullStop != nil || wordAwaitingDelete != nil
        // The user (or the app) changed the text or moved the cursor, rather than the host
        // reporting the engine's own edit.
        var changedElsewhere = false
        if !hasState {
            changedElsewhere = document.documentContextBeforeInput != lastEditContext
                || (document.documentContextAfterInput ?? "") != (expectedAfterContext ?? "")
        }
        if hasState {
            var consistent = true
            if let selected = document.selectedText, !selected.isEmpty { consistent = false }
            if document.documentContextBeforeInput == nil { consistent = false }
            if let expected = expectedSuffix, !contextEnds(with: expected) { consistent = false }
            // Hosts often give no after-context at the end of the text, so nil counts as empty.
            if (document.documentContextAfterInput ?? "") != (expectedAfterContext ?? "") { consistent = false }
            // After punctuation, the text before the cursor must be just as the engine left it.
            if word == nil, live == nil, let punctuation = livePunctuation, document.documentContextBeforeInput != punctuation.context {
                consistent = false
            }
            if !consistent {
                resetWordState()
                changedElsewhere = true
            }
        }
        if changedElsewhere || settled, !isMovingCursor { previewWordBeforeCursor() }
        updateAutoShift()
        publish()
    }

    // MARK: Word handling

    private var traits: TextFieldTraits { document?.traits ?? TextFieldTraits() }

    private static let wordJoiners: Set<Character> = ["'", "\u{2019}", "-"]
    private static let closingCharacters: Set<Character> = [")", "]", "}", "\u{201D}", "\u{00BB}"]
    private static let openingCharacters: Set<Character> = ["(", "[", "{", "\"", "'", "\u{201C}", "\u{2018}", "\u{00AB}", "\u{201E}", "-", "\u{2014}", "\u{2013}"]

    private func resetWordState() {
        pendingAdd = nil
        pendingPickUp = nil
        word = nil
        wordBefore = nil
        live = nil
        livePunctuation = nil
        fullStop = nil
        wordAwaitingDelete = nil
        lastCommitted = nil
        autoSpace = false
    }

    private func appendLetter(_ letter: String, input: DecoderInput, isAlternate: Bool) {
        let previous = live
        live = nil
        livePunctuation = nil
        autoSpace = false
        let capital = shift != .off
        let text = capital ? letter.uppercased() : letter
        let autoCapitalised = capital && shift == .on && shiftIsAuto
        if shift == .on {
            shift = .off
            shiftIsAuto = false
        }

        if word == nil { continueAddress() }
        fullStop = nil
        if word == nil {
            word = startWord()
            wordBefore = word?.attachedPrefix.isEmpty == true ? liveWordBeforeNewWord(previous) : nil
        }
        guard var w = word else { return }
        if w.isRaw || !w.suffix.isEmpty {
            appendRaw(text, recordPart: Part(text: text, input: input, autoCapitalised: autoCapitalised, isAlternate: isAlternate))
            afterEdit()
            return
        }
        ensureDocumentShowsLiteral()
        w = word ?? w
        w.parts.append(Part(text: text, input: input, autoCapitalised: autoCapitalised, isAlternate: isAlternate))
        w.documentText += text
        w.selectionLocked = false
        w.keptAsTyped = false
        w.undoneCorrection = nil
        word = w
        document?.insertText(text)
        refreshSuggestions()
        afterEdit()
    }

    /// A new token. If the cursor sits right after other non-space text, the new letters join it
    /// and are kept as typed.
    private func startWord() -> ActiveWord {
        var w = ActiveWord()
        let context = document?.documentContextBeforeInput ?? ""
        let token = String(context.reversed().prefix { !$0.isWhitespace }.reversed())
        if !token.isEmpty && !token.allSatisfy({ Self.openingCharacters.contains($0) }) {
            w.raw = ""
            w.attachedPrefix = token
        }
        return w
    }

    /// Adds text to the token exactly as typed, turning it into a raw token if it wasn't one.
    private func appendRaw(_ text: String, recordPart: Part? = nil) {
        guard var w = word else { insertPlain(text); return }
        if !w.isRaw {
            ensureDocumentShowsLiteral()
            w = word ?? w
            w.raw = w.literal
        }
        if let recordPart { w.parts.append(recordPart) }
        w.raw! += text
        w.documentText += text
        w.selectionLocked = false
        document?.insertText(text)
        // An address typed at the start of a sentence shouldn't keep its automatic capital.
        // Abbreviations made of single letters ("E.g.", "U.S.") keep it.
        if w.firstLetterAutoCapitalised, looksLikeAddress(w.attachedPrefix + w.raw!), !Self.isAbbreviation(w.attachedPrefix + w.raw!),
           let first = w.raw!.first {
            let fixed = first.lowercased() + w.raw!.dropFirst()
            if fixed != w.raw!, replaceBeforeCursor(w.documentText, with: fixed) {
                w.raw = fixed
                w.documentText = fixed
            }
            w.parts[0].autoCapitalised = false
        }
        w.suggestions = [w.raw!]
        w.bases = [nil]
        w.selected = 0
        word = w
        autoSpace = false
    }

    private func insertLiteralText(_ text: String) {
        if word != nil { appendRaw(text) } else { insertPlain(text) }
        afterEdit()
    }

    private func insertPlain(_ text: String) {
        live = nil
        livePunctuation = nil
        document?.insertText(text)
        autoSpace = false
        afterEdit()
    }

    private func insertPunctuation(_ mark: String) {
        if traits.isLiteral {
            if word != nil { appendRaw(mark) } else { insertPlain(mark) }
            afterEdit()
            return
        }
        if var w = word {
            if w.isRaw || !w.suffix.isEmpty && !(mark == "." && w.suffix.allSatisfy { $0 == "." }) {
                appendRaw(mark)
            } else if mark == ".", fullStopEndsWord(w) {
                // A sentence ends here: accept the word and add the space now. Backspace takes the
                // space away again if this is really an address.
                commitWord(trailingSpace: false)
                let committed = lastCommitted
                lastCommitted = nil
                document?.insertText(". ")
                live = nil
                livePunctuation = LivePunctuation(mark: ".", word: punctuated(committed, by: "."))
                autoSpace = true
                if let committed, contextEnds(with: committed.committed + ". ") {
                    fullStop = FullStop(word: committed.word, committed: committed.committed)
                }
            } else if mark == "." || mark == ":" {
                // Inside a token: keep it as typed for now; it may be an address.
                ensureDocumentShowsLiteral()
                w = word ?? w
                w.suffix += mark
                w.documentText += mark
                w.selectionLocked = false
                w.keptAsTyped = false
                word = w
                document?.insertText(mark)
                refreshSuggestions()
            } else {
                commitWord(trailingSpace: false)
                let committed = lastCommitted
                lastCommitted = nil
                document?.insertText(mark + " ")
                live = nil
                livePunctuation = LivePunctuation(mark: mark, word: punctuated(committed, by: mark))
                autoSpace = true
            }
            afterEdit()
            return
        }
        if autoSpace, contextEnds(with: " ") {
            let previous = live
            document?.deleteBackward()
            document?.insertText(mark + " ")
            live = nil
            livePunctuation = LivePunctuation(mark: mark, word: punctuated(previous, by: mark))
            autoSpace = true
            if mark == ".", settings.spaceAfterFullStop, let previous, contextEnds(with: previous.committed + ". ") {
                fullStop = FullStop(word: previous.word, committed: previous.committed)
            }
            afterEdit()
            return
        }
        let context = document?.documentContextBeforeInput ?? ""
        let token = String(context.reversed().prefix { !$0.isWhitespace }.reversed())
        // No automatic space after digits for "." ":" and "," either ("3.5", "3,5", "1,000").
        if !token.isEmpty, !looksLikeAddress(token), mark != ".", mark != ":",
           let last = token.last, last.isLetter || (last.isNumber && mark != ",") {
            document?.insertText(mark + " ")
            live = nil
            livePunctuation = LivePunctuation(mark: mark)
            autoSpace = true
        } else {
            insertPlain(mark)
        }
        afterEdit()
    }

    /// A full stop typed straight after a word ends the sentence (with a space) rather than
    /// staying inside the token, unless that is turned off, the token already looks like an
    /// address ("www." included) or it is a single letter, so abbreviations such as "e.g.",
    /// "a.m." and "U.S." type straight through. Literal fields never get here.
    private func fullStopEndsWord(_ w: ActiveWord) -> Bool {
        settings.spaceAfterFullStop
            && !w.isRaw
            && w.suffix.isEmpty
            && w.parts.filter({ $0.input != nil }).count >= 2
            && !looksLikeAddress(w.attachedPrefix + w.literal + ".")
    }

    private func insertClosing(_ text: String) {
        if let w = word {
            if w.isRaw { appendRaw(text); afterEdit(); return }
            commitWord(trailingSpace: false)
            insertPlain(text)
            return
        }
        if autoSpace, contextEnds(with: " ") {
            document?.deleteBackward()
            document?.insertText(text + " ")
            live = nil
            livePunctuation = nil
            autoSpace = true
            afterEdit()
            return
        }
        insertPlain(text)
    }

    /// Swipe right: accept the word in progress, or add a space.
    private func acceptWord() {
        if word != nil {
            commitWord(trailingSpace: true)
        } else {
            live = nil
            livePunctuation = nil
            document?.insertText(" ")
            autoSpace = false
        }
        afterEdit()
    }

    /// The word just committed, to remember with the punctuation typed after it.
    private func punctuated(_ committed: LiveWord?, by mark: String) -> LiveWord? {
        guard let committed, contextEnds(with: committed.committed + mark + " ") else { return nil }
        return committed
    }

    /// The punctuation just typed and the word before it ("Sam! "), while the text still ends
    /// with them: swipes then change the word, not the mark. Nil when no word comes before the
    /// mark, or in fields where words aren't changed.
    private func wordBeforePunctuation() -> (LivePunctuation, LiveWord)? {
        guard word == nil, live == nil, let punctuation = livePunctuation, let previous = punctuation.word,
              !previous.word.suggestions.isEmpty, !traits.isSensitive, !traits.isLiteral,
              contextEnds(with: previous.committed + punctuation.mark + " ") else { return nil }
        return (punctuation, previous)
    }

    /// Swipe left straight after a word and the punctuation the keyboard typed after it ("word, ",
    /// "word. ", also after swipe-down changed the mark): deletes just the punctuation and its
    /// space, leaving the word for the next swipe (see `deleteAwaitingWord`). False if that isn't
    /// the case.
    private func deleteWordBeforePunctuation() -> Bool {
        guard word == nil, autoSpace, let punctuation = livePunctuation, let committed = punctuation.word else { return false }
        let tail = punctuation.mark + " "
        guard contextEnds(with: committed.committed + tail) else { return false }
        for _ in 0..<tail.count { document?.deleteBackward() }
        live = nil
        livePunctuation = nil
        autoSpace = false
        afterEdit()
        wordAwaitingDelete = AwaitingDelete(word: committed, context: document?.documentContextBeforeInput)
        return true
    }

    /// Swipe left straight after "word." (backspace took the automatic space away): deletes just
    /// the full stop, leaving the word for the next swipe (see `deleteAwaitingWord`). False if
    /// that isn't the case.
    private func deleteWordBeforeFullStop(_ stop: FullStop?) -> Bool {
        guard word == nil, let stop, stop.spaceRemoved else { return false }
        guard contextEnds(with: stop.committed + ".") else { return false }
        document?.deleteBackward()
        live = nil
        livePunctuation = nil
        autoSpace = false
        afterEdit()
        wordAwaitingDelete = AwaitingDelete(word: LiveWord(word: stop.word, committed: stop.committed), context: document?.documentContextBeforeInput)
        return true
    }

    /// Swipe left straight after an earlier swipe took a word's punctuation away: deletes the word
    /// as committed (both words of a split) and takes back its use. False if the text has changed
    /// since, so an ordinary word delete happens instead.
    private func deleteAwaitingWord(_ awaiting: AwaitingDelete?) -> Bool {
        guard word == nil, let awaiting, let context = document?.documentContextBeforeInput, context == awaiting.context,
              contextEnds(with: awaiting.word.committed) else { return false }
        for _ in 0..<awaiting.word.committed.count { document?.deleteBackward() }
        if let used = awaiting.word.word.recordedUse { undoUses(used) }
        rememberDeletedCorrection(awaiting.word)
        live = nil
        livePunctuation = nil
        autoSpace = false
        afterEdit()
        return true
    }

    /// Swipe left: delete the word in progress, or the previous word and the space after it.
    private func deleteWord() {
        defer { afterEdit() }
        if let w = word {
            if contextEnds(with: w.documentText) || document?.documentContextBeforeInput == nil {
                for _ in 0..<w.documentText.count { document?.deleteBackward() }
                // A committed word picked up again (by deleting its space) and now deleted isn't
                // learned either.
                if let used = w.recordedUse { undoUses(used) }
            }
            word = nil
            wordBefore = nil
            autoSpace = false
            return
        }
        // Deleting the word just committed takes back its use, so a wrong correction swiped
        // away isn't learned (and made more likely next time).
        if let current = live, contextEnds(with: current.committed + current.tail) {
            if let used = current.word.recordedUse { undoUses(used) }
            rememberDeletedCorrection(current)
            if current.committed.contains(" ") {
                // Two words split from one run of taps go together, as they were typed.
                for _ in 0..<(current.committed.count + 1) { document?.deleteBackward() }
                live = nil
                livePunctuation = nil
                autoSpace = false
                return
            }
        }
        live = nil
        livePunctuation = nil
        autoSpace = false
        guard let document else { return }
        guard let context = document.documentContextBeforeInput else {
            document.deleteBackward()
            return
        }
        var chars = Array(context)
        var count = 0
        func take(while predicate: (Character) -> Bool) {
            while let last = chars.last, predicate(last) {
                chars.removeLast()
                count += 1
            }
        }
        take { $0.isWhitespace }
        take { !$0.isWhitespace && !Self.isWordCharacter($0) }
        take { Self.isWordCharacter($0) }
        for _ in 0..<count { document.deleteBackward() }
    }

    private static func isWordCharacter(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || c == "'" || c == "\u{2019}" || c == "-" || c == "_"
    }

    /// Swipe down (+1) or up (-1). `armed` is an add asked for by the swipe up before, if any.
    private func cycle(by delta: Int, armed: PendingAdd? = nil) {
        if let w = word, let previous = wordBeforeWordInProgress() {
            if delta < 0 && previous.word.selected == 0 {
                toggleUserWord(previous.word, armed: armed, refreshingWordInProgress: false)
                return
            }
            let count = previous.word.suggestions.count
            guard count > 1 else { return }
            replaceLiveWord(previous, with: (previous.word.selected + delta + count) % count, before: w.documentText)
            return
        }
        if var w = word {
            guard !w.isRaw, !w.suggestions.isEmpty else { return }
            if delta < 0 && w.selected == 0 {
                toggleUserWord(w, armed: armed)
                return
            }
            let next = (w.selected + delta + w.suggestions.count) % w.suggestions.count
            guard next != w.selected else { return }
            if replaceBeforeCursor(w.documentText, with: w.suggestions[next]) {
                w.documentText = w.suggestions[next]
                w.selected = next
                w.selectionLocked = true
                w.keptAsTyped = next == 0
                word = w
            } else {
                resetWordState()
            }
            afterEdit()
            return
        }
        if let current = live {
            // The text changed under the word: leave it alone. The next swipe picks up whatever
            // word is before the cursor now.
            guard contextEnds(with: current.committed + current.tail) else {
                resetWordState()
                return
            }
            if delta < 0 && current.word.selected == 0 {
                toggleUserWord(current.word, armed: armed)
                return
            }
            let count = current.word.suggestions.count
            guard count > 1 else { return }
            replaceLiveWord(current, with: (current.word.selected + delta + count) % count)
            return
        }
        if case let (punctuation, previous)? = wordBeforePunctuation() {
            if delta < 0 && previous.word.selected == 0 {
                toggleUserWord(previous.word, armed: armed)
                return
            }
            let count = previous.word.suggestions.count
            guard count > 1 else { return }
            replaceLiveWord(previous, with: (previous.word.selected + delta + count) % count, punctuation: punctuation)
            return
        }
        if let punctuation = livePunctuation {
            let marks = Self.punctuationCycle
            let index = marks.firstIndex(of: punctuation.mark) ?? 0
            replaceLivePunctuation(with: marks[(index + delta + marks.count) % marks.count])
            return
        }
        if !pickUp(thenCycleBy: delta) { moveToEndOfWord(thenCycleBy: delta) }
    }

    /// Swipe down or up with nothing in progress: picks up the word just before the cursor
    /// (`pickUpWordBeforeCursor`), so a word typed earlier can still be changed, as Fleksy
    /// allows. Swipe down also puts its first correction in place of it; swipe up only shows the
    /// corrections. Further swipes step through them as for a word just committed. False if
    /// there is no word to pick up.
    @discardableResult
    private func pickUp(thenCycleBy delta: Int, startingWord: String? = nil) -> Bool {
        guard let picked = pickUpWordBeforeCursor(startingWord: startingWord) else { return false }
        live = picked
        afterEdit()
        let count = picked.word.suggestions.count
        if delta > 0, count > 1 {
            replaceLiveWord(picked, with: (picked.word.selected + 1) % count)
        }
        return true
    }

    /// Puts suggestion `index` of `current` in its place. `current` is the word just before the
    /// cursor (`following` is ""), or `wordBefore`, with `following` the word in progress after
    /// it, which stays as it is.
    private func replaceLiveWord(_ current: LiveWord, with index: Int, before following: String = "", punctuation: LivePunctuation? = nil) {
        // The host may not show where the space bar left the cursor: the word stays shown, but
        // the text isn't changed.
        guard hostAllowsEditAfterCursorMove() else { return }
        let text = current.word.suggestions[index]
        let tail = (punctuation.map { $0.mark + " " } ?? current.tail) + following
        guard replaceBeforeCursor(current.committed + tail, with: text + tail), contextEnds(with: text + tail) else {
            if following.isEmpty {
                resetWordState()
            } else {
                // The text changed under the words: leave them alone, and swipes go back to the
                // word in progress.
                wordBefore = nil
            }
            return
        }
        if let document { shownCursorMove?.shown = shownContext(of: document) }
        var updated = current
        updated.word.selected = index
        updated.word.selectionLocked = true
        // The letters as typed, chosen over a correction, are kept on purpose. For a word read
        // from the text the first item is the word as it is there, so going back to it is only
        // looking; for a word committed lately it is what was typed, unless that is what the
        // text showed.
        updated.word.keptAsTyped = index == 0 && current.word.pickedUpOrigin?.text != text
        updated.word.documentText = text
        updated.word.picked = false
        updated.committed = text
        if let origin = current.word.pickedUpOrigin, text == origin.text {
            // Back to the word as it was in the text: only looking, so it counts as it did
            // before it was picked up (a word read from the text, not at all).
            if updated.word.recordedUse != origin.use {
                if let used = updated.word.recordedUse { undoUses(used) }
                if let used = origin.use { recordUses(used) }
            }
            updated.word.recordedUse = origin.use
        } else {
            // Count the word now in the text, not the one it replaced.
            updated.word.recordedUse = learn(updated.word)
        }
        rememberCommit(updated.word, as: text, replacing: current.committed)
        if var punctuation {
            // The mark stays after the changed word, and stays live.
            punctuation.word = updated
            livePunctuation = punctuation
            autoSpace = true
            // Backspace after "word. " still takes only the space, now after the new word.
            if let stop = fullStop, !stop.spaceRemoved, stop.committed == current.committed {
                fullStop = FullStop(word: updated.word, committed: text)
            }
        } else if following.isEmpty {
            live = updated
            // A word picked up from the text has whatever space the user left after it.
            if !current.word.pickedUp { autoSpace = true }
        } else {
            wordBefore = updated
            // The word in progress now follows a different word, which may change its best guess.
            refreshSuggestions()
        }
        afterEdit()
    }

    private func replaceLivePunctuation(with mark: String) {
        guard let current = livePunctuation, replaceBeforeCursor(current.mark + " ", with: mark + " ") else {
            resetWordState()
            return
        }
        livePunctuation = LivePunctuation(mark: mark, word: current.word, spaceSwallowed: current.spaceSwallowed)
        autoSpace = true
        afterEdit()
    }

    /// Swipe up on the letters as typed: add them to the user dictionary, or remove them if the
    /// user added them before. Adding takes two swipes up within `addConfirmationInterval` (the
    /// first only says so), since a tap that drifts upward can read as a swipe up; removing takes
    /// one. A word the bundled dictionary already has, and the user didn't add, is left alone.
    /// `armed` is the add a previous swipe up asked for, if any.
    /// `refreshingWordInProgress` is false when `w` is the word before the one in progress.
    private func toggleUserWord(_ w: ActiveWord, armed: PendingAdd?, refreshingWordInProgress: Bool = true) {
        // Nothing typed in a password, user name, code or card field is ever stored.
        guard !traits.isSensitive, let userDictionary = resources.userDictionary(for: language) else { return }
        let candidate = learnableForm(of: w)
        guard KeyForm.make(candidate, language: language) != nil else { return }
        let adding = !userDictionary.isAdded(candidate)
        if adding {
            if !userDictionary.isBlocked(candidate), let dictionary = decoder(for: language)?.dictionary,
               !dictionary.entries(matching: candidate, language: language).isEmpty {
                return
            }
            let now = clock()
            guard let armed, armed.word == candidate, armed.language == language, now <= armed.until else {
                pendingAdd = PendingAdd(word: candidate, language: language, until: now + Self.addConfirmationInterval)
                pendingNotice = .swipeUpAgainToAdd(candidate)
                return
            }
        }
        let notice: TypingNotice
        if userDictionary.isInMemory {
            // Without Full Access nothing is written to disk, by design; say so plainly.
            _ = adding ? userDictionary.add(candidate) : userDictionary.remove(candidate)
            notice = .wordKeptForNow(candidate, added: adding)
            onFeedback?(adding ? .wordAdded : .wordRemoved)
        } else if userDictionary.isAdded(candidate) {
            if userDictionary.remove(candidate) {
                notice = .wordRemoved(candidate)
                onFeedback?(.wordRemoved)
            } else {
                notice = .wordSaveFailed(candidate)
                onFeedback?(.gesture)
            }
        } else {
            if userDictionary.add(candidate) {
                notice = .wordAdded(candidate)
                onFeedback?(.wordAdded)
            } else {
                notice = .wordSaveFailed(candidate)
                onFeedback?(.gesture)
            }
        }
        if word != nil, refreshingWordInProgress {
            word?.selectionLocked = true
            refreshSuggestions()
        }
        pendingNotice = notice
    }

    /// The letters as typed, without an automatic capital and without trailing punctuation.
    private func learnableForm(of w: ActiveWord) -> String {
        let letters = w.letters
        guard w.firstLetterAutoCapitalised, let first = letters.first else { return letters }
        let rest = letters.dropFirst()
        // Only undo the automatic capital if the rest of the word is lowercase.
        guard rest == rest.lowercased() else { return letters }
        return first.lowercased() + rest
    }

    /// Puts the selected suggestion into the text and ends the word.
    private func commitWord(trailingSpace: Bool) {
        lastCommitted = nil
        guard var w = word else { return }
        word = nil
        wordBefore = nil
        let final = w.selectedText
        if final != w.documentText {
            guard replaceBeforeCursor(w.documentText, with: final) else {
                // The text changed under us: leave it alone, but still type the space asked for.
                resetWordState()
                if trailingSpace { document?.insertText(" ") }
                return
            }
        }
        w.documentText = final
        if trailingSpace {
            document?.insertText(" ")
            autoSpace = true
        } else {
            autoSpace = false
        }
        livePunctuation = nil
        w.recordedUse = learn(w)
        // The letters as typed, committed after undoing a correction the keyboard chose: that
        // correction is turned down for them, if they are still the letters it was for.
        if w.keptAsTyped, !w.isRaw, let undone = w.undoneCorrection, undone.letters == w.letters {
            rememberRejection(typed: w.letters, correction: undone.correction)
        }
        live = (trailingSpace && !w.isRaw) ? LiveWord(word: w, committed: final) : nil
        lastCommitted = w.isRaw ? nil : LiveWord(word: w, committed: final)
        if !w.isRaw { rememberCommit(w, as: final) }
    }

    /// Records a use of the committed word and returns what was recorded, or nil if nothing was.
    /// A word committed before (picked up again by deleting its space, or changed by a swipe)
    /// has its earlier use taken back first, so one word is never counted twice.
    ///
    /// Letters the user kept on purpose that aren't a word yet are given enough uses at once to
    /// reach `learnedWordMinimumUses`, so they are offered (as typed) from then on ("fleksy"
    /// after undoing "flesh"). Kept implicitly (no close correction), they need that many uses.
    private func learn(_ w: ActiveWord) -> RecordedUse? {
        guard let userDictionary = resources.userDictionary(for: language) else { return nil }
        var wanted: RecordedUse?
        if let base = learnedForm(of: w) {
            wanted = RecordedUse(form: base)
            // `bases[0]` is set when the letters as typed are already a word the decoder knows.
            if w.keptAsTyped, w.selected == 0, w.bases.first.flatMap({ $0 }) == nil, !base.contains(" "),
               let minimum = decoder(for: language)?.tuning.learnedWordMinimumUses {
                let ownUses = w.recordedUse?.form == base ? w.recordedUse!.count : 0
                let earlier = (userDictionary.info(for: base)?.uses ?? 0) - ownUses
                wanted?.count = max(1, minimum - earlier)
            }
        }
        if let previous = w.recordedUse {
            if previous == wanted { return previous }
            undoUses(previous)
        }
        guard let wanted else { return nil }
        recordUses(wanted)
        return wanted
    }

    /// Records the uses `learn` worked out (both words of a split), saving now and then.
    private func recordUses(_ used: RecordedUse) {
        guard let userDictionary = resources.userDictionary(for: language) else { return }
        // Two words split from one run of taps are counted as two uses, one of each word.
        for part in used.form.split(separator: " ") {
            userDictionary.recordUse(String(part), count: used.count)
            usesSinceSave += 1
        }
        if usesSinceSave >= Self.usesPerSave {
            userDictionary.save()
            usesSinceSave = 0
        }
    }

    /// The form of a committed word to count, or nil if it mustn't be learned. Never learns from
    /// address, web-search, password, user name, code, card, autocorrect-off, name or phone fields.
    /// A correction the keyboard chose that the user didn't pick isn't counted either: a wrong
    /// one the user doesn't notice ("humps") would otherwise make itself likelier each time.
    private func learnedForm(of w: ActiveWord) -> String? {
        guard settings.learnNewWords, traits.allowsLearning, !w.isRaw else { return nil }
        if w.selected != 0, !w.selectionLocked, !w.picked { return nil }
        let base: String
        if w.bases.indices.contains(w.selected), let stored = w.bases[w.selected] {
            base = stored
        } else {
            base = learnableForm(of: w)
        }
        let parts = base.split(separator: " ")
        return !parts.isEmpty && parts.allSatisfy({ KeyForm.make(String($0), language: language) != nil }) ? base : nil
    }

    /// Takes back the uses recorded by `learn` (both words of a split).
    private func undoUses(_ used: RecordedUse) {
        // A word remembered with these uses mustn't take them back a second time if it is
        // picked up from the text later.
        recentCommits.removeAll { $0.word.recordedUse == used }
        guard let userDictionary = resources.userDictionary(for: language) else { return }
        for part in used.form.split(separator: " ") { userDictionary.undoUse(String(part), count: used.count) }
    }

    /// Turns a committed word back into a word in progress (after its space is deleted).
    private func reactivated(_ current: LiveWord) -> ActiveWord? {
        if let space = current.committed.lastIndex(of: " ") {
            // Two words split from one run of taps: only the second is picked up again. The first
            // stays in the text and stays counted; the second's use moves to the word picked up.
            let second = String(current.committed[current.committed.index(after: space)...])
            var single = ActiveWord()
            single.recordedUse = current.word.recordedUse.flatMap { used in
                used.form.split(separator: " ").last.map { RecordedUse(form: String($0), count: used.count) }
            }
            return reactivated(LiveWord(word: single, committed: second))
        }
        var w = current.word
        w.documentText = current.committed
        if current.committed == w.literal {
            w.selected = 0
            w.selectionLocked = true
            return w
        }
        // The text now shows a suggestion: treat its letters as typed, each on the centre of
        // its key, so the words near them are still offered.
        var parts: [Part] = []
        var suffix = ""
        for c in current.committed {
            if c.isLetter, suffix.isEmpty {
                parts.append(Part(text: String(c), input: keyCentre(for: c) ?? .letter(Character(c.lowercased()))))
            } else if Self.wordJoiners.contains(c), suffix.isEmpty {
                parts.append(Part(text: String(c), input: nil))
            } else if c == "." || c == ":" {
                suffix.append(c)
            } else {
                return nil
            }
        }
        var fresh = ActiveWord()
        fresh.parts = parts
        fresh.suffix = suffix
        fresh.documentText = current.committed
        fresh.selectionLocked = true
        fresh.recordedUse = current.word.recordedUse
        return fresh
    }

    // MARK: Picking up a word from the text

    /// The word just before the cursor, as a word swipes can change, or nil if there isn't one
    /// to pick up. It must be letters, apostrophes and hyphens only (no digits or addresses), at
    /// most `maxPickUpLength` long, start after a space, an opening bracket or quote, or the
    /// start of the context where that is the start of the text as far as can be known
    /// (`contextStartsWord`), and be followed by the cursor or a single space and the cursor,
    /// with no letter or digit straight after the cursor. Never in sensitive or literal fields,
    /// nor with text selected.
    ///
    /// A word committed lately (`recentCommits`) comes back with its real taps and corrections,
    /// so "brownfx" corrected to "browns" offers "brownfx" again. Any other word is read from
    /// its letters, each a tap on the centre of its key (not `.letter`, which would rule out
    /// every neighbouring key), with the word as it is in the text first and selected.
    /// `startingWord` is a word already known to start where it does (`PendingPickUp.text`).
    private func pickUpWordBeforeCursor(startingWord: String? = nil) -> LiveWord? {
        guard let (text, tail) = wordBeforeCursor(startingWord: startingWord) else { return nil }
        if let recent = recentCommits.last(where: { $0.language == language && $0.text == text }),
           let index = recent.word.suggestions.firstIndex(of: text) {
            var w = recent.word
            w.selected = index
            // Two words split from these taps aren't offered for a word picked up again.
            for i in w.suggestions.indices.reversed() where i != index && w.suggestions[i].contains(" ") {
                w.suggestions.remove(at: i)
                if w.bases.indices.contains(i) { w.bases.remove(at: i) }
                if i < w.selected { w.selected -= 1 }
            }
            w.selectionLocked = true
            w.documentText = text
            w.pickedUpOrigin = PickedUpOrigin(text: text, use: w.recordedUse)
            return LiveWord(word: w, committed: text, tail: tail)
        }
        let key = PickUpKey(language: language, text: text, userRevision: userRevision)
        if let cached = pickUpCache, cached.key == key {
            return LiveWord(word: cached.word, committed: text, tail: tail)
        }
        var w = ActiveWord()
        for c in text {
            if Self.wordJoiners.contains(c) {
                w.parts.append(Part(text: String(c), input: nil))
            } else if let input = keyCentre(for: c) {
                w.parts.append(Part(text: String(c), input: input))
            } else {
                return nil
            }
        }
        w.documentText = text
        w.selectionLocked = true
        w.pickedUpOrigin = PickedUpOrigin(text: text)
        // Decode it as if it were being typed, keeping the selection on the word in the text.
        let inProgress = word
        word = w
        refreshSuggestions()
        w = word ?? w
        word = inProgress
        guard w.suggestions.first == text else { return nil }
        pickUpCache = (key, w)
        return LiveWord(word: w, committed: text, tail: tail)
    }

    /// The word just before the cursor and what follows it ("" or " "), if it may be picked up
    /// (see `pickUpWordBeforeCursor`).
    private func wordBeforeCursor(startingWord: String? = nil) -> (text: String, tail: String)? {
        guard let document, !traits.isSensitive, !traits.isLiteral, hostShowsCursorMove(),
              let context = document.documentContextBeforeInput else { return nil }
        if let selected = document.selectedText, !selected.isEmpty { return nil }
        let startsWord = contextStartsWord(context)
        return Self.pickUpWord(
            before: Substring(context), after: Substring(document.documentContextAfterInput ?? ""),
            startIsBoundary: { token in token == startingWord || startsWord(token) }
        )
    }

    /// Whether a word reaching the very start of `context` starts there. A host may cut the
    /// context short in the middle of a word ("I like browns" shared as "owns"), so only if the
    /// context is shorter than the longest the host has shared in this field, counted both in
    /// characters and in UTF-16 units (so not cut at its limit, whichever it counts in), or
    /// everything from the start of the context to the word's end is a word the keyboard
    /// committed lately, exactly.
    private func contextStartsWord(_ context: String) -> (String) -> Bool {
        let whole = context.count < longestContext.characters && context.utf16.count < longestContext.utf16
        let recent = recentCommits.filter { $0.language == language }.map(\.text)
        return { token in whole || recent.contains(token) }
    }

    /// Remembers how much text before the cursor the host shares (`longestContext`).
    private func noteContextLength() {
        let context = document?.documentContextBeforeInput ?? ""
        longestContext = (max(longestContext.characters, context.count), max(longestContext.utf16, context.utf16.count))
    }

    /// The word at the end of `context` that may be picked up, and the space after it, if any.
    /// `after` is the text after the cursor. `startIsBoundary` says whether a word reaching the
    /// start of the context really starts there, given everything from the start of the context
    /// to the end of the word.
    static func pickUpWord(before context: Substring, after: Substring, startIsBoundary: (String) -> Bool = { _ in true }) -> (text: String, tail: String)? {
        var rest = context
        var tail = ""
        if rest.last == " " {
            tail = " "
            rest = rest.dropLast()
        }
        var text = String(rest.reversed().prefix { $0.isLetter || Self.wordJoiners.contains($0) }.reversed())
        // Glued to a digit, a full stop or other symbols: part of a number or an address.
        if let start = rest.dropLast(text.count).last, !start.isWhitespace, !Self.openingCharacters.contains(start) { return nil }
        // At the start of the context, which may be cut short in the middle of a word.
        if text.count == rest.count, !startIsBoundary(text) { return nil }
        // Apostrophes and hyphens before the word are quotes or dashes.
        while let first = text.first, Self.wordJoiners.contains(first) {
            guard Self.openingCharacters.contains(first) else { return nil }
            text.removeFirst()
        }
        guard let first = text.first, first.isLetter, let last = text.last, last.isLetter,
              text.count <= Self.maxPickUpLength, !Self.looksLikeAddress(text) else { return nil }
        if let next = after.first, next.isLetter || next.isNumber || (tail.isEmpty && Self.wordJoiners.contains(next)) {
            return nil
        }
        // The start of an address ("google|.com", "me|@example.nz").
        if tail.isEmpty, Self.looksLikeAddress(text + after.prefix { !$0.isWhitespace }) { return nil }
        return (text, tail)
    }

    /// A tap on the centre of the key for `letter` (folded onto its key, so "ā" is on "a"),
    /// or nil if the layout has no such key.
    private func keyCentre(for letter: Character) -> DecoderInput? {
        guard let key = KeyForm.keyLetter(for: letter, language: language) else { return nil }
        let frame = letterFrames.first { frame in
            if case .character(let c) = frame.key.kind { return c == String(key) }
            return false
        }
        return frame.map { .point($0.centre) }
    }

    /// Remembers a word as it went into the text, with its taps and corrections, so it can be
    /// picked up again later (`pickUpWordBeforeCursor`). `replacing` is the text it replaced,
    /// which is forgotten. Only plain words, and nothing from sensitive or literal fields.
    private func rememberCommit(_ w: ActiveWord, as text: String, replacing old: String? = nil) {
        guard !traits.isSensitive, !traits.isLiteral, !w.isRaw, !text.isEmpty,
              text.allSatisfy({ $0.isLetter || Self.wordJoiners.contains($0) }) else { return }
        recentCommits.removeAll { $0.language == language && ($0.text == text || $0.text == old) }
        recentCommits.append(RecentCommit(language: language, text: text, word: w))
        if recentCommits.count > Self.maxRecentCommits {
            recentCommits.removeFirst(recentCommits.count - Self.maxRecentCommits)
        }
    }

    /// The cursor landed right after a word (the user moved it, or the space bar let go of it):
    /// shows the word's corrections without changing the text, so the user can see a swipe will
    /// change it.
    private func previewWordBeforeCursor() {
        guard word == nil, live == nil, livePunctuation == nil, let picked = pickUpWordBeforeCursor() else { return }
        live = picked
        afterEdit()
    }

    /// The word before a word that has just started (`wordBefore`): `previous`, the word just
    /// committed, if a space follows it, or else the word just before the cursor read from the
    /// text, if a space follows that. Called before the new word's first letter is typed.
    private func liveWordBeforeNewWord(_ previous: LiveWord?) -> LiveWord? {
        if let previous {
            return previous.tail == " " && contextEnds(with: previous.committed + " ") ? previous : nil
        }
        guard let picked = pickUpWordBeforeCursor(), picked.tail == " " else { return nil }
        return picked
    }

    /// `wordBefore`, while the text before the cursor still ends with it, its space and the word
    /// in progress. Nil in sensitive and literal fields, for a word glued to the text before it,
    /// and for a token that is no longer a plain word (an address or a number), where swipes
    /// change nothing, as before.
    private func wordBeforeWordInProgress() -> LiveWord? {
        guard let w = word, let previous = wordBefore, !w.isRaw, w.attachedPrefix.isEmpty, !w.documentText.isEmpty,
              !traits.isSensitive, !traits.isLiteral,
              contextEnds(with: previous.committed + previous.tail + w.documentText) else { return nil }
        return previous
    }

    /// Swipe down or up with the cursor inside a word ("bro|wns"): moves the cursor to the end
    /// of the word, then picks it up as `pickUp` does, straight away if the host already shows
    /// the move, or else when it next reports a change (`documentDidChange`). Any other input
    /// in between cancels it. The cursor stays at the end of the word.
    private func moveToEndOfWord(thenCycleBy delta: Int) {
        guard let document, !traits.isSensitive, !traits.isLiteral, hostShowsCursorMove(), hostAllowsEditAfterCursorMove(),
              let context = document.documentContextBeforeInput,
              let after = document.documentContextAfterInput,
              let last = context.last, last.isLetter, let next = after.first, next.isLetter else { return }
        if let selected = document.selectedText, !selected.isEmpty { return }
        var end = String(after.prefix { $0.isLetter || Self.wordJoiners.contains($0) })
        while let c = end.last, !c.isLetter { end.removeLast() }
        // Only move the cursor if the word at its new place can be picked up.
        guard let whole = Self.pickUpWord(
                  before: Substring(context + end), after: after.dropFirst(end.count), startIsBoundary: contextStartsWord(context)
              )?.text,
              whole.count > end.count, whole.allSatisfy({ Self.wordJoiners.contains($0) || keyCentre(for: $0) != nil }) else { return }
        pendingPickUp = PendingPickUp(delta: delta, text: whole, contextBefore: context, until: clock() + Self.pickUpWaitInterval)
        // Moved from where the host shows the space bar left the cursor; the pick-up then waits
        // for the text before the cursor to end with the whole word (`finishPendingPickUp`).
        shownCursorMove = nil
        document.adjustTextPosition(byCharacterOffset: end.utf16.count)
        afterEdit()
        finishPendingPickUp()
    }

    /// Picks up the word a swipe inside it moved the cursor to the end of, once the text before
    /// the cursor shows it. False while it doesn't yet (or there is nothing pending).
    @discardableResult
    private func finishPendingPickUp() -> Bool {
        guard let pending = pendingPickUp, let context = document?.documentContextBeforeInput,
              context.hasSuffix(pending.text), context != pending.contextBefore else { return false }
        pendingPickUp = nil
        if !pickUp(thenCycleBy: pending.delta, startingWord: pending.text) { afterEdit() }
        return true
    }

    // MARK: Suggestions

    private func decoder(for language: KeyboardLanguage) -> SpatialDecoder? {
        if let existing = decoders[language] { return existing }
        guard !missingDictionaries.contains(language) else { return nil }
        guard let dictionary = resources.dictionary(for: language) else {
            missingDictionaries.insert(language)
            return nil
        }
        let decoder = SpatialDecoder(dictionary: dictionary, language: language)
        decoders[language] = decoder
        return decoder
    }

    private func refreshSuggestions() {
        guard var w = word, !w.isRaw else { return }
        let literal = w.literal
        var suggestions = [literal]
        var bases: [String?] = [nil]
        var bestIndex: Int?

        let inputs = w.parts.compactMap(\.input)
        // Sensitive fields get no suggestions at all, so nothing learned is ever offered there.
        if !traits.isSensitive, let decoder = decoder(for: language), !inputs.isEmpty, !letterFrames.isEmpty || inputs.allSatisfy({ if case .letter = $0 { true } else { false } }) {
            if let userDictionary = resources.userDictionary(for: language) {
                decoder.applyUserDictionary(userDictionary.snapshot)
            }
            let context = contextScorer(for: w)
            var candidates = decoder.decode(inputs, keyFrames: letterFrames, maxResults: Self.maxSuggestions, contextScore: context)
            if let split = splitCandidate(for: w, inputs: inputs, best: candidates.first, decoder: decoder, context: context) {
                // Ranked with the single words by score, so it is chosen only when it beats them all.
                candidates.insert(split, at: candidates.firstIndex { $0.score < split.score } ?? candidates.count)
            }
            // Only a word the taps nearly spell is chosen for the user; frequency, context and
            // learned words rank the candidates but can't make a far-off word the choice. Those
            // close enough come first, in score order; if none is, the letters as typed stay
            // selected and the best guess is one swipe down (once the word is committed, if a
            // word comes before it: see `wordBefore`).
            let budget = Self.correctionBudget(forTaps: inputs.count)
            let withinBudget = candidates.filter { $0.typingCost <= budget }
            candidates = withinBudget + candidates.filter { $0.typingCost > budget }
            // A correction the user undid or swiped away for these letters isn't chosen again;
            // it stays one swipe down.
            let rejected = correctionWasRejected(typed: w.letters, best: withinBudget.first?.word)
            let letterParts = w.parts.filter { $0.input != nil }
            let allCaps = letterParts.count >= 2 && letterParts.allSatisfy { $0.text != $0.text.lowercased() }
            let firstCap = letterParts.first.map { $0.text != $0.text.lowercased() } ?? false
            for (rank, candidate) in candidates.enumerated() {
                let chosen = rank == 0 && !withinBudget.isEmpty && !rejected
                let shown = Self.applyCase(candidate.word, allCaps: allCaps, firstCapital: firstCap) + w.suffix
                if chosen { bestIndex = shown == literal ? 0 : nil }
                if let existing = suggestions.firstIndex(of: shown) {
                    if existing > 0 { continue }
                    bases[0] = candidate.word
                    continue
                }
                guard suggestions.count < Self.maxSuggestions else { break }
                suggestions.append(shown)
                bases.append(candidate.word)
                if chosen { bestIndex = suggestions.count - 1 }
            }
        }

        let previous = w.selectedText
        w.suggestions = suggestions
        w.bases = bases
        if w.selectionLocked, let kept = suggestions.firstIndex(of: previous) {
            w.selected = kept
        } else if autocorrectApplies(to: w), let bestIndex, !Self.keepsInitial(w, over: suggestions[bestIndex]) {
            w.selected = bestIndex
            w.selectionLocked = false
        } else {
            w.selected = 0
        }
        word = w
    }

    /// The taps read as two words with the space between them forgotten ("thisis" → "this is"),
    /// or tapped a little high on the letter key above the space bar ("imcnot" → "I'm not"),
    /// if that scores nearly as well as the best single word (`splitShowMargin`) or better.
    ///
    /// Never for a word the taps spell exactly (so "notebook", "into" and "cannot" stay), a word
    /// the user added, hyphens or apostrophes typed, or wherever autocorrect doesn't apply
    /// (autocorrect off, address and other literal fields, raw tokens, long-press letters).
    private func splitCandidate(for w: ActiveWord, inputs: [DecoderInput], best: DecoderCandidate?, decoder: SpatialDecoder, context: ((String) -> Double?)?) -> DecoderCandidate? {
        guard inputs.count >= 3, !w.pickedUp, w.parts.allSatisfy({ $0.input != nil }), autocorrectApplies(to: w) else { return nil }
        if let best, best.isExactMatch { return nil }
        let user = resources.userDictionary(for: language)
        if let user, user.isAdded(learnableForm(of: w)) || (best.map { user.isAdded($0.word) } ?? false) { return nil }
        let pair = pairScorer()
        let ceiling = (context == nil ? 0 : Self.maxContextBonus) + (pair == nil ? 0 : Self.maxContextBonus)
        let mustBeat = best.map { $0.score - Self.splitShowMargin } ?? -.infinity
        return decoder.bestSplit(inputs, keyFrames: letterFrames, spaceBar: spaceBarFrame, mustBeat: mustBeat, contextScore: context, pairScore: pair, contextCeiling: ceiling)
    }

    /// A split scoring within this of the best single word is offered below it.
    nonisolated static let splitShowMargin = 3.0

    /// The most typing cost (`DecoderCandidate.typingCost`) a correction may have to be chosen
    /// automatically, by the number of taps. One tap on the centre of a neighbouring key costs
    /// about 2, a swap 3, a missed letter 4 (1.5 for one of a doubled pair) and a stray tap 5;
    /// longer words allow a little more. Past this, the letters as typed are kept ("fleksy" stays, not "flesh").
    nonisolated static func correctionBudget(forTaps n: Int) -> Double {
        switch n {
        case ...1: 2.5
        case 2: 4.5
        default: max(5.5, 1.5 + 0.9 * Double(n))
        }
    }

    /// The word-pair nudge for the second word of a split after the first.
    private func pairScorer() -> ((String, String) -> Double?)? {
        guard let model = nextWordModel(for: language) else { return nil }
        // A pair the model knows scores 0 or more, even with no bonus, since `bestSplit` lets a
        // short word into a split only for a known pair.
        return { first, second in
            guard let p = model.score(of: second, after: first.lowercased()) else { return nil }
            guard p > 0 else { return 0 }
            return min(max(0, Self.contextWeight * log(p / Self.contextBaseline)), Self.maxContextBonus)
        }
    }

    /// A nudge for words that often follow the previous word, from the word-pair data: none
    /// for pairs it doesn't know, up to `maxContextBonus` (natural-log units) for very likely ones.
    private func contextScorer(for w: ActiveWord) -> ((String) -> Double?)? {
        guard w.attachedPrefix.isEmpty, contextEnds(with: w.documentText), let model = nextWordModel(for: language) else { return nil }
        let context = Substring(document?.documentContextBeforeInput ?? "")
        guard case .some(let previous) = Self.previousWord(in: context.dropLast(w.documentText.count)) else { return nil }
        return { word in
            guard let p = model.score(of: word, after: previous), p > 0 else { return nil }
            let bonus = Self.contextWeight * log(p / Self.contextBaseline)
            return bonus > 0 ? min(bonus, Self.maxContextBonus) : nil
        }
    }

    /// Pairs likelier than this get a bonus; the bonus grows with the log of how much likelier.
    nonisolated static let contextBaseline = 0.01
    nonisolated static let contextWeight = 0.6
    nonisolated static let maxContextBonus = 2.5

    private func autocorrectApplies(to w: ActiveWord) -> Bool {
        settings.autocorrect
            && !traits.isLiteral
            && !w.isRaw
            && !w.parts.contains(where: \.isAlternate)
            && !looksLikeAddress(w.attachedPrefix + w.literal)
    }

    /// A single letter with a full stop after it ("S.", the start of "e.g.") is an initial or
    /// an abbreviation: it is kept as typed rather than corrected into another word or letter.
    /// Only its case may change ("i." → "I.").
    static func keepsInitial(_ w: ActiveWord, over suggestion: String) -> Bool {
        guard !w.suffix.isEmpty, w.parts.filter({ $0.input != nil }).count == 1 else { return false }
        return suggestion.dropLast(w.suffix.count).lowercased() != w.letters.lowercased()
    }

    static func applyCase(_ word: String, allCaps: Bool, firstCapital: Bool) -> String {
        if allCaps { return word.uppercased() }
        if firstCapital, let first = word.first { return first.uppercased() + word.dropFirst() }
        return word
    }

    // MARK: Helpers

    /// True for text that looks like a web or email address.
    public static func looksLikeAddress(_ token: String) -> Bool {
        if token.contains("://") || token.lowercased().contains("www.") || token.contains("@") { return true }
        var previousWasDot = false
        for c in token {
            if previousWasDot && c.isLetter { return true }
            previousWasDot = c == "."
        }
        return false
    }

    private func looksLikeAddress(_ token: String) -> Bool { Self.looksLikeAddress(token) }

    /// Single letters with full stops between them ("e.g", "U.S.").
    static func isAbbreviation(_ token: String) -> Bool {
        // Brackets and quotes before it don't count: "(e.g.", "“i.e.".
        let parts = token.drop { openingCharacters.contains($0) }.split(separator: ".", omittingEmptySubsequences: false)
        let letters = parts.last == "" ? parts.dropLast() : parts[...]
        return letters.count >= 2 && letters.allSatisfy { $0.count == 1 && $0.first!.isLetter }
    }

    /// The text the engine expects right before the cursor.
    private var expectedSuffix: String? {
        if let word { return word.documentText.isEmpty ? nil : word.documentText }
        if let live { return live.committed + live.tail }
        if let livePunctuation { return livePunctuation.mark + " " }
        if autoSpace { return " " }
        if let fullStop, fullStop.spaceRemoved { return fullStop.committed + "." }
        return nil
    }

    /// Checks the end of the text before the cursor. A context cut short by the host is checked
    /// as far as it goes; a missing context counts as a match. Some hosts (Notes, it seems)
    /// share only the sentence the cursor is in, so straight after "word. " the context is empty:
    /// that matches text ending a sentence, but nothing else, and not once the field is empty
    /// (a message app clears it after sending).
    private func contextEnds(with text: String) -> Bool {
        guard let document, let context = document.documentContextBeforeInput else { return true }
        if context.isEmpty, !text.isEmpty { return document.hasText && Self.endsSentence(text) }
        if context.count < text.count { return text.hasSuffix(context) }
        return context.hasSuffix(text)
    }

    /// Text ending in ".", "!", "?" or "…" and then spaces, where a host may start a new sentence.
    private static func endsSentence(_ text: String) -> Bool {
        let trimmed = text.reversed().drop { $0 == " " }
        guard trimmed.count < text.count, let mark = trimmed.first else { return false }
        return ".!?\u{2026}".contains(mark)
    }

    /// Replaces `old` (just before the cursor) with `new`, deleting only what differs.
    @discardableResult
    private func replaceBeforeCursor(_ old: String, with new: String) -> Bool {
        guard let document else { return false }
        guard contextEnds(with: old) else { return false }
        let oldChars = Array(old)
        let newChars = Array(new)
        var common = 0
        while common < oldChars.count, common < newChars.count, oldChars[common] == newChars[common] { common += 1 }
        for _ in common..<oldChars.count { document.deleteBackward() }
        if common < newChars.count { document.insertText(String(newChars[common...])) }
        return true
    }

    private func ensureDocumentShowsLiteral() {
        guard var w = word, !w.isRaw, w.documentText != w.literal else { return }
        if replaceBeforeCursor(w.documentText, with: w.literal) {
            w.documentText = w.literal
            word = w
        }
    }

    private func afterEdit() {
        updateAutoShift()
        noteContextLength()
        lastEditContext = document?.documentContextBeforeInput
        expectedAfterContext = document?.documentContextAfterInput
        livePunctuation?.context = document?.documentContextBeforeInput
    }

    private func updateAutoShift() {
        guard shift != .capsLock else { return }
        if shouldAutoCapitalise() {
            if shift == .off {
                shift = .on
                shiftIsAuto = true
            }
        } else if shift == .on && shiftIsAuto {
            shift = .off
            shiftIsAuto = false
        }
    }

    private func shouldAutoCapitalise() -> Bool {
        guard settings.autoCapitalise, let document, !traits.isAddressField else { return false }
        if word != nil && traits.autocapitalisation != .allCharacters { return false }
        guard let context = document.documentContextBeforeInput else { return false }
        switch traits.autocapitalisation {
        case .none:
            return false
        case .allCharacters:
            return true
        case .words:
            return context.isEmpty || context.last!.isWhitespace
        case .sentences:
            let trimmed = context.reversed().drop { $0 == " " || $0 == "\t" }
            guard let last = trimmed.first else { return true }
            if last.isNewline { return true }
            let endsWithSpace = context.last.map { $0 == " " || $0 == "\t" } ?? false
            guard endsWithSpace, last == "." || last == "!" || last == "?" || last == "\u{2026}" else { return false }
            // "e.g. " and "i.e. " don't end a sentence.
            let token = String(trimmed.prefix { !$0.isWhitespace }.reversed())
            return last != "." || !Self.isAbbreviation(token)
        }
    }

    // MARK: Predictions

    private func nextWordModel(for language: KeyboardLanguage) -> BigramModel? {
        if let existing = nextWordModels[language] { return existing }
        guard !missingNextWordModels.contains(language) else { return nil }
        guard let model = resources.nextWordModel(for: language) else {
            missingNextWordModels.insert(language)
            return nil
        }
        nextWordModels[language] = model
        return model
    }

    /// Next-word predictions only make sense with the cursor after a space or at the start.
    private func canPredictNextWord() -> Bool {
        guard let context = document?.documentContextBeforeInput else { return true }
        guard let last = context.last else { return true }
        return last.isWhitespace
    }

    /// The word before `context`'s end, lowercased, skipping spaces and commas and the like; nil
    /// at the start of a sentence. `.none` (the outer optional) when there is no usable word,
    /// such as after a number or an address.
    static func previousWord(in context: Substring) -> String?? {
        var rest = context[...]
        while let last = rest.last, last == " " || last == "\t" { rest = rest.dropLast() }
        guard let last = rest.last else { return .some(nil) }
        if last.isNewline || last == "." || last == "!" || last == "?" || last == "\u{2026}" { return .some(nil) }
        while let c = rest.last, c == "," || c == ";" || c == ":" || c == "\"" || c == ")" || c == "\u{201D}" || c == " " {
            rest = rest.dropLast()
        }
        let word = rest.reversed().prefix { $0.isLetter || wordJoiners.contains($0) }
        guard !word.isEmpty else { return .none }
        // A word glued to other characters (an address, "3pm") isn't a word to predict from.
        if let before = rest.dropLast(word.count).last, !before.isWhitespace, !openingCharacters.contains(before) { return .none }
        return .some(String(word.reversed()).lowercased())
    }

    /// The prediction row for now: completions of the word in progress, or the next word.
    private func currentPredictions() -> [Prediction] {
        guard !traits.isSensitive, !traits.isLiteral, let model = nextWordModel(for: language) else { return [] }
        let context = Substring(document?.documentContextBeforeInput ?? "")
        let key: PredictionKey
        if let w = word {
            guard !w.isRaw, w.attachedPrefix.isEmpty, contextEnds(with: w.documentText) else { return [] }
            guard case .some(let previous) = Self.previousWord(in: context.dropLast(w.documentText.count)) else { return [] }
            // The letters as typed, and the best two guesses of the same length, since taps are
            // rough. A shorter guess (a letter left out) would complete to unrelated words.
            guard let typed = KeyForm.make(w.literal, language: language) else { return [] }
            var prefixes = [typed]
            for text in w.suggestions.dropFirst().prefix(2) {
                if let form = KeyForm.make(text, language: language), form.count == typed.count, !prefixes.contains(form) { prefixes.append(form) }
            }
            key = PredictionKey(language: language, previous: previous, prefixes: prefixes, userRevision: userRevision)
        } else {
            guard canPredictNextWord() else { return [] }
            guard case .some(let previous) = Self.previousWord(in: context) else { return [] }
            key = PredictionKey(language: language, previous: previous, prefixes: [], userRevision: userRevision)
        }
        let stored: [String]
        if let cached = predictionCache, cached.key == key {
            stored = cached.words
        } else {
            stored = predictedWords(for: key, model: model)
            predictionCache = (key, stored)
        }
        return stored.map { Prediction(stored: $0, shown: casedPrediction($0)) }
    }

    private var userRevision: Int { resources.userDictionary(for: language)?.revision ?? 0 }

    /// How much a completion of a correction counts, against one of the letters typed.
    static let correctionCompletionWeight = 0.7
    /// Completions scoring under this fraction of the best one aren't shown.
    static let weakPredictionFraction = 0.7

    /// Common words that fill the prediction row after a word with few or no known next words,
    /// in order.
    static func fallbackPredictions(for language: KeyboardLanguage) -> [String] {
        switch language {
        case .enNZ: ["and", "is", "the", "to", "in", "I"]
        case .ruRU: ["и", "в", "не", "на", "что"]
        }
    }

    /// The best words for `key`, as stored, best first.
    private func predictedWords(for key: PredictionKey, model: BigramModel) -> [String] {
        let user = resources.userDictionary(for: language)
        let offensive = WordDictionary.Flags.offensive
        func allowed(_ word: String) -> Bool { !(user?.isBlocked(word) ?? false) }
        if key.prefixes.isEmpty {
            var result: [String] = []
            for prediction in model.predictions(after: key.previous, limit: Self.maxPredictions * 3) where allowed(prediction.word) {
                if !result.contains(prediction.word) { result.append(prediction.word) }
                if result.count == Self.maxPredictions { break }
            }
            // After a word the pair data knows little or nothing about (a rare word or one it
            // lacks, "browns"), the empty slots get common words rather than staying blank.
            if let previous = key.previous {
                for word in Self.fallbackPredictions(for: key.language) where result.count < Self.maxPredictions {
                    guard word.lowercased() != previous, allowed(word),
                          !result.contains(where: { $0.lowercased() == word.lowercased() }) else { continue }
                    result.append(word)
                }
            }
            return result
        }
        // Completions: likely next words that fit, then the most common words that fit.
        // Words that start with the letters actually typed (the first prefix) count fully; those
        // that only fit a correction count for less. Forms that differ only in capitals (right,
        // Right) share one entry, keeping the better-scoring form.
        var scored: [String: (word: String, score: Double)] = [:]
        func offer(_ word: String, _ score: Double) {
            let key = word.lowercased()
            if let existing = scored[key], existing.score >= score { return }
            scored[key] = (word, score)
        }
        func weight(_ form: String) -> Double? {
            guard let index = key.prefixes.firstIndex(where: { form.hasPrefix($0) }) else { return nil }
            return index == 0 ? 1 : Self.correctionCompletionWeight
        }
        for prediction in model.predictions(after: key.previous, limit: 64) {
            guard let form = KeyForm.make(prediction.word, language: language), let weight = weight(form), allowed(prediction.word) else { continue }
            offer(prediction.word, (1 + prediction.score) * weight)
        }
        if let dictionary = decoder(for: language)?.dictionary {
            // One letter matches too many words (tens of thousands in Russian) to be worth
            // scanning on every tap; the word-pair predictions above still cover it.
            for (index, prefix) in key.prefixes.enumerated() where prefix.count >= 2 {
                let weight = index == 0 ? 1 : Self.correctionCompletionWeight
                for entry in dictionary.completions(ofKeyPrefix: prefix, limit: 6, excluding: offensive) where allowed(entry.display) {
                    let context = model.score(of: entry.display, after: key.previous) ?? 0
                    let score = (Double(entry.frequency) / 255 + context) * weight
                    offer(entry.display, score)
                }
            }
        }
        // Leave a slot empty rather than fill it with a much weaker guess.
        let ranked = scored.values.sorted { $0.score != $1.score ? $0.score > $1.score : $0.word < $1.word }
        let floor = (ranked.first?.score ?? 0) * Self.weakPredictionFraction
        return ranked.prefix(Self.maxPredictions).filter { $0.score >= floor }.map(\.word)
    }

    /// A predicted word in the case the text calls for: the word in progress's capitals, or a
    /// capital at the start of a sentence.
    private func casedPrediction(_ stored: String) -> String {
        if let w = word {
            let letterParts = w.parts.filter { $0.input != nil }
            let allCaps = letterParts.count >= 2 && letterParts.allSatisfy { $0.text != $0.text.lowercased() }
            let firstCap = letterParts.first.map { $0.text != $0.text.lowercased() } ?? false
            return Self.applyCase(stored, allCaps: allCaps, firstCapital: firstCap)
        }
        return Self.applyCase(stored, allCaps: shift == .capsLock, firstCapital: shift != .off)
    }

    private func publish() {
        let notice = pendingNotice
        pendingNotice = nil
        var s = TypingState()
        s.page = page
        s.language = language
        s.shift = shift
        s.traits = traits
        s.notice = notice
        if traits.isSensitive {
            // Show nothing typed in a password, user name, code or card field.
        } else if word != nil, let previous = wordBeforeWordInProgress() {
            // While a word is typed afresh, the row shows the word before it, which swipes change.
            s.suggestions = previous.word.suggestions
            s.selectedIndex = previous.word.selected
            s.suggestionKind = .committedWord
            s.literalIsUserWord = resources.userDictionary(for: language)?.isAdded(learnableForm(of: previous.word)) ?? false
        } else if let word {
            s.suggestions = word.isRaw ? [word.literal] : word.suggestions
            s.selectedIndex = s.suggestions.isEmpty ? nil : (word.isRaw ? 0 : word.selected)
            s.suggestionKind = .word
            s.literalIsUserWord = !word.isRaw && (resources.userDictionary(for: language)?.isAdded(learnableForm(of: word)) ?? false)
        } else if let live {
            s.suggestions = live.word.suggestions
            s.selectedIndex = live.word.selected
            s.suggestionKind = .committedWord
            s.literalIsUserWord = resources.userDictionary(for: language)?.isAdded(learnableForm(of: live.word)) ?? false
        } else if case let (_, previous)? = wordBeforePunctuation() {
            // After "word! " the row shows the word, which swipes change; the mark stays.
            s.suggestions = previous.word.suggestions
            s.selectedIndex = previous.word.selected
            s.suggestionKind = .committedWord
            s.literalIsUserWord = resources.userDictionary(for: language)?.isAdded(learnableForm(of: previous.word)) ?? false
        } else if let livePunctuation {
            s.suggestions = Self.punctuationCycle
            s.selectedIndex = Self.punctuationCycle.firstIndex(of: livePunctuation.mark)
            s.suggestionKind = .punctuation
        }
        s.predictions = currentPredictions().map(\.shown)
        state = s
        onStateChange?(s)
    }
}
