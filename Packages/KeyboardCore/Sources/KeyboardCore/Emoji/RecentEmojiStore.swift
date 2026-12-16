import Foundation

/// Recently used emojis, most recent first, stored as JSON in the shared container.
///
/// A store made with `init(inMemory:)` has no file: its list lasts only as long as the object
/// (used by the keyboard when it has no shared container).
public final class RecentEmojiStore: @unchecked Sendable {
    public static let maximumCount = 32
    /// Larger files are ignored rather than read.
    static let maximumFileSize = 64 * 1024
    /// The file the list is kept in; nil for a store that lives in memory only.
    public let fileURL: URL?
    private let lock = NSLock()
    private var items: [String]

    /// Opens the store at `<folder>/RecentEmoji.json`.
    public convenience init(folder: URL) {
        self.init(fileURL: folder.appendingPathComponent("RecentEmoji.json"))
    }

    /// A store with no file.
    public static func inMemory() -> RecentEmojiStore {
        RecentEmojiStore(fileURL: nil)
    }

    private init(fileURL: URL?) {
        self.fileURL = fileURL
        items = []
        reload()
    }

    /// Recently used emojis, most recent first.
    public var recents: [String] { lock.withLock { items } }

    /// Moves `emoji` to the front, dropping the oldest beyond the maximum, and saves.
    public func record(_ emoji: String) {
        guard !emoji.isEmpty else { return }
        lock.withLock { Self.push(emoji, into: &items) }
        guard let fileURL else { return }
        // A file that exists but can't be read is left alone (the update throws before writing).
        let written = try? CoordinatedFile.update(fileURL, maximumSize: Self.maximumFileSize) { current in
            var latest = Self.decode(current)
            Self.push(emoji, into: &latest)
            return try JSONEncoder().encode(latest)
        }
        if let written { lock.withLock { items = Self.decode(written) } }
    }

    /// Adds emojis kept elsewhere (an older copy outside the shared container) after the ones
    /// already here, and saves. Returns false if they couldn't be written.
    @discardableResult
    public func merge(_ older: [String]) -> Bool {
        let extra = older.filter { !$0.isEmpty }
        guard !extra.isEmpty else { return true }
        func combine(_ list: [String]) -> [String] {
            var result = list
            for emoji in extra where !result.contains(emoji) { result.append(emoji) }
            return Array(result.prefix(Self.maximumCount))
        }
        lock.withLock { items = combine(items) }
        guard let fileURL else { return false }
        guard let written = try? CoordinatedFile.update(fileURL, maximumSize: Self.maximumFileSize, { current in
            try JSONEncoder().encode(combine(Self.decode(current)))
        }) else { return false }
        lock.withLock { items = Self.decode(written) }
        return true
    }

    /// Re-reads the file. No file means an empty list; if the file can't be read, the list in
    /// memory is kept.
    public func reload() {
        guard let fileURL else { return }
        guard let latest = try? Self.decode(CoordinatedFile.read(fileURL, maximumSize: Self.maximumFileSize)) else { return }
        lock.withLock { items = latest }
    }

    /// Forgets every recent emoji. Returns false if the file couldn't be written.
    @discardableResult
    public func clear() -> Bool {
        lock.withLock { items = [] }
        guard let fileURL else { return true }
        do {
            try CoordinatedFile.remove(fileURL)
            return true
        } catch {
            return false
        }
    }

    private static func push(_ emoji: String, into list: inout [String]) {
        list.removeAll { $0 == emoji }
        list.insert(emoji, at: 0)
        if list.count > maximumCount { list.removeLast(list.count - maximumCount) }
    }

    static func decode(_ data: Data?) -> [String] {
        guard let data, let list = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Array(list.prefix(maximumCount))
    }
}
