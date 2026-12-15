import Foundation
import Testing
@testable import KeyboardCore

@Suite struct EmojiCatalogueTests {
    static let json = """
    {
      "emojiVersion": "17.0",
      "groups": [
        {
          "id": "smileys_emotion",
          "name": {"en": "Smileys & emotion", "ru": "Смайлики и эмоции"},
          "emojis": [
            {"e": "😀", "v": "1.0", "n": "grinning face", "k": {"en": ["face", "grin", "happy"], "ru": ["лицо", "улыбка", "радость"]}},
            {"e": "😂", "v": "0.6", "n": "face with tears of joy", "k": {"en": ["joy", "laugh", "tears"], "ru": ["смех", "слёзы"]}},
            {"e": "❤️", "v": "0.6", "n": "red heart", "k": {"en": ["heart", "love"], "ru": ["сердце", "любовь"]}}
          ]
        },
        {
          "id": "people_body",
          "name": {"en": "People & body", "ru": "Люди и тело"},
          "emojis": [
            {"e": "👍", "v": "0.6", "n": "thumbs up", "k": {"en": ["thumb", "up", "yes"], "ru": ["палец", "вверх", "да"]}, "t": true},
            {"e": "☝️", "v": "0.6", "n": "index pointing up", "k": {"en": ["point", "up"]}, "t": true},
            {"e": "🧑‍💻", "v": "12.1", "n": "technologist", "k": {"en": ["coder", "computer"]}, "t": true},
            {"e": "🏃‍♀️", "v": "4.0", "n": "woman running", "k": {"en": ["run", "marathon"]}, "t": true},
            {"e": "🧑‍🤝‍🧑", "v": "12.0", "n": "people holding hands", "k": {"en": ["hold", "hand", "couple"]}, "t": true},
            {"e": "🤝", "v": "3.0", "n": "handshake", "k": {"en": ["agreement", "shake"]}, "t": true}
          ]
        },
        {
          "id": "flags",
          "name": {"en": "Flags", "ru": "Флаги"},
          "emojis": [
            {"e": "🇳🇿", "v": "2.0", "n": "flag: New Zealand", "k": {"en": ["flag", "aotearoa"], "ru": ["флаг", "новая зеландия"]}}
          ]
        }
      ]
    }
    """

    static func catalogue() throws -> EmojiCatalogue {
        try EmojiCatalogue(data: Data(json.utf8))
    }

    @Test func decodesGroupsAndEmojis() throws {
        let catalogue = try Self.catalogue()
        #expect(catalogue.emojiVersion == "17.0")
        #expect(catalogue.groups.map(\.id) == ["smileys_emotion", "people_body", "flags"])
        #expect(catalogue.groups[0].name(for: .ruRU) == "Смайлики и эмоции")
        #expect(catalogue.groups[0].name(for: .enNZ) == "Smileys & emotion")
        #expect(catalogue.all.count == 10)
        #expect(catalogue.all[0].takesSkinTones == false)
        #expect(catalogue.groups[1].emojis[0].takesSkinTones)
    }

    @Test func searchMatchesNamesAndKeywordsInBothLanguages() throws {
        let catalogue = try Self.catalogue()
        #expect(catalogue.search("heart", language: .enNZ).first?.character == "❤️")
        #expect(catalogue.search("lov", language: .enNZ).first?.character == "❤️")
        #expect(catalogue.search("сердце", language: .ruRU).first?.character == "❤️")
        #expect(catalogue.search("слезы", language: .ruRU).first?.character == "😂")
        #expect(catalogue.search("новая", language: .ruRU).first?.character == "🇳🇿")
        #expect(catalogue.search("aotearoa", language: .ruRU).first?.character == "🇳🇿")
        #expect(catalogue.search("thumbs up", language: .enNZ).first?.character == "👍")
        let up = catalogue.search("up", language: .enNZ).map(\.character)
        #expect(Set(up.prefix(2)) == ["👍", "☝️"])
        #expect(catalogue.search("zzzz", language: .enNZ).isEmpty)
        #expect(catalogue.search("  ", language: .enNZ).isEmpty)
    }

