import CoreGraphics
import Foundation
import Testing
@testable import KeyboardCore

@Suite struct LayoutTests {
    @Test func englishRowsFitTenUnits() {
        let layout = LayoutProvider.layout(for: .enNZ, page: .letters)
        #expect(layout.rows.count == 4)
        for row in layout.rows { #expect(abs(row.units - 10) < 0.001 || row.units == 9) }
    }

    @Test func russianHasAllThirtyThreeLetters() {
        let layout = LayoutProvider.layout(for: .ruRU, page: .letters)
        var letters = Set<String>()
        for row in layout.rows { for key in row.keys where key.isLetter {
            if case .character(let c) = key.kind { letters.insert(c) }
            key.alternates.forEach { letters.insert($0) }
        } }
        #expect(letters.count == 33)
    }

    /// Where each key ends, in units from the left edge of a row centred in `unitsWide`.
    static func edges(of row: KeyboardRow, unitsWide: Double) -> [Double] {
        var x = (unitsWide - row.units) / 2
        return row.keys.map { x += $0.width; return x }
    }

    @Test(arguments: [false, true])
    func bottomRowLinesUpWithTheRowAbove(globe: Bool) {
        for language in KeyboardLanguage.allCases {
            for numberRow in [false, true] {
                let options = LayoutOptions(showNumberRow: numberRow, needsNextKeyboardKey: globe)
                let layout = LayoutProvider.layout(for: language, page: .letters, options: options)
                let bottom = layout.rows[layout.rows.count - 1], above = layout.rows[layout.rows.count - 2]
                #expect(abs(bottom.units - layout.unitsWide) < 0.001, "\(language) bottom row is \(bottom.units) wide")
                let aboveEdges = Self.edges(of: above, unitsWide: layout.unitsWide)
                for edge in Self.edges(of: bottom, unitsWide: layout.unitsWide) {
                    #expect(aboveEdges.contains { abs($0 - edge) < 0.001 }, "\(language) globe \(globe): edge at \(edge)")
                }
                let kinds = bottom.keys.map(\.kind)
                #expect(kinds.contains(.nextKeyboard) == globe)
            }
        }
    }

    @Test func symbolPagesShareTheLettersBottomRow() {
        for language in KeyboardLanguage.allCases {
            let letters = LayoutProvider.layout(for: language, page: .letters).rows.last!
            for page in [KeyboardPage.symbols, .moreSymbols] {
                let row = LayoutProvider.layout(for: language, page: page).rows.last!
                #expect(row.keys.map(\.width) == letters.keys.map(\.width))
            }
        }
    }

    @Test func numberRowAddsARow() {
        let layout = LayoutProvider.layout(for: .enNZ, page: .letters, options: LayoutOptions(showNumberRow: true))
        #expect(layout.rows.count == 5)
    }

    /// Joined keys: no gaps or insets at all, as the keyboard uses for the Joined key style.
    static let joinedMetrics = LayoutMetrics(horizontalGap: 0, verticalGap: 0, edgeInsets: 0, topInset: 0, bottomInset: 0)

    @Test(arguments: [LayoutMetrics.standard, LayoutTests.joinedMetrics])
    func hitFramesCoverTheWholeKeyboard(metrics: LayoutMetrics) {
        for language in KeyboardLanguage.allCases {
            let layout = LayoutProvider.layout(for: language, page: .letters)
            let size = CGSize(width: 402, height: 216)
            let frames = LayoutGeometry.frames(for: layout, in: size, metrics: metrics)
            for x in stride(from: 0.5, to: size.width, by: 7) {
                for y in stride(from: 0.5, to: size.height, by: 7) {
                    #expect(frames.contains { $0.hitFrame.contains(CGPoint(x: x, y: y)) }, "gap at \(x),\(y) for \(language)")
                }
            }
        }
    }

    @Test func joinedKeysTouchTheirNeighbours() {
        let layout = LayoutProvider.layout(for: .enNZ, page: .letters)
        let frames = LayoutGeometry.frames(for: layout, in: CGSize(width: 402, height: 216), metrics: Self.joinedMetrics)
        for row in 0..<layout.rows.count {
            let keys = frames.filter { $0.row == row }.sorted { $0.column < $1.column }
            for (a, b) in zip(keys, keys.dropFirst()) {
                #expect(abs(a.frame.maxX - b.frame.minX) < 0.001)
            }
        }
        let firstRow = frames.filter { $0.row == 0 }, secondRow = frames.filter { $0.row == 1 }
        #expect(abs(firstRow[0].frame.maxY - secondRow[0].frame.minY) < 0.001)
    }
}

@Suite struct SettingsTests {
    @Test func olderSettingsWithoutNewKeysStillLoad() throws {
        let old = #"{"enabledLanguages":["ru-RU"],"themeID":"harbour","autocorrect":false}"#
        let settings = try JSONDecoder().decode(KeyboardSettings.self, from: Data(old.utf8))
        #expect(settings.enabledLanguages == [.ruRU])
        #expect(settings.themeID == "harbour")
        #expect(settings.autocorrect == false)
        #expect(settings.quickInserts.isEmpty)
        #expect(settings.font == .geistSans)
        #expect(settings.keyScale == KeyboardSettings.defaultKeyScale)
        #expect(settings.keyScale == 1.1)
        #expect(settings.keyStyle == .separate)
    }

