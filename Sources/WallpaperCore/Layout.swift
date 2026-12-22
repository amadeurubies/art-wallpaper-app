import CoreGraphics
import Foundation

/// A screen in device pixels. `insets` are the strips covered by the menu bar and the Dock.
public struct ScreenSpec: Equatable, Hashable, Sendable {
    public var width, height: Int
    public var top, left, bottom, right: Double
    public init(width: Int, height: Int, top: Double = 0, left: Double = 0, bottom: Double = 0, right: Double = 0) {
        self.width = width; self.height = height; self.top = top; self.left = left; self.bottom = bottom; self.right = right
    }
    /// One layout unit in pixels: 1/1440 of the width of a 16:10 screen, and the same share of the area on any other shape.
    public var unit: Double { (Double(width) * Double(height) / (1440 * 900)).squareRoot() }
    public var aspect: Double { Double(width) / Double(height) }
    public func scaled(by f: Double) -> ScreenSpec {
        ScreenSpec(width: max(1, Int((Double(width) * f).rounded())), height: max(1, Int((Double(height) * f).rounded())),
                   top: top * f, left: left * f, bottom: bottom * f, right: right * f)
    }
}

/// Where the painting and its label go. Pure geometry with the origin at the top left, so it can be tested without drawing.
public struct Layout: Equatable, Sendable {
    public var fills: Bool
    /// Where the whole image is drawn. When filling it runs past the screen edges.
    public var image: CGRect
    public var label: CGRect?

    /// The share of a picture lost when it is cropped to cover a screen.
    public static func cropLoss(_ aspect: Double, on screen: Double) -> Double { aspect >= screen ? 1 - screen / aspect : 1 - aspect / screen }
    /// "Automatic" framing fills the screen up to this loss, and otherwise shows the whole picture.
    public static let fillLoss = 0.23

    /// - Parameter measure: the label's size for a given maximum width, or nil when there is no label.
    public init(aspect: Double, focus: CGPoint, neverCrop: Bool, screen: ScreenSpec, style: Style, measure: ((Double) -> CGSize)?) {
        let u = screen.unit, w = Double(screen.width), h = Double(screen.height)
        let edge = 56 * u
        let safe = CGRect(x: screen.left, y: screen.top, width: w - screen.left - screen.right, height: h - screen.top - screen.bottom)
        let position = style.position, atTop = position == .topLeft || position == .topRight

        func place(_ size: CGSize) -> CGRect {
            let x: Double = switch position {
            case .bottomLeft, .topLeft: safe.minX + edge
            case .bottomRight, .topRight: safe.maxX - edge - size.width
            case .bottomCentre: safe.midX - size.width / 2
            }
            return CGRect(x: x, y: atTop ? safe.minY + 40 * u : safe.maxY - 44 * u - size.height, width: size.width, height: size.height)
        }

        let widest = min(600 * u * max(1, style.labelScale), safe.width - 2 * edge)
        let fill = !neverCrop && (style.framing == .fill || (style.framing == .automatic && Self.cropLoss(aspect, on: w / h) <= Self.fillLoss))
        if fill {
            fills = true
            let size = aspect > w / h ? CGSize(width: h * aspect, height: h) : CGSize(width: w, height: w / aspect)
            image = CGRect(x: (w - size.width) * focus.x, y: (h - size.height) * focus.y, width: size.width, height: size.height)
            label = measure.map { place($0(widest)) }
            return
        }

        fills = false
        let margin = edge * style.marginScale
        let wall = safe.insetBy(dx: min(margin, safe.width / 3), dy: min(margin, safe.height / 3))
        func fit(_ box: CGRect) -> CGRect {
            let width = min(box.width, box.height * aspect), height = width / aspect
            return CGRect(x: box.midX - width / 2, y: box.midY - height / 2, width: width, height: height)
        }
        guard let measure else { image = fit(wall); label = nil; return }

        // Under (or over) the painting: the label takes a band and the painting has the rest.
        let gap = 24 * u, below = place(measure(widest))
        var band = wall
        if atTop { band.origin.y = max(wall.minY, below.maxY + gap); band.size.height = wall.maxY - band.minY }
        else { band.size.height = min(wall.maxY, below.minY - gap) - wall.minY }
        let stacked = fit(band)

        // Beside it: the painting has the full height and the label sits in the empty column next to it.
        var beside: (image: CGRect, label: CGRect)?
        if position != .bottomCentre {
            let column = 180 * u * max(1, style.labelScale), clear = edge + column + 40 * u
            let box = CGRect(x: safe.minX + clear, y: wall.minY, width: safe.width - 2 * clear, height: wall.height)
            if box.width > 0 {
                let candidate = fit(box), room = candidate.minX - safe.minX - edge - 40 * u
                let size = measure(min(widest, room))
                if size.height <= safe.height - 96 * u, size.width <= room + 1 { beside = (candidate, place(size)) }
            }
        }
        if let b = beside, b.image.height >= stacked.height { image = b.image; label = b.label }
        else { image = stacked; label = below }
    }
}
