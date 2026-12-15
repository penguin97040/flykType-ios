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

    @ObservationIgnored private let folder: URL
    @ObservationIgnored private var dictionaries: [KeyboardLanguage: UserDictionary] = [:]

    init(folder: URL, language: KeyboardLanguage) {
        self.folder = folder
        self.language = language
        reload()
    }

    private var dictionary: UserDictionary {
        if let existing = dictionaries[language] { return existing }
        let made = UserDictionary(folder: folder, language: language)
        dictionaries[language] = made
        return made
    }

    /// Re-reads the file; the keyboard may have learned words since.
    func reload() {
        let d = dictionary
        d.reload()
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
    }

    /// Forgets a word the user added; learned words are forgotten entirely.
    func forget(_ item: UserDictionary.Item) {
        dictionary.delete(item.word)
        reload()
    }

    func block(_ item: UserDictionary.Item) {
        dictionary.block(item.word)
        reload()
    }

    func unblock(_ item: UserDictionary.Item) {
        dictionary.unblock(item.word)
        reload()
    }

    /// Forgets the words learned from use. Added and blocked words stay.
    func deleteLearned() {
        let d = dictionary
        let kept = d.items().filter { $0.info.added || $0.info.blocked }
        d.deleteAll()
        for item in kept {
            if item.info.blocked { d.block(item.word) } else { d.add(item.word) }
        }
        reload()
    }
}
