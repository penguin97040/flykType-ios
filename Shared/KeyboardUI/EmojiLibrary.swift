import Foundation
import KeyboardCore
import UIKit

/// One section of the emoji panel.
struct EmojiSection: Sendable {
    var id: String
    var symbolName: String
    var emojis: [Emoji]
}

/// Loads the emoji list once, off the main thread, and hides emojis this iOS can't draw. The
/// list of hidden emojis is cached on disk per iOS version, so the check runs once per update.
@MainActor
final class EmojiLibrary {
    static let shared = EmojiLibrary()

    private(set) var sections: [EmojiSection] = []
    private(set) var catalogue: EmojiCatalogue?
    private var hidden: Set<String> = []
    private var byCharacter: [String: Emoji] = [:]
    private var loading: Task<Void, Never>?
    private var waiting: [() -> Void] = []

    var isLoaded: Bool { catalogue != nil }

    /// Calls `completion` on the main actor once the list is ready (straight away if it is).
    func load(_ completion: @escaping () -> Void) {
        if isLoaded { completion(); return }
        waiting.append(completion)
        guard loading == nil else { return }
        loading = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { Self.build() }.value
            guard let self else { return }
            self.catalogue = result.catalogue
            self.sections = result.sections
            self.hidden = result.hidden
            self.byCharacter = Dictionary(result.catalogue?.all.map { ($0.character, $0) } ?? [], uniquingKeysWith: { a, _ in a })
            let callbacks = self.waiting
            self.waiting = []
            callbacks.forEach { $0() }
        }
    }

    /// The emoji entry for a character, if it is a base (untoned) emoji from the list.
    func emoji(for character: String) -> Emoji? { byCharacter[character] }

    func isShown(_ emoji: String) -> Bool { !hidden.contains(emoji) && EmojiSupport.isRenderable(emoji) }

    /// Search results that can be drawn.
    func search(_ query: String, language: KeyboardLanguage) -> [String] {
        guard let catalogue else { return [] }
        return catalogue.search(query, language: language, limit: 80)
            .map(\.character)
            .filter { !hidden.contains($0) }
    }

    /// The emoji with each skin tone that can be drawn, plain first.
    func toneVariants(of emoji: Emoji) -> [String] {
        [emoji.character] + emoji.skinToneVariants.filter { EmojiSupport.isRenderable($0) }
    }

    nonisolated static func symbolName(forGroup id: String) -> String {
        switch id {
        case "smileys_emotion": "face.smiling"
        case "people_body": "hand.wave"
        case "animals_nature": "leaf"
        case "food_drink": "fork.knife"
        case "travel_places": "car"
        case "activities": "soccerball"
        case "objects": "lightbulb"
        case "symbols": "heart"
        case "flags": "flag"
        default: "circle.grid.2x2"
        }
    }

    // MARK: Building (background)

    private struct BuildResult: Sendable {
        var catalogue: EmojiCatalogue?
        var sections: [EmojiSection]
        var hidden: Set<String>
    }

    nonisolated private static func build() -> BuildResult {
        let url = Bundle.main.url(forResource: "emoji", withExtension: "json", subdirectory: "Assets/Emoji")
            ?? Bundle.main.url(forResource: "emoji", withExtension: "json")
        guard let url, let catalogue = try? EmojiCatalogue(contentsOf: url) else {
            return BuildResult(catalogue: nil, sections: [], hidden: [])
        }
        let cacheURL = cacheFile(emojiVersion: catalogue.emojiVersion)
        var hidden: Set<String>
        if let cacheURL, let data = try? Data(contentsOf: cacheURL), let list = try? JSONDecoder().decode([String].self, from: data) {
            hidden = Set(list)
        } else {
            hidden = Set(catalogue.all.map(\.character).filter { !EmojiSupport.isRenderable($0) })
            if let cacheURL, let data = try? JSONEncoder().encode(hidden.sorted()) {
                try? data.write(to: cacheURL, options: .atomic)
            }
        }
        let sections = catalogue.groups.map { group in
            EmojiSection(
                id: group.id,
                symbolName: symbolName(forGroup: group.id),
                emojis: group.emojis.filter { !hidden.contains($0.character) }
            )
        }
        return BuildResult(catalogue: catalogue, sections: sections, hidden: hidden)
    }

    nonisolated private static func cacheFile(emojiVersion: String) -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let name = "HiddenEmoji-\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)-\(emojiVersion).json"
        return caches.appendingPathComponent(name)
    }
}
