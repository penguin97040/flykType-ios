// Frames raw simulator screenshots for the README: each one scaled to 600 px wide with rounded
// corners, plus hero.png, three phones under the app name. Run by Tools/make_screenshots.sh.
//
// Usage: swift Tools/frame_screenshots.swift <raw folder> <output folder> <fonts folder>
import AppKit
import CoreText

let arguments = CommandLine.arguments
guard arguments.count == 4 else {
    FileHandle.standardError.write("usage: frame_screenshots.swift <raw> <out> <fonts>\n".data(using: .utf8)!)
    exit(2)
}
let rawFolder = URL(fileURLWithPath: arguments[1])
let outFolder = URL(fileURLWithPath: arguments[2])
let fontsFolder = URL(fileURLWithPath: arguments[3])

for name in ["Geist-Regular", "Geist-SemiBold"] {
    CTFontManagerRegisterFontsForURL(fontsFolder.appendingPathComponent("\(name).ttf") as CFURL, .process, nil)
    // Without the font, Core Text would quietly use a system font instead.
    guard CTFontCopyPostScriptName(CTFontCreateWithName(name as CFString, 12, nil)) as String == name else {
        FileHandle.standardError.write("couldn't load \(name) from \(fontsFolder.path)\n".data(using: .utf8)!)
        exit(1)
    }
}

func loadImage(_ name: String) -> CGImage {
    let url = rawFolder.appendingPathComponent("\(name).png")
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        FileHandle.standardError.write("missing \(url.path)\n".data(using: .utf8)!)
        exit(1)
    }
    return image
}

/// A context with its origin at the top left, as for screen coordinates.
func makeContext(width: Int, height: Int) -> CGContext {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.translateBy(x: 0, y: CGFloat(height))
    context.scaleBy(x: 1, y: -1)
    context.interpolationQuality = .high
    return context
}

/// Draws `image` upright into `rect` (top-left coordinates).
func draw(_ image: CGImage, in rect: CGRect, on context: CGContext) {
    context.saveGState()
    context.translateBy(x: rect.minX, y: rect.maxY)
    context.scaleBy(x: 1, y: -1)
    context.draw(image, in: CGRect(origin: .zero, size: rect.size))
    context.restoreGState()
}

func save(_ context: CGContext, as name: String) {
    let url = outFolder.appendingPathComponent("\(name).png")
    let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    guard CGImageDestinationFinalize(destination) else { exit(1) }
    print("wrote \(url.lastPathComponent)")
}

func colour(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255, alpha: alpha
    )
}

/// The screen's corner radius as a share of its width (iPhone 16 Pro: about 55 of 402 points).
let cornerShare: CGFloat = 0.137

// MARK: Single screenshots

let singles = ["joined-dark", "outline-free", "russian-light", "emoji", "quick-inserts", "look", "pro-max"]
for name in singles {
    let image = loadImage(name)
    let width = 600
    let height = Int((CGFloat(image.height) * CGFloat(width) / CGFloat(image.width)).rounded())
    let context = makeContext(width: width, height: height)
    let rect = CGRect(x: 0, y: 0, width: width, height: height)
    let radius = CGFloat(width) * cornerShare
    context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
    context.clip()
    draw(image, in: rect, on: context)
    save(context, as: name)
}

// MARK: Hero

let heroWidth = 2400, heroHeight = 1760
let hero = makeContext(width: heroWidth, height: heroHeight)
hero.setFillColor(colour(0x1B1B1F))
hero.fill(CGRect(x: 0, y: 0, width: heroWidth, height: heroHeight))
// A faint warm glow behind the middle phone.
let glow = CGGradient(
    colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [colour(0xF2C230, 0.10), colour(0xF2C230, 0)] as CFArray,
    locations: [0, 1]
)!
hero.drawRadialGradient(
    glow, startCenter: CGPoint(x: 1200, y: 1000), startRadius: 0, endCenter: CGPoint(x: 1200, y: 1000), endRadius: 900,
    options: []
)

func drawText(_ text: String, font: String, size: CGFloat, colour textColour: CGColor, centreX: CGFloat, top: CGFloat) {
    let attributes: [NSAttributedString.Key: Any] = [
        .font: CTFontCreateWithName(font as CFString, size, nil),
        .foregroundColor: textColour,
    ]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    let bounds = CTLineGetBoundsWithOptions(line, [])
    hero.saveGState()
    // Text draws with the y axis pointing up: flip back locally.
    hero.textMatrix = .identity
    hero.translateBy(x: centreX - bounds.width / 2, y: top + bounds.height + bounds.minY)
    hero.scaleBy(x: 1, y: -1)
    hero.textPosition = .zero
    CTLineDraw(line, hero)
    hero.restoreGState()
}

drawText("flykType", font: "Geist-SemiBold", size: 120, colour: colour(0xFFFFFF), centreX: 1200, top: 110)
drawText("Tap roughly. Swipe to fix it.", font: "Geist-Regular", size: 52, colour: colour(0x9A9AA2), centreX: 1200, top: 275)
hero.setFillColor(colour(0xF2C230))
hero.addPath(CGPath(roundedRect: CGRect(x: 1160, y: 378, width: 80, height: 8), cornerWidth: 4, cornerHeight: 4, transform: nil))
hero.fillPath()

/// One phone: a dark rim around the screenshot, with a soft shadow.
func drawPhone(_ name: String, centreX: CGFloat, top: CGFloat, screenWidth: CGFloat) {
    let image = loadImage(name)
    let screenHeight = CGFloat(image.height) * screenWidth / CGFloat(image.width)
    let rim: CGFloat = 14
    let screen = CGRect(x: centreX - screenWidth / 2, y: top + rim, width: screenWidth, height: screenHeight)
    let body = screen.insetBy(dx: -rim, dy: -rim)
    let screenRadius = screenWidth * cornerShare
    let bodyPath = CGPath(roundedRect: body, cornerWidth: screenRadius + rim, cornerHeight: screenRadius + rim, transform: nil)

    hero.saveGState()
    hero.setShadow(offset: CGSize(width: 0, height: 30), blur: 80, color: colour(0x000000, 0.55))
    hero.addPath(bodyPath)
    hero.setFillColor(colour(0x0B0B0D))
    hero.fillPath()
    hero.restoreGState()

    hero.saveGState()
    hero.addPath(CGPath(roundedRect: screen, cornerWidth: screenRadius, cornerHeight: screenRadius, transform: nil))
    hero.clip()
    draw(image, in: screen, on: hero)
    hero.restoreGState()

    hero.addPath(bodyPath)
    hero.setStrokeColor(colour(0x4A4A52))
    hero.setLineWidth(3)
    hero.strokePath()
}

drawPhone("joined-dark", centreX: 520, top: 500, screenWidth: 520)
drawPhone("russian-light", centreX: 1880, top: 500, screenWidth: 520)
drawPhone("look", centreX: 1200, top: 460, screenWidth: 540)
save(hero, as: "hero")
