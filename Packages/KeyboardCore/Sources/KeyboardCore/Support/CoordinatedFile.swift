import Foundation

/// Reads and writes small files shared between the app and the keyboard, using file
/// coordination so one process never reads half of what the other is writing.
enum CoordinatedFile {
    /// Reads the file, or nil if it doesn't exist or can't be read.
    static func read(_ url: URL) -> Data? {
        var result: Data?
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
            result = try? Data(contentsOf: readURL)
        }
        return result
    }

    /// Reads the current contents, lets `transform` produce new contents, and writes them,
    /// all while holding the write lock. Returns what was written.
    @discardableResult
    static func update(_ url: URL, _ transform: (Data?) throws -> Data?) throws -> Data? {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var coordinationError: NSError?
        var thrown: Error?
        var written: Data?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: [.forMerging], error: &coordinationError) { writeURL in
            do {
                let current = try? Data(contentsOf: writeURL)
                if let next = try transform(current) {
                    try next.write(to: writeURL, options: .atomic)
                    written = next
                }
            } catch {
                thrown = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let thrown { throw thrown }
        return written
    }
}
