import Foundation

/// The shift key's state.
public enum ShiftState: String, Hashable, Sendable {
    case off
    /// The next letter is a capital.
    case on
    /// Every letter is a capital until shift is tapped again.
    case capsLock
}

/// What the suggestion bar is showing.
public enum SuggestionKind: Hashable, Sendable {
    case none
    /// Words for the word being typed. Index 0 is always the letters exactly as typed.
    case word
    /// Words for the word just committed; swipes still change it.
    case committedWord
    /// Punctuation marks that swipes cycle through.
    case punctuation
}

/// A short message for the UI to flash, published once.
public enum TypingNotice: Hashable, Sendable {
    case wordAdded(String)
    case wordRemoved(String)
    /// Adding or removing the word couldn't be saved (for example, the keyboard has no Full
    /// Access and can't write its files). The change only lasts until the keyboard closes.
    case wordSaveFailed(String)
    /// The keyboard has nowhere to save words (no Full Access), so the add or remove only lasts
    /// until the keyboard closes. `added` is true for an add.
    case wordKeptForNow(String, added: Bool)
    /// A first swipe up on letters that aren't a word yet: a second one within
    /// `TypingEngine.addConfirmationInterval` adds them.
    case swipeUpAgainToAdd(String)
    case languageChanged(KeyboardLanguage)
}

/// Moments the UI may want to mark with a haptic or a sound.
public enum TypingFeedback: Hashable, Sendable {
    case keyTap
    case delete
    case gesture
    case wordAdded
    case wordRemoved
    case languageChanged
}

/// Everything the keyboard view needs to draw.
public struct TypingState: Hashable, Sendable {
    /// The corrections row: what swiping down and up steps through.
    public var suggestions: [String] = []
    /// The prediction row, best first: likely next words, or completions of the word being
    /// typed. Tapping one types it.
    public var predictions: [String] = []
    /// Which suggestion is in the text (or will be when the word is accepted).
    public var selectedIndex: Int? = nil
    public var suggestionKind: SuggestionKind = .none
    public var shift: ShiftState = .off
    public var page: KeyboardPage = .letters
    public var language: KeyboardLanguage = .enNZ
    /// The field's traits, so the view can choose URL-friendly keys and the return key label.
    public var traits = TextFieldTraits()
    /// The leftmost suggestion (the letters as typed) is in the user's dictionary as an added
    /// word, so swiping up on it removes it.
    public var literalIsUserWord = false
    /// Set for a single publish after a word is added or removed (or that fails to save), a
    /// first swipe up asks for a second to add a word, or the language changes.
    public var notice: TypingNotice? = nil

    public init() {}
}

/// Supplies dictionaries for each language. The engine asks when a language is first used.
@MainActor
public protocol LanguageResourceProvider: AnyObject {
    func dictionary(for language: KeyboardLanguage) -> WordDictionary?
    func userDictionary(for language: KeyboardLanguage) -> UserDictionary?
    /// Every user dictionary handed out so far, so they can all be re-read.
    var loadedUserDictionaries: [UserDictionary] { get }
    /// Likely word pairs, for predicting the next word. Nil if there are none.
    func nextWordModel(for language: KeyboardLanguage) -> BigramModel?
}

extension LanguageResourceProvider {
    public func nextWordModel(for language: KeyboardLanguage) -> BigramModel? { nil }
}

/// Loads bundled dictionaries from `<bundle>/<subdirectory>/<language>.fkd` and keeps user
/// dictionaries in `containerURL` (the App Group container). With no container, user
/// dictionaries are kept in memory only and nothing learned is written anywhere.
@MainActor
public final class BundleLanguageResources: LanguageResourceProvider {
    public let bundle: Bundle
    public let subdirectory: String?
    public let containerURL: URL?
    private var userDictionaries: [KeyboardLanguage: UserDictionary] = [:]

    public init(bundle: Bundle = .main, subdirectory: String? = "Assets/Dictionaries", containerURL: URL?) {
        self.bundle = bundle
        self.subdirectory = subdirectory
        self.containerURL = containerURL
    }

    public func dictionary(for language: KeyboardLanguage) -> WordDictionary? {
        guard let url = bundle.url(forResource: language.dictionaryResourceName, withExtension: "fkd", subdirectory: subdirectory)
            ?? bundle.url(forResource: language.dictionaryResourceName, withExtension: "fkd")
        else { return nil }
        return try? WordDictionary(contentsOf: url)
    }

    public func userDictionary(for language: KeyboardLanguage) -> UserDictionary? {
        if let existing = userDictionaries[language] { return existing }
        let dictionary = containerURL.map { UserDictionary(folder: $0, language: language) }
            ?? UserDictionary(inMemoryFor: language)
        userDictionaries[language] = dictionary
        return dictionary
    }

    public var loadedUserDictionaries: [UserDictionary] { Array(userDictionaries.values) }

    /// Loads `<bundle>/Assets/Bigrams/<language>.fkb`, beside the dictionaries.
    public func nextWordModel(for language: KeyboardLanguage) -> BigramModel? {
        let folder = subdirectory.map { ($0 as NSString).deletingLastPathComponent }.map { $0.isEmpty ? "Bigrams" : "\($0)/Bigrams" } ?? "Bigrams"
        guard let url = bundle.url(forResource: language.dictionaryResourceName, withExtension: "fkb", subdirectory: folder)
            ?? bundle.url(forResource: language.dictionaryResourceName, withExtension: "fkb")
        else { return nil }
        return try? BigramModel(contentsOf: url)
    }
}
