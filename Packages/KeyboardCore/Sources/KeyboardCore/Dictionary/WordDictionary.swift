import Foundation

/// Why a dictionary file could not be opened.
public enum DictionaryError: Error, Equatable, Sendable {
    case cannotOpen(String)
    case tooSmall
    case badMagic
    case unsupportedVersion(UInt32)
    case corrupt(String)
}

/// Fixed numbers of the `.fkd` format (see docs/ARCHITECTURE.md, "Dictionary file").
enum FKD {
    static let magic: [UInt8] = Array("FKD1".utf8)
    static let version: UInt32 = 1
    static let headerSize = 64
    static let entrySize = 12
    static let localeOffset = 36
    static let localeSize = 16
}

/// Bytes kept alive for the life of a dictionary: either a read-only memory map or a private copy.
final class DictionaryStorage: @unchecked Sendable {
    let bytes: UnsafeRawBufferPointer
    private let unmap: (() -> Void)?

    /// Maps a file read-only. Pages are loaded by the system as they're touched, so a large
    /// dictionary costs little resident memory.
    init(mapping url: URL) throws {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { throw DictionaryError.cannotOpen(url.lastPathComponent) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw DictionaryError.cannotOpen(url.lastPathComponent) }
        let size = Int(info.st_size)
        guard size >= FKD.headerSize else { throw DictionaryError.tooSmall }
        guard let address = mmap(nil, size, PROT_READ, MAP_PRIVATE, fd, 0), address != MAP_FAILED else {
            throw DictionaryError.cannotOpen(url.lastPathComponent)
        }
        bytes = UnsafeRawBufferPointer(start: UnsafeRawPointer(address), count: size)
        unmap = { munmap(address, size) }
    }

    /// Copies the bytes (used for in-memory dictionaries in tests and fixtures).
    init(copying data: Data) {
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: max(data.count, 1), alignment: 8)
        data.copyBytes(to: buffer.bindMemory(to: UInt8.self), count: data.count)
        bytes = UnsafeRawBufferPointer(start: buffer.baseAddress, count: data.count)
        unmap = { buffer.deallocate() }
    }

    deinit { unmap?() }

    @inline(__always) func u32(_ offset: Int) -> UInt32 {
        UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
    }

    @inline(__always) func u8(_ offset: Int) -> UInt8 {
        bytes[offset]
    }
}

