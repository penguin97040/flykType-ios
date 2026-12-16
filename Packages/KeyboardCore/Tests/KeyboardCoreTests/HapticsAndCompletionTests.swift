import Foundation
import Testing
@testable import KeyboardCore

@Suite struct HapticSettingTests {
    private func decode(_ json: String) throws -> KeyboardSettings {
        try JSONDecoder().decode(KeyboardSettings.self, from: Data(json.utf8))
    }

    @Test func defaultsToNormal() {
        #expect(KeyboardSettings().haptics == .normal)
    }

    @Test func readsTheOldSwitch() throws {
        #expect(try decode(#"{"hapticFeedback": false}"#).haptics == .off)
        #expect(try decode(#"{"hapticFeedback": true}"#).haptics == .normal)
        #expect(try decode("{}").haptics == .normal)
    }

    @Test func strengthWinsOverTheOldSwitch() throws {
        #expect(try decode(#"{"haptics": "light", "hapticFeedback": true}"#).haptics == .light)
        #expect(try decode(#"{"haptics": "off", "hapticFeedback": true}"#).haptics == .off)
    }

    @Test func roundTripsAndKeepsTheOldSwitchForOlderBuilds() throws {
        for strength in HapticStrength.allCases {
            var settings = KeyboardSettings()
            settings.haptics = strength
            let data = try JSONEncoder().encode(settings)
            #expect(try JSONDecoder().decode(KeyboardSettings.self, from: data).haptics == strength)
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            #expect(object?["hapticFeedback"] as? Bool == (strength != .off))
        }
    }
}

@Suite struct CompletionTests {
    @Test func completesAPrefixMostFrequentFirst() {
        let dictionary = Fixtures.dictionary(.enNZ)
        let words = dictionary.completions(ofKeyPrefix: "th", limit: 3).map(\.display)
        // "the" is the most common word, then "that", "this" in the fixture order.
        #expect(words == ["the", "that", "this"])
    }

    @Test func leavesOutTheExactWordAndExcludedFlags() {
        let dictionary = Fixtures.dictionary(.enNZ, extra: [DictionaryWriter.Word("tomorrowsy", frequency: 250, flags: WordDictionary.Flags.offensive.rawValue)])
        let words = dictionary.completions(ofKeyPrefix: "tomorrow", limit: 5, excluding: .offensive).map(\.display)
        #expect(words.isEmpty)
        let withFlagged = dictionary.completions(ofKeyPrefix: "tomorrow", limit: 5).map(\.display)
        #expect(withFlagged == ["tomorrowsy"])
    }

    @Test func handlesNoMatchesAndEdges() {
        let dictionary = Fixtures.dictionary(.enNZ)
        #expect(dictionary.completions(ofKeyPrefix: "zzzz", limit: 3).isEmpty)
        #expect(dictionary.completions(ofKeyPrefix: "", limit: 3).isEmpty)
        #expect(dictionary.completions(ofKeyPrefix: "th", limit: 0).isEmpty)
        #expect(dictionary.completions(ofKeyPrefix: "t", limit: 50, scanLimit: 2).count <= 2)
    }
}