    @Test func keySizeAndStyleRoundTrip() throws {
        var settings = KeyboardSettings()
        settings.keyScale = 1.3
        settings.keyStyle = .outlineFree
        let back = try JSONDecoder().decode(KeyboardSettings.self, from: JSONEncoder().encode(settings))
        #expect(back.keyScale == 1.3)
        #expect(back.keyStyle == .outlineFree)
    }

    @Test func outOfRangeKeyScaleIsClamped() throws {
        let big = try JSONDecoder().decode(KeyboardSettings.self, from: Data(#"{"keyScale":3.5}"#.utf8))
        #expect(big.keyScale == 1.4)
        let small = try JSONDecoder().decode(KeyboardSettings.self, from: Data(#"{"keyScale":0.2}"#.utf8))
        #expect(small.keyScale == 0.85)
        var settings = KeyboardSettings()
        settings.keyScale = 9
        #expect(settings.keyScale == 1.4)
        settings.keyScale = .nan
        #expect(settings.keyScale == KeyboardSettings.defaultKeyScale)
    }

    @Test func keySizePresetsMatchNearbyScales() {
        #expect(KeySizePreset.matching(1.1) == .large)
        #expect(KeySizePreset.matching(KeyboardSettings.defaultKeyScale) == .large)
        // Slider steps from 0.85 in 0.05s don't land exactly on 1.1 or 1.25.
        #expect(KeySizePreset.matching(0.85 + 0.05 * 5) == .large)
        #expect(KeySizePreset.matching(0.85 + 0.05 * 8) == .extraLarge)
        #expect(KeySizePreset.matching(0.9) == .compact)
        #expect(KeySizePreset.matching(1.0) == .standard)
        #expect(KeySizePreset.matching(1.4) == .huge)
        #expect(KeySizePreset.matching(1.15) == nil)
        #expect(KeySizePreset.matching(0.85) == nil)
        #expect(KeySizePreset.matching(1.3) == nil)
        for preset in KeySizePreset.allCases {
            #expect(KeyboardSettings.keyScaleRange.contains(preset.scale))
        }
    }

    @Test func unknownKeyStyleFallsBack() throws {
        let settings = try JSONDecoder().decode(KeyboardSettings.self, from: Data(#"{"keyStyle":"bubbly","themeID":"ponga"}"#.utf8))
        #expect(settings.keyStyle == .separate)
        #expect(settings.themeID == "ponga")
    }

    @Test func quickInsertsAreNotEncodedWithTheSettings() throws {
        var settings = KeyboardSettings()
        settings.quickInserts = [QuickInsert(label: "Email", text: "someone@example.co.nz")]
        settings.keyStyle = .joined
        let data = try JSONEncoder().encode(settings)
        #expect(!String(decoding: data, as: UTF8.self).contains("someone@example"))
        var back = try JSONDecoder().decode(KeyboardSettings.self, from: data)
        #expect(back.quickInserts.isEmpty)
        #expect(back.keyStyle == .joined)
        back.quickInserts = settings.quickInserts
        #expect(back == settings)
    }

    @Test func unknownLanguageIsIgnored() throws {
        let json = #"{"enabledLanguages":["xx-XX","en-NZ"]}"#
        let settings = try JSONDecoder().decode(KeyboardSettings.self, from: Data(json.utf8))
        #expect(settings.enabledLanguages == [.enNZ])
    }
}
