import Foundation

/// Words the user has added, blocked or used, for one language.
///
/// Stored as JSON at `<folder>/UserDictionary/<language>.json`:
/// `{"version":1,"words":{"<display form>":{"added":bool,"blocked":bool,"uses":int,"lastUsed":<unix seconds>}}}`.
/// The app and the keyboard both read and write the file. Changes are kept as a list of
/// operations and merged into the latest file under a coordinated write, so neither side
/// overwrites the other's changes.
///
/// Erasing, deleting every word and deleting learned words also leave markers in the file
/// (`erasedAt` and `learnedClearedAt`, Unix seconds, and `generation`, a counter that goes up
/// each time). Another copy with changes not yet saved drops those made before the marker when
/// it next reads or saves, so words typed just before an erase don't come back.
///
/// A file that can't be read (damaged, too large, not readable, or written by a newer version)
/// is never written over. The words are then kept in memory only and `fileProblem` says why.
/// Single entries that don't decode, and words longer than `maximumWordLength`, are skipped
/// rather than failing the whole file.
///
/// A dictionary made with `init(inMemoryFor:)` has no file at all: its words last only as long
/// as the object (used by the keyboard when it has no shared container).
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
            uses = min(max(0, try c.decodeIfPresent(Int.self, forKey: .uses) ?? 0), UserDictionary.maximumUses)
            if let seconds = try? c.decodeIfPresent(Int.self, forKey: .lastUsed) {
                lastUsed = max(0, seconds)
            } else {
                lastUsed = Self.seconds(try c.decodeIfPresent(Double.self, forKey: .lastUsed) ?? 0)
            }
        }

        /// A timestamp written as a decimal number. Infinite, NaN and negative values become 0;
        /// values too large for `Int` are clamped, so a damaged file can never crash the keyboard.
        static func seconds(_ value: Double) -> Int {
            guard value.isFinite, value >= 0 else { return 0 }
            // 2^63 is the first Double beyond Int.max.
            guard value < 0x1p63 else { return Int.max }
            return Int(value)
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

    /// Why the file on disk can't be used. While there is a problem the file is left untouched.
    public enum FileProblem: Hashable, Sendable {
        /// The file exists but isn't a user dictionary this version can read.
        case unreadable
        /// The file was written by a newer version of flykType.
        case newerVersion(Int)
    }

    /// Thrown inside a coordinated write to leave a problem file untouched.
    private struct FileProblemError: Error {
        var problem: FileProblem
    }

    /// The file format version this code writes and reads.
    public static let fileVersion = 1

    /// When words were last cleared, as recorded in the file. Files from before these markers
    /// existed have none.
    struct ClearMarkers: Equatable, Sendable {
        /// Unix seconds of the last erase (or delete-all): every change made before it is void.
        var erasedAt: Double?
        /// Unix seconds of the last "delete learned words": uses recorded before it are void.
        var learnedClearedAt: Double?
        /// Goes up by one with every erase, delete-all or delete-learned.
        var generation = 0
    }

    private struct FileContents: Encodable {
        var version: Int
        var words: [String: WordInfo]
        var erasedAt: Double?
        var learnedClearedAt: Double?
        var generation: Int?

        init(words: [String: WordInfo], markers: ClearMarkers) {
            version = UserDictionary.fileVersion
            self.words = words
            erasedAt = markers.erasedAt
            learnedClearedAt = markers.learnedClearedAt
            generation = markers.generation > 0 ? markers.generation : nil
        }
    }

    /// The file's top level, with each word decoded on its own so one bad entry can't spoil the
    /// rest. The markers are optional and a bad one is ignored.
    private struct LenientFileContents: Decodable {
        var version: Int
        var words: [String: LenientWordInfo]
        var markers = ClearMarkers()

        private enum CodingKeys: String, CodingKey { case version, words, erasedAt, learnedClearedAt, generation }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            version = try c.decode(Int.self, forKey: .version)
            words = try c.decode([String: LenientWordInfo].self, forKey: .words)
            func time(_ key: CodingKeys) -> Double? {
                guard let value = try? c.decodeIfPresent(Double.self, forKey: key), value.isFinite, value >= 0 else { return nil }
                return value
            }
            markers.erasedAt = time(.erasedAt)
            markers.learnedClearedAt = time(.learnedClearedAt)
            markers.generation = max(0, (try? c.decodeIfPresent(Int.self, forKey: .generation)) ?? 0)
        }
    }

    private struct LenientWordInfo: Decodable {
        var info: WordInfo?
        init(from decoder: Decoder) throws {
            info = try? WordInfo(from: decoder)
        }
    }

    /// What reading the file found.
    private enum Loaded {
        case words([String: WordInfo], ClearMarkers)
        case problem(FileProblem)
    }

    private enum Operation {
        case add(String, Int)
        case remove(String)
        case block(String, Int)
        case unblock(String)
        case use(String, Int, Int)
        case unuse(String, Int)
        case merge(String, WordInfo)
        case delete(String)
        case clear
        case clearLearned

        /// The word a use (or undone use) counts for; nil for other changes.
        var usedWord: String? {
            switch self {
            case .use(let word, _, _), .unuse(let word, _): word
            default: nil
            }
        }
    }

    /// A change not yet saved, with when it was made and the clear generation known then.
    private struct PendingOperation {
        var operation: Operation
        /// Unix seconds, with fractions.
        var time: Double
        var generation: Int
        /// Increases with every change, so a save removes exactly the changes it wrote.
        var sequence: Int

        /// True if a clear recorded in `markers` happened after this change, so the change is
        /// void. Both the time and the generation must say so: the generation alone would also
        /// drop changes made after the clear but before this copy noticed it, and the time alone
        /// would drop everything after a clear stamped by a clock that was ahead. A "delete
        /// learned words" voids only uses of words it deleted: those neither added nor blocked
        /// in `words`, the words this change would apply to.
        ///
        /// `words` is the state when the change is replayed, not when it was made. So an unsaved
        /// use followed by an unsaved add of the same word, both before a "delete learned words"
        /// made elsewhere, loses that one use: when the use is replayed the word isn't added yet.
        /// That is one count on a word the user then added, so it is left as it is.
        func isVoided(by markers: ClearMarkers, in words: [String: WordInfo]) -> Bool {
            guard generation < markers.generation else { return false }
            if let erasedAt = markers.erasedAt, time <= erasedAt { return true }
            if let word = operation.usedWord, let cleared = markers.learnedClearedAt, time <= cleared {
                let info = words[word]
                return !(info?.added ?? false) && !(info?.blocked ?? false)
            }
            return false
        }
    }

    /// Applies `ops` to `words` in order, skipping those voided by `markers`. Returns the
    /// sequence numbers of the skipped ones.
    private static func replay(_ ops: [PendingOperation], onto words: inout [String: WordInfo], markers: ClearMarkers,
                               afterEach: (PendingOperation) -> Void = { _ in }) -> Set<Int> {
        var voided = Set<Int>()
        for op in ops {
            if op.isVoided(by: markers, in: words) {
                voided.insert(op.sequence)
                continue
            }
            apply(op.operation, to: &words)
            afterEach(op)
        }
        return voided
    }

    /// Words kept before the least recently used learned words are dropped.
    public static let maximumWords = 5000
    /// Use counts stop increasing here, so they can never overflow.
    public static let maximumUses = 1_000_000
    /// Longer words are never stored, and are skipped when reading a file.
    public static let maximumWordLength = 64
    /// Files larger than this are treated as unreadable (and never overwritten) rather than
    /// read into the keyboard's small memory allowance.
    public static let maximumFileSize = 4 * 1024 * 1024

    public let language: KeyboardLanguage
    /// The file the words are kept in; nil for a dictionary that lives in memory only.
    public let fileURL: URL?

    private let lock = NSLock()
    private var words: [String: WordInfo] = [:]
    private var pending: [PendingOperation] = []
    private var nextSequence = 0
    /// The clear markers in the file when it was last read or written.
    private var knownMarkers = ClearMarkers()
    /// The clear generation in the file when it was last read or written.
    private var knownGeneration = 0
    private var revisionCounter = 0
    private var problem: FileProblem?
    private let now: @Sendable () -> Date

    /// Opens (or prepares to create) the user dictionary for `language` inside `folder`.
    public init(folder: URL, language: KeyboardLanguage, now: @escaping @Sendable () -> Date = { Date() }) {
        self.language = language
        self.fileURL = folder.appendingPathComponent("UserDictionary", isDirectory: true).appendingPathComponent("\(language.rawValue).json")
        self.now = now
        reload()
    }

    /// A dictionary with no file: words are kept in memory only and `save()` always reports
    /// that nothing was written.
    public init(inMemoryFor language: KeyboardLanguage, now: @escaping @Sendable () -> Date = { Date() }) {
        self.language = language
        self.fileURL = nil
        self.now = now
    }

    /// True for a dictionary made with `init(inMemoryFor:)`.
    public var isInMemory: Bool { fileURL == nil }

    // MARK: Reading

    /// Re-reads the file, keeping any changes not yet saved, except those made before an erase
    /// or "delete learned words" recorded in the file. If the file can't be used, the words
    /// already in memory are kept.
    public func reload() {
        guard let fileURL else { return }
        let loaded = Self.load(fileURL)
        lock.withLock {
            switch loaded {
            case .words(let fromDisk, let markers):
                var merged = fromDisk
                let voided = Self.replay(pending, onto: &merged, markers: markers)
                pending.removeAll { voided.contains($0.sequence) }
                knownGeneration = markers.generation
                knownMarkers = markers
                words = merged
                problem = nil
            case .problem(let found):
                problem = found
            }
            revisionCounter += 1
        }
    }

    /// When the file says its words were last erased (or all deleted), as of the last read or
    /// write; nil if never.
    public var erasedAt: Date? {
        lock.withLock { knownMarkers.erasedAt.map { Date(timeIntervalSince1970: $0) } }
    }

    /// When the file says learned words were last deleted, as of the last read or write.
    public var learnedClearedAt: Date? {
        lock.withLock { knownMarkers.learnedClearedAt.map { Date(timeIntervalSince1970: $0) } }
    }

    /// Set while the file on disk can't be used. Changes are then kept in memory only and the
    /// file is left as it is.
    public var fileProblem: FileProblem? { lock.withLock { problem } }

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

    // Each change below applies at once in memory and then saves. They return false if the
    // change couldn't be written to disk (it stays in memory and is retried on the next save).

    /// Adds a word so it is always suggested. Unblocks it if it was blocked.
    @discardableResult
    public func add(_ word: String) -> Bool {
        guard Self.isStorable(word) else { return false }
        mutate(.add(word, timestamp))
        return save()
    }

    /// Removes the user's "added" mark. The word is forgotten entirely if it has no other information.
    @discardableResult
    public func remove(_ word: String) -> Bool {
        let stored = storedForm(of: word) ?? word
        mutate(.remove(stored))
        return save()
    }

    /// Stops a word from ever being suggested.
    @discardableResult
    public func block(_ word: String) -> Bool {
        guard Self.isStorable(word) else { return false }
        mutate(.block(word, timestamp))
        return save()
    }

    @discardableResult
    public func unblock(_ word: String) -> Bool {
        let stored = storedForm(of: word) ?? word
        mutate(.unblock(stored))
        return save()
    }

    /// Forgets everything about a word.
    @discardableResult
    public func delete(_ word: String) -> Bool {
        let stored = storedForm(of: word) ?? word
        mutate(.delete(stored))
        return save()
    }

    /// Forgets every word.
    @discardableResult
    public func deleteAll() -> Bool {
        mutate(.clear)
        return save()
    }

    /// Erases the words on disk and in memory, including changes not yet saved. The file is
    /// replaced by one with no words and an erase marker, so another copy (the keyboard, or the
    /// app's practice area) drops changes it made before the erase instead of saving them back.
    /// Unlike `deleteAll()`, this also replaces a file that can't be read or came from a newer
    /// version. Returns false if the file couldn't be written.
    @discardableResult
    public func erase() -> Bool {
        let known: Int = lock.withLock {
            pending.removeAll()
            words = [:]
            problem = nil
            revisionCounter += 1
            return knownGeneration
        }
        guard let fileURL else { return true }
        let time = preciseTimestamp
        var markers = ClearMarkers()
        do {
            try CoordinatedFile.replace(fileURL, maximumSize: Self.maximumFileSize) { current in
                var generation = known
                if case .words(_, let found) = Self.decode(current) { generation = max(generation, found.generation) }
                markers = ClearMarkers(erasedAt: time, learnedClearedAt: nil, generation: generation + 1)
                return try Self.encode([:], markers: markers)
            }
        } catch {
            return false
        }
        lock.withLock {
            knownGeneration = markers.generation
            knownMarkers = markers
        }
        return true
    }

    /// Forgets the words learned from use: every word that is neither added nor blocked.
    /// Added and blocked words are kept exactly as they are, use counts included. Done as one
    /// change, so it merges with the other side's changes like any other.
    @discardableResult
    public func deleteLearnedWords() -> Bool {
        mutate(.clearLearned)
        return save()
    }

    /// Notes that a word was typed (`count` times at once, for a word the user kept on purpose).
    /// Saved with the next `save()`.
    public func recordUse(_ word: String, count: Int = 1) {
        guard Self.isStorable(word), count > 0 else { return }
        let stored = storedForm(of: word) ?? word
        mutate(.use(stored, count, timestamp))
    }

    /// Takes back a `recordUse(_:count:)` of the same count, for a word that was replaced straight
    /// after it was typed. A learned word whose count reaches zero is forgotten; added and
    /// blocked words are kept. Saved with the next `save()`.
    public func undoUse(_ word: String, count: Int = 1) {
        guard count > 0, let stored = storedForm(of: word) else { return }
        mutate(.unuse(stored, count))
    }

    /// Merges words from elsewhere (an older copy kept outside the shared container) and saves.
    /// Use counts are added together; a word already added or blocked here keeps its marks.
    @discardableResult
    public func merge(_ other: [String: WordInfo]) -> Bool {
        for (word, info) in other where Self.isStorable(word) {
            mutate(.merge(word, info))
        }
        return save()
    }

    /// True if there are changes not yet written to disk.
    public var hasUnsavedChanges: Bool { lock.withLock { !pending.isEmpty } }

    /// Merges unsaved changes into the file. Safe to call often; does nothing when there are no
    /// changes. Returns false if the changes couldn't be written: the folder isn't writable, or
    /// the file on disk can't be used (see `fileProblem`), in which case it is left untouched.
    /// Unsaved changes stay in memory and are tried again on the next save.
    @discardableResult
    public func save() -> Bool {
        guard let fileURL else { return false }
        let ops: [PendingOperation] = lock.withLock { pending }
        guard !ops.isEmpty else { return true }
        var merged: [String: WordInfo] = [:]
        var markers = ClearMarkers()
        do {
            try CoordinatedFile.update(fileURL, maximumSize: Self.maximumFileSize) { current in
                switch Self.decode(current) {
                case .words(let fromDisk, let found):
                    merged = fromDisk
                    markers = found
                case .problem(let found): throw FileProblemError(problem: found)
                }
                // Changes made before a clear saved by another copy are dropped; this copy's
                // own clears are recorded for the others, at the time they were made (so a
                // marker from a clock that was ahead is replaced, not kept).
                let before = markers
                _ = Self.replay(ops, onto: &merged, markers: before) { op in
                    switch op.operation {
                    case .clear:
                        markers.erasedAt = op.time
                        markers.generation = max(markers.generation, op.generation) + 1
                    case .clearLearned:
                        markers.learnedClearedAt = op.time
                        markers.generation = max(markers.generation, op.generation) + 1
                    default: break
                    }
                }
                Self.prune(&merged)
                return try Self.encode(merged, markers: markers)
            }
        } catch let error as FileProblemError {
            lock.withLock { problem = error.problem }
            return false
        } catch is CoordinatedFile.ReadError {
            // The file is there but can't be read: leave it alone.
            lock.withLock { problem = .unreadable }
            return false
        } catch {
            return false
        }
        lock.withLock {
            // Remove exactly the changes this save handled (written or dropped); others may
            // have been removed, or added, meanwhile.
            let lastSaved = ops.last?.sequence ?? -1
            pending.removeAll { $0.sequence <= lastSaved }
            // Changes made while saving were stamped with the generation known before it.
            for index in pending.indices where pending[index].generation == knownGeneration {
                pending[index].generation = markers.generation
            }
            knownGeneration = markers.generation
            knownMarkers = markers
            var latest = merged
            for op in pending { Self.apply(op.operation, to: &latest) }
            words = latest
            problem = nil
            revisionCounter += 1
        }
        return true
    }

    private var timestamp: Int { Int(now().timeIntervalSince1970) }
    private var preciseTimestamp: Double { now().timeIntervalSince1970 }

    /// Most unsaved changes kept while the file can't be written. Beyond this, the oldest
    /// usage counts are dropped first; explicit adds, removes and blocks are kept.
    static let maximumPending = 2000

    private func mutate(_ op: Operation) {
        let time = preciseTimestamp
        lock.withLock {
            if fileURL != nil {
                pending.append(PendingOperation(operation: op, time: time, generation: knownGeneration, sequence: nextSequence))
                nextSequence += 1
            }
            if pending.count > Self.maximumPending, let oldestUse = pending.firstIndex(where: {
                if case .use = $0.operation { true } else { false }
            }) {
                pending.remove(at: oldestUse)
            }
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
            info.uses = addingUses(info.uses, count)
            info.lastUsed = max(info.lastUsed, time)
            words[word] = info
        case .unuse(let word, let count):
            guard var info = words[word] else { return }
            info.uses = max(0, info.uses - count)
            if info.added || info.blocked || info.uses > 0 { words[word] = info } else { words[word] = nil }
        case .merge(let word, let other):
            var info = words[word] ?? WordInfo()
            if !info.added && !info.blocked {
                info.added = other.added && !other.blocked
                info.blocked = other.blocked
            }
            info.uses = addingUses(info.uses, other.uses)
            info.lastUsed = max(info.lastUsed, other.lastUsed)
            if info.added || info.blocked || info.uses > 0 { words[word] = info }
        case .delete(let word):
            words[word] = nil
        case .clear:
            words = [:]
        case .clearLearned:
            words = words.filter { $0.value.added || $0.value.blocked }
        }
    }

    /// `a + b`, never below zero or above `maximumUses`, and never overflowing.
    private static func addingUses(_ a: Int, _ b: Int) -> Int {
        let (sum, overflow) = a.addingReportingOverflow(b)
        if overflow { return b < 0 ? 0 : maximumUses }
        return min(max(0, sum), maximumUses)
    }

    /// Words that may be stored: not empty and no longer than `maximumWordLength`.
    private static func isStorable(_ word: String) -> Bool {
        !word.isEmpty && word.count <= maximumWordLength
    }

    /// Drops the least recently used learned words once there are too many.
    private static func prune(_ words: inout [String: WordInfo]) {
        guard words.count > maximumWords else { return }
        let removable = words.filter { !$0.value.added && !$0.value.blocked }
            .sorted { $0.value.lastUsed < $1.value.lastUsed }
        for (word, _) in removable.prefix(words.count - maximumWords) { words[word] = nil }
    }

    /// Reads the file. No file (or an empty one) is an empty dictionary; a file that exists but
    /// can't be read, or is too large, is a problem.
    private static func load(_ url: URL) -> Loaded {
        do {
            return decode(try CoordinatedFile.read(url, maximumSize: maximumFileSize))
        } catch {
            return .problem(.unreadable)
        }
    }

    /// The file's bytes for `words` and `markers`.
    private static func encode(_ words: [String: WordInfo], markers: ClearMarkers) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(FileContents(words: words, markers: markers))
    }

    /// Reads the file's contents. No file (or an empty one) is an empty dictionary.
    private static func decode(_ data: Data?) -> Loaded {
        guard let data, !data.isEmpty else { return .words([:], ClearMarkers()) }
        guard data.count <= maximumFileSize else { return .problem(.unreadable) }
        guard let contents = try? JSONDecoder().decode(LenientFileContents.self, from: data) else {
            return .problem(.unreadable)
        }
        guard contents.version <= fileVersion else { return .problem(.newerVersion(contents.version)) }
        guard contents.version >= 1 else { return .problem(.unreadable) }
        var words: [String: WordInfo] = [:]
        for (word, entry) in contents.words where isStorable(word) {
            if let info = entry.info { words[word] = info }
        }
        return .words(words, contents.markers)
    }
}
