import Foundation

/// Writes word lists in the `.fkd` format. Used by tests and fixtures; the bundled dictionaries
/// come from the Python tools, which follow the same rules.
///
/// Ordering rules (the format leaves ties open, so these keep the output reproducible):
/// - Words with the same display form are merged: highest frequency, flags combined.
/// - Words with no key form on the language's layout are left out, as are words whose display
///   or key form is longer than 255 UTF-8 bytes.
/// - Flag bit 0 is set whenever the display form has a capital letter.
/// - Entries: key length (scalars) ascending, then frequency descending, then key-form bytes,
///   then display bytes.
/// - Length index: empty lengths point at where their group would start, with a count of zero.
/// - Sorted index: key-form bytes, then frequency descending, then entry number.
/// - String pool: for each entry in order, its display form then its key form, each written
///   once and shared by every later use of the same string.
public enum DictionaryWriter {
    /// One input word.
    public struct Word: Hashable, Sendable {
        public var display: String
        public var frequency: UInt8
        public var flags: UInt8

        public init(_ display: String, frequency: UInt8, flags: UInt8 = 0) {
            self.display = display
            self.frequency = frequency
            self.flags = flags
        }
    }

    struct Prepared {
        var display: [UInt8]
        var key: [UInt8]
        var keyScalars: Int
        var frequency: UInt8
        var flags: UInt8
    }

    /// Builds the file bytes for `words` in `language`.
    public static func makeData(words: [Word], language: KeyboardLanguage) -> Data {
        makeData(words: words, language: language, locale: language.rawValue)
    }

    /// Convenience for tuples of (display, frequency, flags).
    public static func makeData(_ words: [(String, UInt8, UInt8)], language: KeyboardLanguage) -> Data {
        makeData(words: words.map { Word($0.0, frequency: $0.1, flags: $0.2) }, language: language)
    }

    /// Writes the file for `words` to `url`.
    public static func write(words: [Word], language: KeyboardLanguage, to url: URL) throws {
        try makeData(words: words, language: language).write(to: url, options: .atomic)
    }

    static func makeData(words: [Word], language: KeyboardLanguage, locale: String) -> Data {
        // Merge duplicates by display form.
        var merged: [String: Word] = [:]
        var order: [String] = []
        for word in words {
            if var existing = merged[word.display] {
                existing.frequency = max(existing.frequency, word.frequency)
                existing.flags |= word.flags
                merged[word.display] = existing
            } else {
                merged[word.display] = word
                order.append(word.display)
            }
        }

        var prepared: [Prepared] = []
        prepared.reserveCapacity(order.count)
        for display in order {
            let word = merged[display]!
            guard let key = KeyForm.make(display, language: language) else { continue }
            let displayBytes = Array(display.utf8)
            let keyBytes = Array(key.utf8)
            guard displayBytes.count <= 255, keyBytes.count <= 255 else { continue }
            var flags = word.flags
            if display.contains(where: { $0.isUppercase }) { flags |= 1 }
            prepared.append(Prepared(display: displayBytes, key: keyBytes, keyScalars: key.unicodeScalars.count, frequency: word.frequency, flags: flags))
        }

        prepared.sort { a, b in
            if a.keyScalars != b.keyScalars { return a.keyScalars < b.keyScalars }
            if a.frequency != b.frequency { return a.frequency > b.frequency }
            if a.key != b.key { return a.key.lexicographicallyPrecedes(b.key) }
            return a.display.lexicographicallyPrecedes(b.display)
        }

        let wordCount = prepared.count
        let maxKeyLength = prepared.last?.keyScalars ?? 0

        // String pool with shared strings.
        var pool: [UInt8] = []
        var poolOffsets: [[UInt8]: UInt32] = [:]
        func intern(_ bytes: [UInt8]) -> UInt32 {
            if let offset = poolOffsets[bytes] { return offset }
            let offset = UInt32(pool.count)
            pool.append(contentsOf: bytes)
            poolOffsets[bytes] = offset
            return offset
        }
        var displayOffsets: [UInt32] = []
        var keyOffsets: [UInt32] = []
        displayOffsets.reserveCapacity(wordCount)
        keyOffsets.reserveCapacity(wordCount)
        for entry in prepared {
            displayOffsets.append(intern(entry.display))
            keyOffsets.append(intern(entry.key))
        }

        let sorted = (0..<wordCount).sorted { a, b in
            let ea = prepared[a], eb = prepared[b]
            if ea.key != eb.key { return ea.key.lexicographicallyPrecedes(eb.key) }
            if ea.frequency != eb.frequency { return ea.frequency > eb.frequency }
            return a < b
        }

        let lengthIndexOffset = FKD.headerSize
        let entriesOffset = lengthIndexOffset + (maxKeyLength + 1) * 8
        let sortedIndexOffset = entriesOffset + wordCount * FKD.entrySize
        let stringPoolOffset = sortedIndexOffset + wordCount * 4

        var out = [UInt8]()
        out.reserveCapacity(stringPoolOffset + pool.count)
        func u32(_ value: Int) { u32(UInt32(value)) }
        func u32(_ value: UInt32) {
            out.append(UInt8(value & 0xFF))
            out.append(UInt8((value >> 8) & 0xFF))
            out.append(UInt8((value >> 16) & 0xFF))
            out.append(UInt8((value >> 24) & 0xFF))
        }

        // Header.
        out.append(contentsOf: FKD.magic)
        u32(FKD.version)
        u32(wordCount)
        u32(maxKeyLength)
        u32(lengthIndexOffset)
        u32(entriesOffset)
        u32(sortedIndexOffset)
        u32(stringPoolOffset)
        u32(pool.count)
        var localeBytes = Array(locale.utf8.prefix(FKD.localeSize))
        localeBytes += [UInt8](repeating: 0, count: FKD.localeSize - localeBytes.count)
        out.append(contentsOf: localeBytes)
        out.append(contentsOf: [UInt8](repeating: 0, count: 12))

        // Length index.
        var position = 0
        for length in 0...maxKeyLength {
            let first = position
            while position < wordCount && prepared[position].keyScalars == length { position += 1 }
            u32(first)
            u32(position - first)
        }

        // Entries.
        for (i, entry) in prepared.enumerated() {
            u32(displayOffsets[i])
            u32(keyOffsets[i])
            out.append(UInt8(entry.display.count))
            out.append(UInt8(entry.key.count))
            out.append(entry.frequency)
            out.append(entry.flags)
        }

        for index in sorted { u32(index) }
        out.append(contentsOf: pool)
        return Data(out)
    }
}
