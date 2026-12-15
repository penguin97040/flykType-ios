import Foundation

/// Words the user has added, blocked or used, for one language.
///
/// Stored as JSON at `<folder>/UserDictionary/<language>.json`:
/// `{"version":1,"words":{"<display form>":{"added":bool,"blocked":bool,"uses":int,"lastUsed":<unix seconds>}}}`.
/// The app and the keyboard both read and write the file. Changes are kept as a list of
/// operations and merged into the latest file under a coordinated write, so neither side
/// overwrites the other's changes.
public final class UserDictionary: @unchecked Sendable {
    /// What is known about one word.
    public struct WordInfo: Codable, Hashable, Sendable {
        /// Added by the user; suggested even if the bundled dictionary doesn't have it.
        public var added: Bool
        /// Never suggested.
        public var blocked: Bool
        /// How many times the word has been committed.
        public var uses: Int
        /// Unix seconds of the last use or change.
        public var lastUsed: Int

        public init(added: Bool = false, blocked: Bool = false, uses: Int = 0, lastUsed: Int = 0) {
            self.added = added
            self.blocked = blocked
            self.uses = uses
            self.lastUsed = lastUsed
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            added = try c.decodeIfPresent(Bool.self, forKey: .added) ?? false
            blocked = try c.decodeIfPresent(Bool.self, forKey: .blocked) ?? false
            uses = try c.decodeIfPresent(Int.self, forKey: .uses) ?? 0
            if let seconds = try? c.decodeIfPresent(Int.self, forKey: .lastUsed) {
                lastUsed = seconds
            } else {
                lastUsed = Int(try c.decodeIfPresent(Double.self, forKey: .lastUsed) ?? 0)
            }
        }
    }

    /// An unchanging copy of the words, with a revision number that increases on every change.
    public struct Snapshot: Sendable {
        public var revision: Int
        public var words: [String: WordInfo]
    }

    /// One word for the app's word manager.
    public struct Item: Hashable, Sendable, Identifiable {
        public var word: String
        public var info: WordInfo
        public var id: String { word }
    }

    private struct FileContents: Codable {
        var version: Int
        var words: [String: WordInfo]
    }

    private enum Operation {
        case add(String, Int)
        case remove(String)
        case block(String, Int)
        case unblock(String)
        case use(String, Int, Int)
        case delete(String)
        case clear
    }

    /// Words kept before the least recently used learned words are dropped.
    public static let maximumWords = 5000

    public let language: KeyboardLanguage
    public let fileURL: URL

    private let lock = NSLock()
    private var words: [String: WordInfo] = [:]
    private var pending: [Operation] = []
    private var revisionCounter = 0
    private let now: @Sendable () -> Date

    /// Opens (or prepares to create) the user dictionary for `language` inside `folder`.
    public init(folder: URL, language: KeyboardLanguage, now: @escaping @Sendable () -> Date = { Date() }) {
        self.language = language
        self.fileURL = folder.appendingPathComponent("UserDictionary", isDirectory: true).appendingPathComponent("\(language.rawValue).json")
        self.now = now
        reload()
    }

    // MARK: Reading

    /// Re-reads the file, keeping any changes not yet saved.
    public func reload() {
        let fromDisk = Self.decode(CoordinatedFile.read(fileURL))
        lock.withLock {
            var merged = fromDisk
            for op in pending { Self.apply(op, to: &merged) }
            words = merged
            revisionCounter += 1
        }
    }

    public var snapshot: Snapshot {
        lock.withLock { Snapshot(revision: revisionCounter, words: words) }
    }

    /// Increases whenever the words change.
    public var revision: Int { lock.withLock { revisionCounter } }

    /// Information for `word`, matching exactly first, then ignoring case.
    public func info(for word: String) -> WordInfo? {
        lock.withLock { lookup(word)?.1 }
    }

    /// The stored spelling for `word`, matching exactly first, then ignoring case.
    public func storedForm(of word: String) -> String? {
        lock.withLock { lookup(word)?.0 }
    }

    public func isAdded(_ word: String) -> Bool { info(for: word)?.added ?? false }
    public func isBlocked(_ word: String) -> Bool { info(for: word)?.blocked ?? false }

    /// Words for the app's word manager, sorted alphabetically.
    public func items(includeLearned: Bool = true) -> [Item] {
        let all = lock.withLock { words }
        return all
            .filter { includeLearned || $0.value.added || $0.value.blocked }
            .map { Item(word: $0.key, info: $0.value) }
            .sorted { $0.word.localizedCaseInsensitiveCompare($1.word) == .orderedAscending }
    }

