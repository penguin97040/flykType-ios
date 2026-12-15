import CoreGraphics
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

    @Test func numberRowAddsARow() {
        let layout = LayoutProvider.layout(for: .enNZ, page: .letters, options: LayoutOptions(showNumberRow: true))
        #expect(layout.rows.count == 5)
    }

    @Test func hitFramesCoverTheWholeKeyboard() {
        for language in KeyboardLanguage.allCases {
            let layout = LayoutProvider.layout(for: language, page: .letters)
            let size = CGSize(width: 402, height: 216)
            let frames = LayoutGeometry.frames(for: layout, in: size)
            for x in stride(from: 0.5, to: size.width, by: 7) {
                for y in stride(from: 0.5, to: size.height, by: 7) {
                    #expect(frames.contains { $0.hitFrame.contains(CGPoint(x: x, y: y)) }, "gap at \(x),\(y) for \(language)")
                }
            }
        }
    }
}
