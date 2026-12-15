import Foundation
import Testing
@testable import KeyboardCore

@Suite struct UserDictionaryTests {
    @Test func addRemoveAndBlockPersist() throws {
        let folder = Fixtures.temporaryFolder()
        let user = UserDictionary(folder: folder, language: .enNZ, now: { Date(timeIntervalSince1970: 1_700_000_000) })
        user.add("whanau")
        user.add("Pōneke")
        user.block("heck")
        #expect(user.isAdded("whanau"))
        #expect(user.isAdded("PŌNEKE"))
        #expect(user.isBlocked("heck"))

        let reopened = UserDictionary(folder: folder, language: .enNZ)
        #expect(reopened.isAdded("whanau"))
        #expect(reopened.isBlocked("heck"))
        #expect(reopened.info(for: "whanau")?.lastUsed == 1_700_000_000)

        reopened.remove("whanau")
        #expect(!reopened.isAdded("whanau"))
        #expect(reopened.info(for: "whanau") == nil)
        reopened.unblock("heck")
        #expect(!reopened.isBlocked("heck"))
        user.reload()
        #expect(!user.isAdded("whanau"))
        #expect(user.items().map(\.word) == ["Pōneke"])
    }

    @Test func writesTheDocumentedJSON() throws {
        let folder = Fixtures.temporaryFolder()
        let user = UserDictionary(folder: folder, language: .ruRU, now: { Date(timeIntervalSince1970: 42) })
        user.add("приветик")
        let url = folder.appendingPathComponent("UserDictionary/ru-RU.json")
        #expect(user.fileURL == url)
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        #expect(json?["version"] as? Int == 1)
        let words = json?["words"] as? [String: [String: Any]]
        let entry = try #require(words?["приветик"])
        #expect(entry["added"] as? Bool == true)
        #expect(entry["blocked"] as? Bool == false)
        #expect(entry["uses"] as? Int == 0)
        #expect(entry["lastUsed"] as? Int == 42)
    }

    @Test func usesAreBatchedUntilSaved() {
        let folder = Fixtures.temporaryFolder()
        let user = UserDictionary(folder: folder, language: .enNZ)
        user.recordUse("kia")
        user.recordUse("kia")
        #expect(user.info(for: "kia")?.uses == 2)
        #expect(user.hasUnsavedChanges)
        #expect(UserDictionary(folder: folder, language: .enNZ).info(for: "kia") == nil)
        user.save()
        #expect(!user.hasUnsavedChanges)
        #expect(UserDictionary(folder: folder, language: .enNZ).info(for: "kia")?.uses == 2)
    }

    @Test func twoWritersDoNotOverwriteEachOther() {
        // The app and the keyboard each hold their own copy.
        let folder = Fixtures.temporaryFolder()
        let app = UserDictionary(folder: folder, language: .enNZ)
        let keyboard = UserDictionary(folder: folder, language: .enNZ)
        app.block("darn")
        keyboard.recordUse("mate")
        keyboard.add("Kāpiti")
        app.add("tauiwi")
        keyboard.reload()
        app.reload()
        for user in [app, keyboard] {
            #expect(user.isBlocked("darn"))
            #expect(user.info(for: "mate")?.uses == 1)
            #expect(user.isAdded("Kāpiti"))
            #expect(user.isAdded("tauiwi"))
        }
    }

    @Test func revisionChangesWithEveryEdit() {
        let user = UserDictionary(folder: Fixtures.temporaryFolder(), language: .enNZ)
        let start = user.revision
        user.recordUse("a")
        #expect(user.revision > start)
        let snapshot = user.snapshot
        #expect(snapshot.words["a"]?.uses == 1)
    }

    @Test func deleteAndClear() {
        let user = UserDictionary(folder: Fixtures.temporaryFolder(), language: .enNZ)
        user.add("one")
        user.add("two")
        user.delete("one")
        #expect(user.items().map(\.word) == ["two"])
        user.deleteAll()
        #expect(user.items().isEmpty)
    }

    @Test func ignoresAnUnreadableFile() throws {
        let folder = Fixtures.temporaryFolder()
        let url = folder.appendingPathComponent("UserDictionary/en-NZ.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: url)
        let user = UserDictionary(folder: folder, language: .enNZ)
        #expect(user.items().isEmpty)
        user.add("ka pai")
        #expect(UserDictionary(folder: folder, language: .enNZ).isAdded("ka pai"))
    }
}