    private func lookup(_ word: String) -> (String, WordInfo)? {
        if let info = words[word] { return (word, info) }
        let lowered = word.lowercased()
        if let info = words[lowered] { return (lowered, info) }
        return words.first { $0.key.lowercased() == lowered }.map { ($0.key, $0.value) }
    }

    // MARK: Changing

    /// Adds a word so it is always suggested. Unblocks it if it was blocked.
    public func add(_ word: String) {
        mutate(.add(word, timestamp))
        save()
    }

    /// Removes the user's "added" mark. The word is forgotten entirely if it has no other information.
    public func remove(_ word: String) {
        let stored = storedForm(of: word) ?? word
        mutate(.remove(stored))
        save()
    }

    /// Stops a word from ever being suggested.
    public func block(_ word: String) {
        mutate(.block(word, timestamp))
        save()
    }

    public func unblock(_ word: String) {
        let stored = storedForm(of: word) ?? word
        mutate(.unblock(stored))
        save()
    }

    /// Forgets everything about a word.
    public func delete(_ word: String) {
        let stored = storedForm(of: word) ?? word
        mutate(.delete(stored))
        save()
    }

    /// Forgets every word.
    public func deleteAll() {
        mutate(.clear)
        save()
    }

    /// Notes that a word was typed. Saved with the next `save()`.
    public func recordUse(_ word: String) {
        let stored = storedForm(of: word) ?? word
        mutate(.use(stored, 1, timestamp))
    }

    /// True if there are changes not yet written to disk.
    public var hasUnsavedChanges: Bool { lock.withLock { !pending.isEmpty } }

    /// Merges unsaved changes into the file. Safe to call often; does nothing when there are no changes.
    public func save() {
        let ops: [Operation] = lock.withLock { pending }
        guard !ops.isEmpty else { return }
        var merged: [String: WordInfo] = [:]
        do {
            try CoordinatedFile.update(fileURL) { current in
                merged = Self.decode(current)
                for op in ops { Self.apply(op, to: &merged) }
                Self.prune(&merged)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                return try encoder.encode(FileContents(version: 1, words: merged))
            }
        } catch {
            return
        }
        lock.withLock {
            pending.removeFirst(min(ops.count, pending.count))
            var latest = merged
            for op in pending { Self.apply(op, to: &latest) }
            words = latest
            revisionCounter += 1
        }
    }

    private var timestamp: Int { Int(now().timeIntervalSince1970) }

    private func mutate(_ op: Operation) {
        lock.withLock {
            pending.append(op)
            Self.apply(op, to: &words)
            revisionCounter += 1
        }
    }

    private static func apply(_ op: Operation, to words: inout [String: WordInfo]) {
        switch op {
        case .add(let word, let time):
            var info = words[word] ?? WordInfo()
            info.added = true
            info.blocked = false
            info.lastUsed = max(info.lastUsed, time)
            words[word] = info
        case .remove(let word):
            guard var info = words[word] else { return }
            info.added = false
            if info.blocked || info.uses > 0 { words[word] = info } else { words[word] = nil }
        case .block(let word, let time):
            var info = words[word] ?? WordInfo()
            info.blocked = true
            info.added = false
            info.lastUsed = max(info.lastUsed, time)
            words[word] = info
        case .unblock(let word):
            guard var info = words[word] else { return }
            info.blocked = false
            if info.added || info.uses > 0 { words[word] = info } else { words[word] = nil }
        case .use(let word, let count, let time):
            var info = words[word] ?? WordInfo()
            info.uses += count
            info.lastUsed = max(info.lastUsed, time)
            words[word] = info
        case .delete(let word):
            words[word] = nil
        case .clear:
            words = [:]
        }
    }

    /// Drops the least recently used learned words once there are too many.
    private static func prune(_ words: inout [String: WordInfo]) {
        guard words.count > maximumWords else { return }
        let removable = words.filter { !$0.value.added && !$0.value.blocked }
            .sorted { $0.value.lastUsed < $1.value.lastUsed }
        for (word, _) in removable.prefix(words.count - maximumWords) { words[word] = nil }
    }

    private static func decode(_ data: Data?) -> [String: WordInfo] {
        guard let data, let contents = try? JSONDecoder().decode(FileContents.self, from: data), contents.version == 1 else { return [:] }
        return contents.words
    }
}
