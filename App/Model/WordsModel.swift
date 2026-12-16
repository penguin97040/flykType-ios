import Foundation
import Observation
import KeyboardCore

/// The user's words for the language being looked at.
@MainActor @Observable
final class WordsModel {
    var language: KeyboardLanguage
    private(set) var added: [UserDictionary.Item] = []
    private(set) var learned: [UserDictionary.Item] = []
    private(set) var blocked: [UserDictionary.Item] = []
    /// Set when the word file can't be used, so changes aren't being saved.
    private(set) var problem: UserDictionary.FileProblem?

    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let store: SettingsStore
    @ObservationIgnored private var dictionaries: [KeyboardLanguage: UserDictionary] = [:]

    init(folder: URL, store: SettingsStore, language: KeyboardLanguage) {
        self.folder = folder
        self.store = store
        self.language = language
        reload()
    }

    private var dictionary: UserDictionary { dictionary(for: language) }

    private func dictionary(for language: KeyboardLanguage) -> UserDictionary {
        if let existing = dictionaries[language] { return existing }
        let made = UserDictionary(folder: folder, language: language)
        dictionaries[language] = made
        return made
    }

    /// Re-reads the file; the keyboard may have learned words since.
    func reload() {
        let d = dictionary
        d.reload()
        problem = d.fileProblem
        let items = d.items()
        blocked = items.filter { $0.info.blocked }
        added = items.filter { $0.info.added && !$0.info.blocked }
        learned = items.filter { !$0.info.added && !$0.info.blocked && $0.info.uses > 0 }.sorted {
            ($0.info.uses, $0.info.lastUsed) > ($1.info.uses, $1.info.lastUsed)
        }
    }

    func add(_ word: String) {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return }
        dictionary.add(trimmed)
        reload()
        store.postWordsChangeNotification()
    }

    /// Forgets a word the user added; learned words are forgotten entirely.
    func forget(_ item: UserDictionary.Item) {
        dictionary.delete(item.word)
        reload()
        store.postWordsChangeNotification()
    }

    func block(_ item: UserDictionary.Item) {
        dictionary.block(item.word)
        reload()
        store.postWordsChangeNotification()
    }

    func unblock(_ item: UserDictionary.Item) {
        dictionary.unblock(item.word)
        reload()
        store.postWordsChangeNotification()
    }

    /// Forgets the words learned from use. Added and blocked words stay.
    func deleteLearned() {
        dictionary.deleteLearnedWords()
        reload()
        store.postWordsChangeNotification()
    }

    /// Forgets the recently used emojis. Returns false if they couldn't be removed.
    @discardableResult
    func clearRecentEmoji() -> Bool {
        let cleared = RecentEmojiStore(folder: folder).clear()
        store.postWordsChangeNotification()
        return cleared
    }

    /// Erases added, learned and blocked words in every language, and the recent emojis. Quick
    /// inserts and the keyboard's look are settings, so they stay. Returns false if anything
    /// couldn't be removed.
    @discardableResult
    func eraseAll() -> Bool {
        var erased = true
        for language in KeyboardLanguage.allCases where !dictionary(for: language).erase() {
            erased = false
        }
        if !RecentEmojiStore(folder: folder).clear() { erased = false }
        reload()
        store.postWordsChangeNotification()
        return erased
    }
}