/// A bundled word list in the `.fkd` format, opened without parsing.
///
/// Entries are grouped by key-form length (most frequent first within a length) and can be
/// looked up by exact key form through the sorted index.
public final class WordDictionary: @unchecked Sendable {
    /// Per-entry flags stored in the file.
    public struct Flags: OptionSet, Hashable, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }
        /// The display form has capital letters (a proper noun or acronym).
        public static let hasCapitals = Flags(rawValue: 1 << 0)
        /// Only offered when the taps match it exactly.
        public static let offensive = Flags(rawValue: 1 << 1)
        /// Added for New Zealand use.
        public static let nzSpecific = Flags(rawValue: 1 << 2)
    }

    /// One word in the dictionary.
    public struct Entry: Hashable, Sendable {
        /// Position of the entry in the file.
        public var index: Int
        /// The word as shown to the user ("don't", "Māori").
        public var display: String
        /// The folded form that is matched against taps ("dont", "maori").
        public var keyForm: String
        /// 0–255 on a logarithmic scale; 255 is the most common word.
        public var frequency: UInt8
        public var flags: Flags
    }

    let storage: DictionaryStorage
    /// Locale written in the header, for example "en-NZ".
    public let locale: String
    public let wordCount: Int
    /// Longest key form, in Unicode scalars.
    public let maxKeyLength: Int
    let lengthIndexOffset: Int
    let entriesOffset: Int
    let sortedIndexOffset: Int
    let stringPoolOffset: Int
    let stringPoolSize: Int

    /// Opens a dictionary file by memory-mapping it.
    public convenience init(contentsOf url: URL) throws {
        try self.init(storage: DictionaryStorage(mapping: url))
    }

    /// Opens a dictionary held in memory.
    public convenience init(data: Data) throws {
        try self.init(storage: DictionaryStorage(copying: data))
    }

    init(storage: DictionaryStorage) throws {
        self.storage = storage
        let size = storage.bytes.count
        guard size >= FKD.headerSize else { throw DictionaryError.tooSmall }
        guard Array(storage.bytes[0..<4]) == FKD.magic else { throw DictionaryError.badMagic }
        let version = storage.u32(4)
        guard version == FKD.version else { throw DictionaryError.unsupportedVersion(version) }

        wordCount = Int(storage.u32(8))
        maxKeyLength = Int(storage.u32(12))
        lengthIndexOffset = Int(storage.u32(16))
        entriesOffset = Int(storage.u32(20))
        sortedIndexOffset = Int(storage.u32(24))
        stringPoolOffset = Int(storage.u32(28))
        stringPoolSize = Int(storage.u32(32))

        let localeBytes = storage.bytes[FKD.localeOffset..<(FKD.localeOffset + FKD.localeSize)].prefix { $0 != 0 }
        locale = String(decoding: localeBytes, as: UTF8.self)

        func check(_ offset: Int, _ length: Int, _ what: String) throws {
            guard offset >= FKD.headerSize, length >= 0, offset <= size, length <= size - offset else {
                throw DictionaryError.corrupt("\(what) is outside the file")
            }
        }
        guard maxKeyLength < 1024, wordCount < 50_000_000 else { throw DictionaryError.corrupt("header values out of range") }
        try check(lengthIndexOffset, (maxKeyLength + 1) * 8, "length index")
        try check(entriesOffset, wordCount * FKD.entrySize, "entries")
        try check(sortedIndexOffset, wordCount * 4, "sorted index")
        try check(stringPoolOffset, stringPoolSize, "string pool")

        // Length index: groups must stay within the entry table.
        var total = 0
        for length in 0...maxKeyLength {
            let first = Int(storage.u32(lengthIndexOffset + length * 8))
            let count = Int(storage.u32(lengthIndexOffset + length * 8 + 4))
            guard first <= wordCount, count <= wordCount - first else {
                throw DictionaryError.corrupt("length index entry \(length) is out of range")
            }
            total += count
        }
        guard total == wordCount else { throw DictionaryError.corrupt("length index does not cover every entry") }

        // Every string must sit inside the pool, and the sorted index must name real entries.
        for i in 0..<wordCount {
            let base = entriesOffset + i * FKD.entrySize
            let displayOffset = Int(storage.u32(base))
            let keyOffset = Int(storage.u32(base + 4))
            let displayLength = Int(storage.u8(base + 8))
            let keyLength = Int(storage.u8(base + 9))
            guard displayOffset + displayLength <= stringPoolSize, keyOffset + keyLength <= stringPoolSize, keyLength > 0 else {
                throw DictionaryError.corrupt("entry \(i) points outside the string pool")
            }
            guard Int(storage.u32(sortedIndexOffset + i * 4)) < wordCount else {
                throw DictionaryError.corrupt("sorted index entry \(i) is out of range")
            }
        }
    }

    /// Entry numbers of all words whose key form has `length` letters.
    public func entryRange(forKeyLength length: Int) -> Range<Int> {
        guard length >= 0, length <= maxKeyLength else { return 0..<0 }
        let first = Int(storage.u32(lengthIndexOffset + length * 8))
        let count = Int(storage.u32(lengthIndexOffset + length * 8 + 4))
        return first..<(first + count)
    }

    /// All words whose key form has `length` letters, most frequent first.
    public func entries(withKeyLength length: Int) -> [Entry] {
        entryRange(forKeyLength: length).map(entry(at:))
    }

    /// The entry at `index` (0..<wordCount).
    public func entry(at index: Int) -> Entry {
        Entry(index: index, display: display(at: index), keyForm: keyForm(at: index), frequency: frequency(at: index), flags: flags(at: index))
    }

    public func display(at index: Int) -> String {
        let base = entriesOffset + index * FKD.entrySize
        return string(offset: Int(storage.u32(base)), length: Int(storage.u8(base + 8)))
    }

    public func keyForm(at index: Int) -> String {
        String(decoding: keyBytes(at: index), as: UTF8.self)
    }

    public func frequency(at index: Int) -> UInt8 {
        storage.u8(entriesOffset + index * FKD.entrySize + 10)
    }

    public func flags(at index: Int) -> Flags {
        Flags(rawValue: storage.u8(entriesOffset + index * FKD.entrySize + 11))
    }

    /// The UTF-8 bytes of an entry's key form, straight from the mapped file.
    func keyBytes(at index: Int) -> UnsafeRawBufferPointer {
        let base = entriesOffset + index * FKD.entrySize
        let offset = stringPoolOffset + Int(storage.u32(base + 4))
        let length = Int(storage.u8(base + 9))
        return UnsafeRawBufferPointer(rebasing: storage.bytes[offset..<(offset + length)])
    }

    private func string(offset: Int, length: Int) -> String {
        let start = stringPoolOffset + offset
        return String(decoding: UnsafeRawBufferPointer(rebasing: storage.bytes[start..<(start + length)]), as: UTF8.self)
    }

    /// Every entry whose key form is exactly `keyForm`, most frequent first.
    public func entries(forKeyForm keyForm: String) -> [Entry] {
        entryIndices(forKeyForm: keyForm).map(entry(at:))
    }

    /// Every entry whose display form matches `word`, ignoring case. Uses the word's key form to find them.
    public func entries(matching word: String, language: KeyboardLanguage) -> [Entry] {
        guard let key = KeyForm.make(word, language: language) else { return [] }
        let lowered = word.lowercased()
        return entries(forKeyForm: key).filter { $0.display.lowercased() == lowered }
    }

    /// True if any entry has this key form.
    public func contains(keyForm: String) -> Bool {
        !entryIndices(forKeyForm: keyForm).isEmpty
    }

    /// The most frequent entries whose key form starts with `prefix` and is longer than it, most
    /// frequent first, skipping entries with any of `excluding`. Every matching entry is looked
    /// at (the index is in key order, so stopping early would only see the alphabetically first
    /// ones), unless `scanLimit` is given. A one-letter prefix can match tens of thousands.
    public func completions(ofKeyPrefix prefix: String, limit: Int, excluding: Flags = [], scanLimit: Int? = nil) -> [Entry] {
        let target = Array(prefix.utf8)
        guard !target.isEmpty, limit > 0 else { return [] }
        var position = lowerBound(target)
        var best: [(index: Int, frequency: UInt8)] = []
        var scanned = 0
        while position < wordCount, scanned < (scanLimit ?? Int.max) {
            let index = sortedEntry(position)
            let bytes = keyBytes(at: index)
            guard bytes.count >= target.count, zip(bytes, target).allSatisfy({ $0 == $1 }) else { break }
            position += 1
            scanned += 1
            guard bytes.count > target.count, flags(at: index).isDisjoint(with: excluding) else { continue }
            let frequency = frequency(at: index)
            if best.count == limit, let last = best.last, last.frequency >= frequency { continue }
            let insertAt = best.firstIndex { $0.frequency < frequency } ?? best.count
            best.insert((index, frequency), at: insertAt)
            if best.count > limit { best.removeLast() }
        }
        return best.map { entry(at: $0.index) }
    }

    /// The first position in the sorted index whose key form is not less than `target`.
    private func lowerBound(_ target: [UInt8]) -> Int {
        var low = 0
        var high = wordCount
        while low < high {
            let mid = (low + high) / 2
            if compare(sortedEntry(mid), target) < 0 { low = mid + 1 } else { high = mid }
        }
        return low
    }

    func entryIndices(forKeyForm keyForm: String) -> [Int] {
        let target = Array(keyForm.utf8)
        var result: [Int] = []
        var position = lowerBound(target)
        while position < wordCount {
            let index = sortedEntry(position)
            guard compare(index, target) == 0 else { break }
            result.append(index)
            position += 1
        }
        return result
    }

    @inline(__always) private func sortedEntry(_ position: Int) -> Int {
        Int(storage.u32(sortedIndexOffset + position * 4))
    }

    /// Byte-wise comparison of an entry's key form with `target`.
    private func compare(_ index: Int, _ target: [UInt8]) -> Int {
        let bytes = keyBytes(at: index)
        let n = min(bytes.count, target.count)
        for i in 0..<n where bytes[i] != target[i] {
            return bytes[i] < target[i] ? -1 : 1
        }
        return bytes.count == target.count ? 0 : (bytes.count < target.count ? -1 : 1)
    }
}
