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

    /// How far the keys at the sides reach into their neighbours, as a fraction of the
    /// neighbour's width (see `aim`).
    public static let edgeReach: CGFloat = 0.12

    /// The key a finger landing at `point` is taken to mean, and where on the keyboard it is taken
    /// to have aimed. Touch areas tile the keyboard evenly, but touches don't fall evenly:
    ///
    /// - **At the sides** the screen only senses the part of the finger that is on it, and a thumb
    ///   tends to stop short, so touches meant for the outermost key land too far in. Points on
    ///   the outermost key and the one beside it are stretched outwards, so the outer key
    ///   reaches `edgeReach` into its neighbour. The autocorrect is given the same stretched
    ///   point, so it agrees with the key shown.
    /// - **Beside shift, delete and the emoji key** a letter missed by a hair does something the user
    ///   never asked for, so letters reach the same way into those keys.
    ///
    /// Everywhere else the point is unchanged.
    public static func aim(at point: CGPoint, in frames: [KeyFrame]) -> (key: KeyFrame, point: CGPoint)? {
        guard let key = key(at: point, in: frames) else { return nil }
        let row = frames.filter { $0.row == key.row }
        func neighbour(_ offset: Int) -> KeyFrame? { row.first { $0.column == key.column + offset } }

        switch key.key.kind {
        case .character:
            let last = row.map(\.column).max() ?? 0
            // The outermost key and the one beside it, on whichever side this key is.
            for (edgeColumn, side) in [(0, CGFloat(-1)), (last, CGFloat(1))] where abs(key.column - edgeColumn) <= 1 {
                guard let edge = row.first(where: { $0.column == edgeColumn }),
                      let inner = row.first(where: { $0.column == edgeColumn - Int(side) }),
                      case .character = edge.key.kind, case .character = inner.key.kind else { continue }
                let border = side < 0 ? edge.hitFrame.maxX : edge.hitFrame.minX
                let reach = inner.hitFrame.width * edgeReach
                // Distances outwards from the middle of the inner key, so both sides read alike.
                let middle = inner.hitFrame.midX
                let toBorder = abs(border - middle), toScreen = abs((side < 0 ? edge.hitFrame.minX : edge.hitFrame.maxX) - middle)
                let out = (point.x - middle) * side
                guard out > 0, toBorder > reach, toScreen > toBorder else { continue }
                let aimed = out < toBorder - reach
                    ? out * toBorder / (toBorder - reach)
                    : toBorder + (out - (toBorder - reach)) * (toScreen - toBorder) / (toScreen - (toBorder - reach))
                let x = middle + aimed * side
                // A border belongs to the key on its right, as in `key(at:in:)`.
                let isOuter = side < 0 ? aimed > toBorder : aimed >= toBorder
                return (isOuter ? edge : inner, CGPoint(x: x, y: point.y))
            }
        case .shift, .backspace:
            for offset in [-1, 1] {
                guard let letter = neighbour(offset), letter.key.isLetter else { continue }
                let border = offset < 0 ? letter.hitFrame.maxX : letter.hitFrame.minX
                if abs(point.x - border) < letter.hitFrame.width * edgeReach {
                    return (letter, CGPoint(x: border + CGFloat(offset) * 0.5, y: point.y))
                }
            }
        case .emoji:
            if let letter = frames.first(where: { $0.row == key.row - 1 && $0.key.isLetter && $0.hitFrame.minX <= point.x && point.x < $0.hitFrame.maxX }),
               point.y - letter.hitFrame.maxY < letter.hitFrame.height * edgeReach {
                return (letter, CGPoint(x: point.x, y: letter.hitFrame.maxY - 0.5))
            }
        default:
            break
        }
        return (key, point)
    }
}
