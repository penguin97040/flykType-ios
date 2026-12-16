import Foundation

/// Earlier builds kept the keyboard's learned words and recent emojis in its own folder when it
/// had no shared container. Now they are kept in memory only in that case. This moves anything
/// left in that old folder into the shared container, then deletes it.
///
/// Once a language's words are merged, a marker file is written in the shared container
/// (`LegacyMigration/<language>.done`). A later run that finds the marker never merges that
/// language again, so if the old file couldn't be deleted its use counts aren't added twice.
///
/// An old file last changed at or before the shared dictionary was erased is deleted without
/// merging, so erased words don't come back when Full Access is turned on later. One changed
/// at or before learned words were deleted contributes only its added and blocked words.
public enum LegacyLocalData {
    /// The marker saying `language`'s old words were merged into `sharedFolder`.
    static func markerURL(for language: KeyboardLanguage, in sharedFolder: URL) -> URL {
        sharedFolder.appendingPathComponent("LegacyMigration", isDirectory: true)
            .appendingPathComponent("\(language.rawValue).done")
    }

    /// Merges the user dictionaries and recent emojis in `legacyFolder` into those in
    /// `sharedFolder`, deleting each old file once its contents are saved in the shared one.
    /// A file that can't be read, or whose contents can't be saved, is left where it is.
    /// Returns true if nothing is left behind.
    @discardableResult
    public static func migrate(from legacyFolder: URL, into sharedFolder: URL) -> Bool {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: legacyFolder.path),
              legacyFolder.standardizedFileURL != sharedFolder.standardizedFileURL
        else { return true }
        var leftBehind = false

        for language in KeyboardLanguage.allCases {
            let oldURL = legacyFolder.appendingPathComponent("UserDictionary", isDirectory: true)
                .appendingPathComponent("\(language.rawValue).json")
            guard fileManager.fileExists(atPath: oldURL.path) else { continue }
            let marker = markerURL(for: language, in: sharedFolder)
            if !fileManager.fileExists(atPath: marker.path) {
                let old = UserDictionary(folder: legacyFolder, language: language)
                guard old.fileProblem == nil else {
                    leftBehind = true
                    continue
                }
                let shared = UserDictionary(folder: sharedFolder, language: language)
                var words = old.snapshot.words
                let changed = (try? fileManager.attributesOfItem(atPath: oldURL.path)[.modificationDate]) as? Date
                if let changed {
                    if let erased = shared.erasedAt, changed <= erased {
                        words = [:]
                    } else if let cleared = shared.learnedClearedAt, changed <= cleared {
                        words = words.filter { $0.value.added || $0.value.blocked }
                    }
                }
                if !words.isEmpty {
                    guard shared.merge(words) else {
                        leftBehind = true
                        continue
                    }
                }
                // Recorded before deleting, so a failed delete can't lead to a second merge.
                do {
                    try fileManager.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try Data().write(to: marker, options: .atomic)
                } catch {
                    // Without the marker, deleting the old file is the only guard: try it anyway.
                }
            }
            if (try? CoordinatedFile.remove(oldURL)) == nil {
                leftBehind = true
                // A second guard in case the marker couldn't be written either: empty the old
                // file in place (this can work in a folder where files can't be deleted).
                if !fileManager.fileExists(atPath: marker.path) {
                    try? Data(#"{"version":1,"words":{}}"#.utf8).write(to: oldURL)
                }
            }
        }

        let oldRecentsURL = legacyFolder.appendingPathComponent("RecentEmoji.json")
        if fileManager.fileExists(atPath: oldRecentsURL.path) {
            let old = RecentEmojiStore(folder: legacyFolder).recents
            if old.isEmpty || RecentEmojiStore(folder: sharedFolder).merge(old) {
                if (try? CoordinatedFile.remove(oldRecentsURL)) == nil { leftBehind = true }
            } else {
                leftBehind = true
            }
        }

        // Tidy away the folders if nothing else is in them.
        let dictionaryFolder = legacyFolder.appendingPathComponent("UserDictionary", isDirectory: true)
        for folder in [dictionaryFolder, legacyFolder] {
            if let contents = try? fileManager.contentsOfDirectory(atPath: folder.path), contents.isEmpty {
                try? fileManager.removeItem(at: folder)
            }
        }
        return !leftBehind
    }
}
