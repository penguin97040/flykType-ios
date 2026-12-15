import CoreGraphics
import Foundation

/// Spacing used to lay out keys. All values are in points.
public struct LayoutMetrics: Hashable, Sendable {
    public var horizontalGap: CGFloat
    public var verticalGap: CGFloat
    public var edgeInsets: CGFloat
    public var topInset: CGFloat
    public var bottomInset: CGFloat

    public init(horizontalGap: CGFloat = 6, verticalGap: CGFloat = 10, edgeInsets: CGFloat = 3, topInset: CGFloat = 6, bottomInset: CGFloat = 4) {
        self.horizontalGap = horizontalGap
        self.verticalGap = verticalGap
        self.edgeInsets = edgeInsets
        self.topInset = topInset
        self.bottomInset = bottomInset
    }

    public static let standard = LayoutMetrics()
}

/// Where one key sits on screen.
public struct KeyFrame: Hashable, Sendable {
    public var key: KeyDefinition
    public var row: Int
    public var column: Int
    /// The visible key cap.
    public var frame: CGRect
    /// The area that responds to touches. Touch areas tile the keyboard with no gaps.
    public var hitFrame: CGRect

    public var centre: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
}

/// Turns a layout into key frames for a given size. The view and the
/// autocorrect both use this, so tap positions and key centres always agree.
public enum LayoutGeometry {
    public static func frames(for layout: KeyboardLayout, in size: CGSize, metrics: LayoutMetrics = .standard) -> [KeyFrame] {
        let rowCount = layout.rows.count
        guard rowCount > 0, size.width > 0, size.height > 0 else { return [] }

        let usableWidth = size.width - metrics.edgeInsets * 2
        let usableHeight = size.height - metrics.topInset - metrics.bottomInset
        let unit = usableWidth / CGFloat(layout.unitsWide)
        let rowPitch = usableHeight / CGFloat(rowCount)
        let keyHeight = rowPitch - metrics.verticalGap

        var result: [KeyFrame] = []
        for (r, row) in layout.rows.enumerated() {
            let rowWidth = CGFloat(row.units) * unit
            var x = metrics.edgeInsets + (usableWidth - rowWidth) / 2
            let pitchTop = metrics.topInset + CGFloat(r) * rowPitch
            let y = pitchTop + metrics.verticalGap / 2
            for (c, key) in row.keys.enumerated() {
                let w = CGFloat(key.width) * unit
                let cap = CGRect(x: x + metrics.horizontalGap / 2, y: y, width: w - metrics.horizontalGap, height: keyHeight)
                // Touch areas: extend to the gap midpoints; first/last keys reach the screen edge,
                // top row reaches the top, bottom row reaches the bottom.
                let left = c == 0 ? 0 : x
                let right = c == row.keys.count - 1 ? size.width : x + w
                let top = r == 0 ? 0 : pitchTop
                let bottom = r == rowCount - 1 ? size.height : pitchTop + rowPitch
                let hit = CGRect(x: left, y: top, width: right - left, height: bottom - top)
                result.append(KeyFrame(key: key, row: r, column: c, frame: cap, hitFrame: hit))
                x += w
            }
        }
        return result
    }

    /// The key whose touch area contains the point, or the nearest key if none does.
    public static func key(at point: CGPoint, in frames: [KeyFrame]) -> KeyFrame? {
        if let hit = frames.first(where: { $0.hitFrame.contains(point) }) { return hit }
        return frames.min { a, b in
            hypot(a.centre.x - point.x, a.centre.y - point.y) < hypot(b.centre.x - point.x, b.centre.y - point.y)
        }
    }
}
