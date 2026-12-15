import CoreText
import Foundation
import Synchronization

/// Checks whether the system emoji font can draw an emoji, so emojis newer than the installed
/// iOS can be hidden. Results are cached.
public enum EmojiSupport {
    private static let cache = Mutex<[String: Bool]>([:])
    private static let fontName = "AppleColorEmoji"

    /// True if Apple Color Emoji draws `emoji` as a single glyph.
    public static func isRenderable(_ emoji: String) -> Bool {
        if let known = cache.withLock({ $0[emoji] }) { return known }
        let result = check(emoji)
        cache.withLock { $0[emoji] = result }
        return result
    }

    /// Forgets cached results (for example after a system update while the app is running).
    public static func clearCache() {
        cache.withLock { $0.removeAll() }
    }

    private static func check(_ emoji: String) -> Bool {
        guard !emoji.isEmpty else { return false }
        let font = CTFontCreateWithName(fontName as CFString, 20, nil)
        // Without the emoji font installed (unexpected), nothing can be judged.
        guard (CTFontCopyPostScriptName(font) as String) == "AppleColorEmoji" else { return false }

        let attributes = [kCTFontAttributeName as NSAttributedString.Key: font]
        let attributed = NSAttributedString(string: emoji, attributes: attributes)
        let line = CTLineCreateWithAttributedString(attributed)
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { return false }

        var glyphCount = 0
        for run in runs {
            let count = CTRunGetGlyphCount(run)
            glyphCount += count
            // A run drawn in a fallback font means the emoji font lacks it.
            let runAttributes = CTRunGetAttributes(run) as NSDictionary
            if let runFont = runAttributes[kCTFontAttributeName] {
                let name = CTFontCopyPostScriptName(runFont as! CTFont) as String
                if name != "AppleColorEmoji" { return false }
            }
            var glyphs = [CGGlyph](repeating: 0, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            if glyphs.contains(0) { return false }
        }
        return glyphCount == 1
    }
}
