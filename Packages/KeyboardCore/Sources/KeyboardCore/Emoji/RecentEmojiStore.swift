import Foundation

/// Recently used emojis, most recent first, stored as JSON in the shared container.
public final class RecentEmojiStore: @unchecked Sendable {
    public static let maximumCount = 32
    public let fileURL: URL
    private let lock = NSLock()
    private var items: [String]

    /// Opens the store at `<folder>/RecentEmoji.json`.
    public init(folder: URL) {
        fileURL = folder.appendingPathComponent("RecentEmoji.json")
        items = Self.decode(CoordinatedFile.read(fileURL))
    }

    /// Recently used emojis, most recent first.
    public var recents: [String] { lock.withLock { items } }

    /// Moves `emoji` to the front, dropping the oldest beyond the maximum, and saves.
    public func record(_ emoji: String) {
        guard !emoji.isEmpty else { return }
        lock.withLock { Self.push(emoji, into: &items) }
        let written = try? CoordinatedFile.update(fileURL) { current in
            var latest = Self.decode(current)
            Self.push(emoji, into: &latest)
            return try JSONEncoder().encode(latest)
        }
        if let written { lock.withLock { items = Self.decode(written) } }
    }

    /// Re-reads the file.
    public func reload() {
        let latest = Self.decode(CoordinatedFile.read(fileURL))
        lock.withLock { items = latest }
    }

    public func clear() {
        lock.withLock { items = [] }
        _ = try? CoordinatedFile.update(fileURL) { _ in try JSONEncoder().encode([String]()) }
    }

    private static func push(_ emoji: String, into list: inout [String]) {
        list.removeAll { $0 == emoji }
        list.insert(emoji, at: 0)
        if list.count > maximumCount { list.removeLast(list.count - maximumCount) }
    }

    private static func decode(_ data: Data?) -> [String] {
        guard let data, let list = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Array(list.prefix(maximumCount))
    }
}
