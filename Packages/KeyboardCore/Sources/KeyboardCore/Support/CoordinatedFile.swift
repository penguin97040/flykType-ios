import Foundation

/// Reads and writes small files shared between the app and the keyboard, using file
/// coordination so one process never reads half of what the other is writing.
///
/// A file that doesn't exist reads as nil. Any other read failure (no permission, a damaged
/// disk, a file larger than allowed) is thrown as `CoordinatedFile.ReadError`, so callers never
/// mistake an unreadable file for a missing one and write over it.
enum CoordinatedFile {
    /// The file exists but couldn't be read.
    struct ReadError: Error {
        /// The file is larger than the caller allows.
        var isTooLarge = false
        var underlying: Error?
    }

    /// Reads the file. Returns nil if it doesn't exist; throws `ReadError` if it exists but can't
    /// be read or is larger than `maximumSize` bytes.
    static func read(_ url: URL, maximumSize: Int? = nil) throws -> Data? {
        var result: Result<Data?, Error> = .success(nil)
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
            result = Result { try contents(of: readURL, maximumSize: maximumSize) }
        }
        if let coordinationError {
            if isNoSuchFile(coordinationError) { return nil }
            throw ReadError(underlying: coordinationError)
        }
        return try result.get()
    }

    /// Reads the current contents, lets `transform` produce new contents, and writes them,
    /// all while holding the write lock. Returns what was written. If the file exists but can't
    /// be read, throws `ReadError` and writes nothing.
    @discardableResult
    static func update(_ url: URL, maximumSize: Int? = nil, _ transform: (Data?) throws -> Data?) throws -> Data? {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var coordinationError: NSError?
        var thrown: Error?
        var written: Data?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: [.forMerging], error: &coordinationError) { writeURL in
            do {
                let current = try contents(of: writeURL, maximumSize: maximumSize)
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

    /// Like `update`, but a file that can't be read (no permission, too large) is passed to
    /// `make` as nil and replaced rather than left alone. For erasing.
    static func replace(_ url: URL, maximumSize: Int? = nil, _ make: (Data?) throws -> Data) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var coordinationError: NSError?
        var thrown: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: [.forReplacing], error: &coordinationError) { writeURL in
            do {
                let current = try? contents(of: writeURL, maximumSize: maximumSize)
                try make(current ?? nil).write(to: writeURL, options: .atomic)
            } catch {
                thrown = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let thrown { throw thrown }
    }

    /// Deletes the file under a coordinated write. A file that is already gone is not an error.
    static func remove(_ url: URL) throws {
        var coordinationError: NSError?
        var thrown: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: [.forDeleting], error: &coordinationError) { deleteURL in
            do {
                try FileManager.default.removeItem(at: deleteURL)
            } catch {
                if !isNoSuchFile(error) { thrown = error }
            }
        }
        if let coordinationError, !isNoSuchFile(coordinationError) { throw coordinationError }
        if let thrown { throw thrown }
    }

    /// The file's bytes, or nil if there is no file. Reads at most `maximumSize + 1` bytes, so a
    /// huge file can't use up the keyboard's small memory allowance.
    private static func contents(of url: URL, maximumSize: Int?) throws -> Data? {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            if isNoSuchFile(error) { return nil }
            throw ReadError(underlying: error)
        }
        defer { try? handle.close() }
        do {
            if let maximumSize {
                let data = try handle.read(upToCount: maximumSize + 1) ?? Data()
                if data.count > maximumSize { throw ReadError(isTooLarge: true) }
                return data
            }
            return try handle.readToEnd() ?? Data()
        } catch let error as ReadError {
            throw error
        } catch {
            throw ReadError(underlying: error)
        }
    }

    /// True for "no such file", from Foundation or POSIX. A path that runs through an ordinary
    /// file (`ENOTDIR`) can't hold a file either, so it counts too.
    static func isNoSuchFile(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain, ns.code == NSFileReadNoSuchFileError || ns.code == NSFileNoSuchFileError { return true }
        if isMissingPOSIX(ns) { return true }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError { return isMissingPOSIX(underlying) }
        return false
    }

    private static func isMissingPOSIX(_ error: NSError) -> Bool {
        error.domain == NSPOSIXErrorDomain && (error.code == Int(ENOENT) || error.code == Int(ENOTDIR))
    }
}
