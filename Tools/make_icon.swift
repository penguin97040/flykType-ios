// Draws the flykType app icon: the word "flyk" above a small keyboard.
//
// Run from the repository root:
//   swift Tools/make_icon.swift App/Assets.xcassets/AppIcon.appiconset
//
// Writes icon-light.png, icon-dark.png and icon-tinted.png (1024 × 1024, opaque),
// which are the three images named in that folder's Contents.json. Uses only
// CoreGraphics and CoreText, so there is nothing to install.

import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024.0

struct Variant {
    let file: String
    let background: CGColor
    let word: CGColor
    let keys: CGColor
    let space: CGColor
}

func rgb(_ hex: UInt32, alpha: Double = 1) -> CGColor {
    CGColor(srgbRed: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            alpha: alpha)
}

let variants = [
    // Kōwhai yellow with charcoal ink; the space bar is the one solid key, as in the dark icon.
    Variant(file: "icon-light.png", background: rgb(0xF4C93C), word: rgb(0x22252C),
            keys: rgb(0x22252C, alpha: 0.3), space: rgb(0x22252C)),
    // Charcoal with kōwhai, matching the dark keyboard.
    Variant(file: "icon-dark.png", background: rgb(0x16181C), word: rgb(0xF2C230),
            keys: rgb(0x3A3F48), space: rgb(0xF2C230)),
    // Greyscale for the tinted home screen; iOS colours it by brightness.
    Variant(file: "icon-tinted.png", background: rgb(0x000000), word: rgb(0xFFFFFF),
            keys: rgb(0x8C8C8C), space: rgb(0xFFFFFF)),
]

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write("usage: swift Tools/make_icon.swift <output folder>\n".data(using: .utf8)!)
    exit(1)
}
let outputFolder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let scriptFolder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let fontURL = scriptFolder.appendingPathComponent("../Assets/Fonts/Geist-SemiBold.ttf").standardizedFileURL

guard let fontData = try? Data(contentsOf: fontURL) as CFData,
      let provider = CGDataProvider(data: fontData),
      let cgFont = CGFont(provider) else {
    FileHandle.standardError.write("Couldn't load \(fontURL.path)\n".data(using: .utf8)!)
    exit(1)
}
let font = CTFontCreateWithGraphicsFont(cgFont, 336, nil, nil)

/// Key rectangles for the miniature keyboard, in a box `width` wide with its top-left at the origin
/// (y grows downwards). Three rows: six keys, five keys offset by half a key, then a space bar
/// between two keys.
func keyboardRects(width: Double) -> (keys: [CGRect], space: CGRect, height: Double) {
    let gap = width * 0.034
    let key = (width - gap * 5) / 6
    let rowHeight = key * 0.74
    var keys: [CGRect] = []
    for i in 0..<6 {
        keys.append(CGRect(x: Double(i) * (key + gap), y: 0, width: key, height: rowHeight))
    }
    let offset = (key + gap) / 2
    for i in 0..<5 {
        keys.append(CGRect(x: offset + Double(i) * (key + gap), y: rowHeight + gap, width: key, height: rowHeight))
    }
    let y3 = (rowHeight + gap) * 2
    keys.append(CGRect(x: 0, y: y3, width: key, height: rowHeight))
    keys.append(CGRect(x: width - key, y: y3, width: key, height: rowHeight))
    let space = CGRect(x: key + gap, y: y3, width: width - 2 * (key + gap), height: rowHeight)
    return (keys, space, y3 + rowHeight)
}

func draw(_ variant: Variant) throws {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8,
                              bytesPerRow: 0, space: space,
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
        throw CocoaError(.featureUnsupported)
    }
    ctx.setFillColor(variant.background)
    ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

    // The word, measured by its ink so the group can be centred optically.
    let attributes = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: variant.word] as CFDictionary
    let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, "flyk" as CFString, attributes))
    let ink = CTLineGetImageBounds(line, ctx)

    let boardWidth = 600.0
    let board = keyboardRects(width: boardWidth)
    let spacing = 76.0
    let groupHeight = ink.height + spacing + board.height
    // CoreGraphics puts y = 0 at the bottom. Nudge the group slightly above centre,
    // which reads as centred on a rounded icon.
    let groupTop = (size + groupHeight) / 2 + 8

    let wordX = (size - ink.width) / 2 - ink.minX
    let wordBaseline = groupTop - ink.maxY
    ctx.textPosition = CGPoint(x: wordX, y: wordBaseline)
    CTLineDraw(line, ctx)

    let boardLeft = (size - boardWidth) / 2
    let boardTop = groupTop - ink.height - spacing
    func place(_ r: CGRect) -> CGRect {
        CGRect(x: boardLeft + r.minX, y: boardTop - r.maxY, width: r.width, height: r.height)
    }
    let radius = 18.0
    ctx.setFillColor(variant.keys)
    for r in board.keys {
        ctx.addPath(CGPath(roundedRect: place(r), cornerWidth: radius, cornerHeight: radius, transform: nil))
    }
    ctx.fillPath()
    ctx.setFillColor(variant.space)
    ctx.addPath(CGPath(roundedRect: place(board.space), cornerWidth: radius, cornerHeight: radius, transform: nil))
    ctx.fillPath()

    guard let image = ctx.makeImage() else { throw CocoaError(.featureUnsupported) }
    let url = outputFolder.appendingPathComponent(variant.file)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
    print("wrote \(url.lastPathComponent)")
}

for variant in variants {
    try draw(variant)
}
