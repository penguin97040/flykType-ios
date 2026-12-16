import Foundation

/// Earlier builds kept the keyboard's learned words and recent emojis in its own folder when it
/// had no shared container. Now they are kept in memory only in that case. This moves anything
/// left in that old folder into the shared container, then deletes it.
public enum LegacyLocalData {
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
            let old = UserDictionary(folder: legacyFolder, language: language)
            guard let oldURL = old.fileURL, fileManager.fileExists(atPath: oldURL.path) else { continue }
            guard old.fileProblem == nil else {
                leftBehind = true
                continue
            }
            let words = old.snapshot.words
            if !words.isEmpty {
                let shared = UserDictionary(folder: sharedFolder, language: language)
                guard shared.merge(words) else {
                    leftBehind = true
                    continue
                }
            }
            if (try? CoordinatedFile.remove(oldURL)) == nil { leftBehind = true }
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