    @Test func searchPrefersTheKeyboardLanguage() throws {
        let catalogue = try Self.catalogue()
        // "да" is a Russian keyword for thumbs up only.
        #expect(catalogue.search("да", language: .ruRU).map(\.character) == ["👍"])
    }

    @Test func skinToneVariants() throws {
        let catalogue = try Self.catalogue()
        let byName = Dictionary(uniqueKeysWithValues: catalogue.all.map { ($0.name, $0) })
        #expect(byName["thumbs up"]?.skinToneVariants == ["👍🏻", "👍🏼", "👍🏽", "👍🏾", "👍🏿"])
        // The presentation selector is replaced by the tone.
        #expect(byName["index pointing up"]?.skinToneVariants.first == "☝🏻")
        // In ZWJ sequences the tone follows the person.
        #expect(byName["technologist"]?.skinToneVariants.first == "🧑🏻‍💻")
        #expect(byName["woman running"]?.skinToneVariants.last == "🏃🏿‍♀️")
        // Both people get the tone; the handshake between them doesn't.
        #expect(byName["people holding hands"]?.skinToneVariants[2] == "🧑🏽‍🤝‍🧑🏽")
        #expect(byName["handshake"]?.skinToneVariants.first == "🤝🏻")
        #expect(byName["grinning face"]?.skinToneVariants == [])
        // Re-toning replaces an existing tone.
        #expect(SkinTone.dark.apply(to: "👍🏻") == "👍🏿")
    }

    @Test func renderabilityUsesTheEmojiFont() {
        #expect(EmojiSupport.isRenderable("😀"))
        #expect(EmojiSupport.isRenderable("❤️"))
        #expect(EmojiSupport.isRenderable("🇳🇿"))
        #expect(EmojiSupport.isRenderable("🧑🏽‍💻"))
        #expect(EmojiSupport.isRenderable("👍🏿"))
        #expect(!EmojiSupport.isRenderable("a"))
        #expect(!EmojiSupport.isRenderable(""))
        // A private-use character and an unassigned code point can't be drawn.
        #expect(!EmojiSupport.isRenderable("\u{E000}"))
        #expect(!EmojiSupport.isRenderable("\u{1FAFF}"))
        // Two emojis side by side are two glyphs, not one emoji.
        #expect(!EmojiSupport.isRenderable("😀😀"))
        // Cached answers stay the same.
        #expect(EmojiSupport.isRenderable("😀"))
    }
}

@Suite struct RecentEmojiStoreTests {
    @Test func keepsMostRecentFirstWithoutDuplicates() {
        let folder = Fixtures.temporaryFolder()
        let store = RecentEmojiStore(folder: folder)
        store.record("😀")
        store.record("👍")
        store.record("😀")
        #expect(store.recents == ["😀", "👍"])
        #expect(RecentEmojiStore(folder: folder).recents == ["😀", "👍"])
    }

    @Test func keepsAtMostThirtyTwo() {
        let store = RecentEmojiStore(folder: Fixtures.temporaryFolder())
        let emojis = (0..<40).map { String(UnicodeScalar(0x1F600 + $0)!) }
        for emoji in emojis { store.record(emoji) }
        #expect(store.recents.count == 32)
        #expect(store.recents.first == emojis.last)
        #expect(!store.recents.contains(emojis[0]))
    }

    @Test func clearAndShareBetweenInstances() {
        let folder = Fixtures.temporaryFolder()
        let keyboard = RecentEmojiStore(folder: folder)
        let app = RecentEmojiStore(folder: folder)
        keyboard.record("🥝")
        app.reload()
        #expect(app.recents == ["🥝"])
        app.clear()
        keyboard.reload()
        #expect(keyboard.recents.isEmpty)
    }
}
