import Foundation
import Testing
@testable import KeyboardCore

/// Files that can't be read, damaged values, in-memory storage and moving old local data.
@Suite(.serialized) struct StorageSafetyTests {
    private static func writeDictionary(_ json: String, in folder: URL, language: KeyboardLanguage = .enNZ) throws -> URL {
        let url = folder.appendingPathComponent("UserDictionary/\(language.rawValue).json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(json.utf8).write(to: url)
        return url
    }

    private static func setPermissions(_ mode: Int, of url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }

    // MARK: Unreadable files

    @Test func aMissingFileReadsAsNil() throws {
        let folder = Fixtures.temporaryFolder()
        #expect(try CoordinatedFile.read(folder.appendingPathComponent("nothing.json")) == nil)
        #expect(try CoordinatedFile.read(Fixtures.unwritableFolder().appendingPathComponent("inside.json")) == nil)
    }

    @Test func aFileWithoutReadPermissionIsNeverOverwritten() throws {
        let folder = Fixtures.temporaryFolder()
        let user = UserDictionary(folder: folder, language: .enNZ)
        user.add("kiwi")
        user.recordUse("kiwi")
        #expect(user.save())
        let url = try #require(user.fileURL)
        let original = try Data(contentsOf: url)

        try Self.setPermissions(0o000, of: url)
        defer { try? Self.setPermissions(0o644, of: url) }

        #expect(throws: CoordinatedFile.ReadError.self) { try CoordinatedFile.read(url) }
        user.recordUse("mate")
        #expect(!user.save())
        #expect(user.fileProblem == .unreadable)
        #expect(user.hasUnsavedChanges)

        let reopened = UserDictionary(folder: folder, language: .enNZ)
        #expect(reopened.fileProblem == .unreadable)
        reopened.recordUse("sweet")
        #expect(!reopened.save())

        try Self.setPermissions(0o644, of: url)
        #expect(try Data(contentsOf: url) == original)
        // Once it can be read again, the waiting changes merge in.
        #expect(user.save())
        #expect(UserDictionary(folder: folder, language: .enNZ).info(for: "mate")?.uses == 1)
        #expect(UserDictionary(folder: folder, language: .enNZ).isAdded("kiwi"))
    }

    @Test func aFileTooLargeToReadIsNeverOverwritten() throws {
        let folder = Fixtures.temporaryFolder()
        let padding = String(repeating: " ", count: UserDictionary.maximumFileSize)
        let url = try Self.writeDictionary(#"{"version":1,"words":{"kiwi":{"added":true}}}"# + padding, in: folder)
        let original = try Data(contentsOf: url)
        let user = UserDictionary(folder: folder, language: .enNZ)
        #expect(user.fileProblem == .unreadable)
        #expect(user.items().isEmpty)
        #expect(!user.add("ponga"))
        #expect(try Data(contentsOf: url) == original)
    }

    @Test func unreadableRecentEmojiFileIsLeftAlone() throws {
        let folder = Fixtures.temporaryFolder()
        let store = RecentEmojiStore(folder: folder)
        store.record("🥝")
        let url = try #require(store.fileURL)
        let original = try Data(contentsOf: url)
        try Self.setPermissions(0o000, of: url)
        defer { try? Self.setPermissions(0o644, of: url) }
        store.record("😀")
        store.reload()
        #expect(store.recents == ["😀", "🥝"])
        try Self.setPermissions(0o644, of: url)
        #expect(try Data(contentsOf: url) == original)
    }

    // MARK: Damaged values

    @Test func hugeAndNegativeNumbersNeverCrash() throws {
        let folder = Fixtures.temporaryFolder()
        let json = """
        {"version":1,"words":{
          "huge":{"uses":2,"lastUsed":1e300},
          "intmax":{"uses":9223372036854775807,"lastUsed":9223372036854775807},
          "negative":{"uses":-4,"lastUsed":-5,"added":true},
          "negativedouble":{"uses":1,"lastUsed":-1.5},
          "edge":{"uses":1,"lastUsed":9223372036854775808},
          "hugeuses":{"uses":1e300,"lastUsed":1}
        }}
        """
        _ = try Self.writeDictionary(json, in: folder)
        let user = UserDictionary(folder: folder, language: .enNZ)
        #expect(user.fileProblem == nil)
        #expect(user.info(for: "huge")?.lastUsed == Int.max)
        #expect(user.info(for: "intmax")?.lastUsed == Int.max)
        #expect(user.info(for: "intmax")?.uses == UserDictionary.maximumUses)
        #expect(user.info(for: "negative")?.lastUsed == 0)
        #expect(user.info(for: "negative")?.uses == 0)
        #expect(user.info(for: "negativedouble")?.lastUsed == 0)
        #expect(user.info(for: "edge")?.lastUsed == Int.max)
        // A use count that isn't a whole number is a bad entry, so it is skipped.
        #expect(user.info(for: "hugeuses") == nil)

        // Counting on from the cap stays at the cap.
        user.recordUse("intmax")
        user.recordUse("huge")
        #expect(user.save())
        #expect(user.info(for: "intmax")?.uses == UserDictionary.maximumUses)
        #expect(UserDictionary(folder: folder, language: .enNZ).info(for: "intmax")?.uses == UserDictionary.maximumUses)
    }

    @Test func timestampsFromDecimalsAreClamped() {
        #expect(UserDictionary.WordInfo.seconds(1e300) == Int.max)
        #expect(UserDictionary.WordInfo.seconds(.infinity) == 0)
        #expect(UserDictionary.WordInfo.seconds(-.infinity) == 0)
        #expect(UserDictionary.WordInfo.seconds(.nan) == 0)
        #expect(UserDictionary.WordInfo.seconds(-1) == 0)
        #expect(UserDictionary.WordInfo.seconds(0x1p63) == Int.max)
        #expect(UserDictionary.WordInfo.seconds(1_700_000_000.9) == 1_700_000_000)
    }

    @Test func overlongWordsAreSkippedAndNeverStored() throws {
        let folder = Fixtures.temporaryFolder()
        let long = String(repeating: "a", count: UserDictionary.maximumWordLength + 1)
        let fits = String(repeating: "b", count: UserDictionary.maximumWordLength)
        _ = try Self.writeDictionary(#"{"version":1,"words":{"\#(long)":{"added":true},"\#(fits)":{"added":true}}}"#, in: folder)
        let user = UserDictionary(folder: folder, language: .enNZ)
        #expect(user.fileProblem == nil)
        #expect(user.info(for: long) == nil)
        #expect(user.isAdded(fits))
        #expect(!user.add(long + "c"))
        user.recordUse(long)
        #expect(user.info(for: long) == nil)
    }

    // MARK: Taking back a use

    @Test func undoUseTakesBackOneUse() {
        let folder = Fixtures.temporaryFolder()
        let user = UserDictionary(folder: folder, language: .enNZ)
        user.recordUse("mate")
        user.recordUse("mate")
        #expect(user.save())
        user.undoUse("mate")
        #expect(user.info(for: "mate")?.uses == 1)
        user.undoUse("mate")
        #expect(user.info(for: "mate") == nil)
        user.add("kiwi")
        user.recordUse("kiwi")
        user.undoUse("kiwi")
        user.undoUse("kiwi")
        #expect(user.isAdded("kiwi"))
        #expect(user.info(for: "kiwi")?.uses == 0)
        #expect(user.save())
        let reopened = UserDictionary(folder: folder, language: .enNZ)
        #expect(reopened.info(for: "mate") == nil)
        #expect(reopened.isAdded("kiwi"))
    }

    // MARK: Memory only

    @Test func anInMemoryDictionaryWritesNothing() {
        let user = UserDictionary(inMemoryFor: .enNZ)
        #expect(user.isInMemory)
        #expect(user.fileURL == nil)
        #expect(!user.add("ponga"))
        #expect(user.isAdded("ponga"))
        user.recordUse("mate")
        #expect(user.info(for: "mate")?.uses == 1)
        #expect(!user.hasUnsavedChanges)
        #expect(!user.save())
        user.reload()
        #expect(user.isAdded("ponga"))
        #expect(user.deleteAll() == false)
        #expect(user.items().isEmpty)

        let recents = RecentEmojiStore.inMemory()
        recents.record("🥝")
        #expect(recents.recents == ["🥝"])
        #expect(recents.fileURL == nil)
        recents.reload()
        #expect(recents.recents == ["🥝"])
    }

    @MainActor
    @Test func withoutAContainerTheKeyboardLearnsInMemoryOnly() {
        let resources = BundleLanguageResources(bundle: .main, subdirectory: nil, containerURL: nil)
        let user = resources.userDictionary(for: .enNZ)
        #expect(user?.isInMemory == true)
        #expect(resources.userDictionary(for: .enNZ) === user)
        #expect(resources.loadedUserDictionaries.count == 1)
    }

    @Test func clearingRecentEmojisRemovesTheFile() throws {
        let folder = Fixtures.temporaryFolder()
        let store = RecentEmojiStore(folder: folder)
        store.record("🥝")
        let url = try #require(store.fileURL)
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(store.clear())
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(RecentEmojiStore(folder: folder).recents.isEmpty)
        #expect(store.clear())
    }

    // MARK: Moving old local data

    @Test func legacyLocalDataIsMergedThenDeleted() throws {
        let legacy = Fixtures.temporaryFolder().appendingPathComponent("flykType", isDirectory: true)
        let shared = Fixtures.temporaryFolder()

        let oldEnglish = UserDictionary(folder: legacy, language: .enNZ)
        oldEnglish.add("ponga")
        oldEnglish.recordUse("mate")
        oldEnglish.recordUse("mate")
        oldEnglish.block("heck")
        #expect(oldEnglish.save())
        let oldRussian = UserDictionary(folder: legacy, language: .ruRU)
        oldRussian.recordUse("привет")
        #expect(oldRussian.save())
        let oldRecents = RecentEmojiStore(folder: legacy)
        oldRecents.record("🥝")
        oldRecents.record("😀")

        let sharedEnglish = UserDictionary(folder: shared, language: .enNZ)
        sharedEnglish.recordUse("mate")
        sharedEnglish.add("heck")
        #expect(sharedEnglish.save())
        RecentEmojiStore(folder: shared).record("👍")

        #expect(LegacyLocalData.migrate(from: legacy, into: shared))

        let english = UserDictionary(folder: shared, language: .enNZ)
        #expect(english.isAdded("ponga"))
        #expect(english.info(for: "mate")?.uses == 3)
        // A word already marked in the shared list keeps its mark.
        #expect(english.isAdded("heck"))
        #expect(!english.isBlocked("heck"))
        #expect(UserDictionary(folder: shared, language: .ruRU).info(for: "привет")?.uses == 1)
        #expect(RecentEmojiStore(folder: shared).recents == ["👍", "😀", "🥝"])
        #expect(!FileManager.default.fileExists(atPath: legacy.path))

        // Running again with nothing left does nothing.
        #expect(LegacyLocalData.migrate(from: legacy, into: shared))
        #expect(UserDictionary(folder: shared, language: .enNZ).info(for: "mate")?.uses == 3)
    }

    @Test func legacyWordsAreNeverMergedTwice() throws {
        let legacy = Fixtures.temporaryFolder().appendingPathComponent("flykType", isDirectory: true)
        let shared = Fixtures.temporaryFolder()
        let old = UserDictionary(folder: legacy, language: .enNZ)
        old.recordUse("mate")
        old.recordUse("mate")
        #expect(old.save())

        // The old folder can't be changed, so the old file can't be deleted.
        let oldFolder = legacy.appendingPathComponent("UserDictionary", isDirectory: true)
        try Self.setPermissions(0o555, of: oldFolder)
        defer { try? Self.setPermissions(0o755, of: oldFolder) }

        #expect(!LegacyLocalData.migrate(from: legacy, into: shared))
        #expect(UserDictionary(folder: shared, language: .enNZ).info(for: "mate")?.uses == 2)
        #expect(FileManager.default.fileExists(atPath: LegacyLocalData.markerURL(for: .enNZ, in: shared).path))
        #expect(!LegacyLocalData.migrate(from: legacy, into: shared))
        #expect(UserDictionary(folder: shared, language: .enNZ).info(for: "mate")?.uses == 2)

        // Once the folder can be changed again, the old file goes.
        try Self.setPermissions(0o755, of: oldFolder)
        #expect(LegacyLocalData.migrate(from: legacy, into: shared))
        #expect(UserDictionary(folder: shared, language: .enNZ).info(for: "mate")?.uses == 2)
        #expect(!FileManager.default.fileExists(atPath: legacy.path))
    }

    @Test func legacyWordsAreEmptiedWhenNoMarkerCanBeWritten() throws {
        let legacy = Fixtures.temporaryFolder().appendingPathComponent("flykType", isDirectory: true)
        let shared = Fixtures.temporaryFolder()
        let old = UserDictionary(folder: legacy, language: .enNZ)
        old.recordUse("mate")
        #expect(old.save())
        // The shared dictionary exists, but no marker folder can be made.
        let sharedEnglish = UserDictionary(folder: shared, language: .enNZ)
        sharedEnglish.add("kiwi")
        try Data("x".utf8).write(to: shared.appendingPathComponent("LegacyMigration"))
        let oldFolder = legacy.appendingPathComponent("UserDictionary", isDirectory: true)
        try Self.setPermissions(0o555, of: oldFolder)
        defer { try? Self.setPermissions(0o755, of: oldFolder) }

        #expect(!LegacyLocalData.migrate(from: legacy, into: shared))
        #expect(!LegacyLocalData.migrate(from: legacy, into: shared))
        #expect(UserDictionary(folder: shared, language: .enNZ).info(for: "mate")?.uses == 1)
    }

    @Test func legacyWordsOlderThanAnEraseAreNotMerged() throws {
        let legacy = Fixtures.temporaryFolder().appendingPathComponent("flykType", isDirectory: true)
        let shared = Fixtures.temporaryFolder()
        let old = UserDictionary(folder: legacy, language: .enNZ)
        old.recordUse("secret")
        old.add("ponga")
        #expect(old.save())
        let oldURL = try #require(old.fileURL)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: oldURL.path)
        // Erased in the app before Full Access was ever turned on.
        #expect(UserDictionary(folder: shared, language: .enNZ).erase())

        #expect(LegacyLocalData.migrate(from: legacy, into: shared))
        #expect(UserDictionary(folder: shared, language: .enNZ).items().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: oldURL.path))
    }

    @Test func legacyLearnedWordsOlderThanADeleteLearnedAreNotMerged() throws {
        let legacy = Fixtures.temporaryFolder().appendingPathComponent("flykType", isDirectory: true)
        let shared = Fixtures.temporaryFolder()
        let old = UserDictionary(folder: legacy, language: .enNZ)
        old.recordUse("secret")
        old.add("ponga")
        old.recordUse("ponga")
        #expect(old.save())
        let oldURL = try #require(old.fileURL)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: oldURL.path)
        let sharedEnglish = UserDictionary(folder: shared, language: .enNZ)
        sharedEnglish.add("kiwi")
        #expect(sharedEnglish.deleteLearnedWords())

        #expect(LegacyLocalData.migrate(from: legacy, into: shared))
        let english = UserDictionary(folder: shared, language: .enNZ)
        #expect(english.items().map(\.word) == ["kiwi", "ponga"])
        #expect(english.info(for: "ponga")?.uses == 1)
    }

    @Test func legacyWordsNewerThanAnEraseAreMerged() throws {
        let legacy = Fixtures.temporaryFolder().appendingPathComponent("flykType", isDirectory: true)
        let shared = Fixtures.temporaryFolder()
        #expect(UserDictionary(folder: shared, language: .enNZ, now: { Date(timeIntervalSinceNow: -60) }).erase())
        let old = UserDictionary(folder: legacy, language: .enNZ)
        old.recordUse("mate")
        #expect(old.save())
        #expect(LegacyLocalData.migrate(from: legacy, into: shared))
        #expect(UserDictionary(folder: shared, language: .enNZ).info(for: "mate")?.uses == 1)
    }

    @Test func aLegacyFileThatReappearsAfterMigratingIsDeletedUnmerged() throws {
        let legacy = Fixtures.temporaryFolder().appendingPathComponent("flykType", isDirectory: true)
        let shared = Fixtures.temporaryFolder()
        let old = UserDictionary(folder: legacy, language: .enNZ)
        old.recordUse("mate")
        #expect(old.save())
        #expect(LegacyLocalData.migrate(from: legacy, into: shared))
        #expect(FileManager.default.fileExists(atPath: LegacyLocalData.markerURL(for: .enNZ, in: shared).path))

        let again = UserDictionary(folder: legacy, language: .enNZ)
        again.recordUse("mate")
        again.recordUse("other")
        #expect(again.save())
        #expect(LegacyLocalData.migrate(from: legacy, into: shared))
        let english = UserDictionary(folder: shared, language: .enNZ)
        #expect(english.info(for: "mate")?.uses == 1)
        #expect(english.info(for: "other") == nil)
        #expect(!FileManager.default.fileExists(atPath: legacy.path))
    }

    @Test func unreadableLegacyDataIsLeftInPlace() throws {
        let legacy = Fixtures.temporaryFolder()
        let shared = Fixtures.temporaryFolder()
        let url = try Self.writeDictionary("not json", in: legacy)
        #expect(!LegacyLocalData.migrate(from: legacy, into: shared))
        #expect(try Data(contentsOf: url) == Data("not json".utf8))
        #expect(UserDictionary(folder: shared, language: .enNZ).items().isEmpty)
    }
}

@Suite(.serialized) struct EraseTests {
    /// The file's top-level JSON.
    private static func json(at url: URL) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    /// A clock the test moves by hand.
    final class ManualClock: @unchecked Sendable {
        var seconds: Double = 1_700_000_000
        func date() -> Date { Date(timeIntervalSince1970: seconds) }
    }

    @Test func eraseReplacesEvenAFileThatCantBeRead() throws {
        let folder = Fixtures.temporaryFolder()
        let url = folder.appendingPathComponent("UserDictionary/en-NZ.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"version":9,"words":{"kiwi":{"added":true}}}"#.utf8).write(to: url)
        let user = UserDictionary(folder: folder, language: .enNZ)
        #expect(user.fileProblem == .newerVersion(9))
        user.recordUse("mate")
        #expect(user.erase())
        #expect(user.fileProblem == nil)
        #expect(!user.hasUnsavedChanges)
        #expect(user.items().isEmpty)
        let erased = try Self.json(at: url)
        #expect(erased["version"] as? Int == UserDictionary.fileVersion)
        #expect((erased["words"] as? [String: Any])?.isEmpty == true)
        #expect(erased["erasedAt"] is Double)
        #expect(UserDictionary(folder: folder, language: .enNZ).items().isEmpty)
        // Erasing again is fine, and so is erasing a dictionary with no file.
        #expect(user.erase())
        #expect(UserDictionary(inMemoryFor: .enNZ).erase())
    }

    @Test func eraseReplacesAFileWithoutReadPermission() throws {
        let folder = Fixtures.temporaryFolder()
        let user = UserDictionary(folder: folder, language: .enNZ)
        user.add("kiwi")
        let url = try #require(user.fileURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
        #expect(user.erase())
        #expect(UserDictionary(folder: folder, language: .enNZ).items().isEmpty)
    }

    @Test func unsavedUsesDontSurviveAnEraseElsewhere() throws {
        let folder = Fixtures.temporaryFolder()
        let clock = ManualClock()
        let keyboard = UserDictionary(folder: folder, language: .enNZ, now: { clock.date() })
        let app = UserDictionary(folder: folder, language: .enNZ, now: { clock.date() })
        keyboard.add("ponga")
        keyboard.recordUse("mate")
        keyboard.recordUse("secret")
        #expect(keyboard.hasUnsavedChanges)

        clock.seconds += 1
        #expect(app.erase())

        clock.seconds += 1
        keyboard.reload()
        #expect(!keyboard.hasUnsavedChanges)
        #expect(keyboard.items().isEmpty)
        #expect(keyboard.save())
        let url = try #require(keyboard.fileURL)
        #expect((try Self.json(at: url)["words"] as? [String: Any])?.isEmpty == true)
        #expect(UserDictionary(folder: folder, language: .enNZ).items().isEmpty)
    }

    @Test func unsavedUsesAreDroppedWhenSavingWithoutReloading() throws {
        let folder = Fixtures.temporaryFolder()
        let clock = ManualClock()
        let keyboard = UserDictionary(folder: folder, language: .enNZ, now: { clock.date() })
        let app = UserDictionary(folder: folder, language: .enNZ, now: { clock.date() })
        keyboard.recordUse("mate")
        #expect(app.erase())
        // Saving merges into the erased file, so it has to drop the old use itself.
        #expect(keyboard.save())
        #expect(UserDictionary(folder: folder, language: .enNZ).items().isEmpty)
        #expect(keyboard.items().isEmpty)
    }

    @Test func usesAfterAnEraseAreKept() throws {
        let folder = Fixtures.temporaryFolder()
        let clock = ManualClock()
        let keyboard = UserDictionary(folder: folder, language: .enNZ, now: { clock.date() })
        let app = UserDictionary(folder: folder, language: .enNZ, now: { clock.date() })
        keyboard.recordUse("before")
        clock.seconds += 1
        #expect(app.erase())
        // Typed after the erase, before the keyboard has noticed it.
        clock.seconds += 1
        keyboard.recordUse("after")
        #expect(keyboard.save())
        // And typed after noticing it, even with the clock on the same second.
        keyboard.reload()
        keyboard.recordUse("later")
        #expect(keyboard.save())
        let reopened = UserDictionary(folder: folder, language: .enNZ)
        #expect(reopened.items().map(\.word) == ["after", "later"])
        // The erasing copy can learn again straight away too.
        app.recordUse("again")
        #expect(app.save())
        #expect(UserDictionary(folder: folder, language: .enNZ).info(for: "again")?.uses == 1)
    }

    @Test func aClockThatWasAheadDoesntStopLearning() throws {
        let folder = Fixtures.temporaryFolder()
        let clock = ManualClock()
        let keyboard = UserDictionary(folder: folder, language: .enNZ, now: { clock.date() })
        let app = UserDictionary(folder: folder, language: .enNZ, now: { clock.date() })
        clock.seconds += 365 * 86_400
        #expect(app.erase())
        clock.seconds -= 365 * 86_400
        keyboard.reload()
        keyboard.recordUse("mate")
        #expect(keyboard.save())
        #expect(UserDictionary(folder: folder, language: .enNZ).info(for: "mate")?.uses == 1)
    }

    @Test func unsavedUsesDontSurviveDeletingLearnedWordsElsewhere() throws {
        let folder = Fixtures.temporaryFolder()
        let clock = ManualClock()
        let keyboard = UserDictionary(folder: folder, language: .enNZ, now: { clock.date() })
        let app = UserDictionary(folder: folder, language: .enNZ, now: { clock.date() })
        keyboard.add("ponga")
        keyboard.recordUse("ponga")
        keyboard.recordUse("mate")
        #expect(keyboard.save())
        keyboard.recordUse("mate")
        keyboard.recordUse("secret")
        // Deleting learned words keeps added words with their counts, so an unsaved use of an
        // added word is kept too, and so is a block made before the clear.
        keyboard.recordUse("ponga")
        keyboard.block("heck")
        keyboard.recordUse("heck")

        clock.seconds += 1
        app.reload()
        #expect(app.deleteLearnedWords())
        let url = try #require(app.fileURL)
        #expect(try Self.json(at: url)["learnedClearedAt"] is Double)

        clock.seconds += 1
        keyboard.reload()
        #expect(keyboard.items().map(\.word) == ["heck", "ponga"])
        #expect(keyboard.info(for: "ponga")?.uses == 2)
        #expect(keyboard.info(for: "heck")?.uses == 1)
        #expect(keyboard.save())
        let reopened = UserDictionary(folder: folder, language: .enNZ)
        #expect(reopened.items().map(\.word) == ["heck", "ponga"])
        #expect(reopened.info(for: "ponga")?.uses == 2)

        // Uses recorded after it are kept.
        keyboard.recordUse("mate")
        #expect(keyboard.save())
        #expect(UserDictionary(folder: folder, language: .enNZ).info(for: "mate")?.uses == 1)
    }

    @Test func aClearMarkerFromAClockThatWasAheadIsReplaced() throws {
        let folder = Fixtures.temporaryFolder()
        let clock = ManualClock()
        let user = UserDictionary(folder: folder, language: .enNZ, now: { clock.date() })
        let url = folder.appendingPathComponent("UserDictionary/en-NZ.json")
        let start = clock.seconds
        clock.seconds += 365 * 86_400
        user.recordUse("mate")
        #expect(user.deleteAll())
        #expect(user.deleteLearnedWords())
        #expect(try Self.json(at: url)["erasedAt"] as? Double == clock.seconds)
        clock.seconds = start
        #expect(user.deleteAll())
        #expect(user.deleteLearnedWords())
        let json = try Self.json(at: url)
        #expect(json["erasedAt"] as? Double == start)
        #expect(json["learnedClearedAt"] as? Double == start)
        #expect(user.erasedAt == Date(timeIntervalSince1970: start))
    }

    @Test func deleteAllElsewhereAlsoDropsUnsavedChanges() throws {
        let folder = Fixtures.temporaryFolder()
        let clock = ManualClock()
        let keyboard = UserDictionary(folder: folder, language: .enNZ, now: { clock.date() })
        let app = UserDictionary(folder: folder, language: .enNZ, now: { clock.date() })
        keyboard.recordUse("mate")
        clock.seconds += 1
        #expect(app.deleteAll())
        clock.seconds += 1
        #expect(keyboard.save())
        #expect(UserDictionary(folder: folder, language: .enNZ).items().isEmpty)
    }

    @Test func markersAreReadLenientlyAndOlderFilesStillLoad() throws {
        let folder = Fixtures.temporaryFolder()
        let url = folder.appendingPathComponent("UserDictionary/en-NZ.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"version":1,"words":{"kiwi":{"added":true}},"erasedAt":"soon","generation":-4}"#.utf8).write(to: url)
        let user = UserDictionary(folder: folder, language: .enNZ)
        #expect(user.fileProblem == nil)
        #expect(user.isAdded("kiwi"))
        user.recordUse("mate")
        #expect(user.save())
        #expect(UserDictionary(folder: folder, language: .enNZ).info(for: "mate")?.uses == 1)
        // Ordinary saves don't add markers.
        let plain = Fixtures.temporaryFolder()
        let fresh = UserDictionary(folder: plain, language: .enNZ)
        fresh.add("kiwi")
        let written = try Self.json(at: try #require(fresh.fileURL))
        #expect(Set(written.keys) == ["version", "words"])
    }
}
