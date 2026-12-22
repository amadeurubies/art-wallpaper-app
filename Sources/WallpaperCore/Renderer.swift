import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Draws one painting for one screen: the picture, the wall behind it, and the label.
public enum Renderer {
    static let paper = RGB(247 / 255, 245 / 255, 240 / 255), black = RGB(26 / 255, 25 / 255, 23 / 255)
    /// Bump when a change here should redraw wallpapers people already have on disk.
    static let version = 1

    public enum Failure: Error { case unreadableImage, noContext }

    /// Reads an image no larger than needed, with its trim already cut off.
    public static func loadImage(_ file: URL, trim: Artwork.Trim? = nil, maxPixels: Int) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: maxPixels] as CFDictionary)
        else { throw Failure.unreadableImage }
        guard let t = trim else { return image }
        let w = Double(image.width), h = Double(image.height)
        return image.cropping(to: CGRect(x: w * t.l, y: h * t.t, width: w * (1 - t.l - t.r), height: h * (1 - t.t - t.b)).integral) ?? image
    }

    public static func render(_ image: CGImage, of work: Artwork, on screen: ScreenSpec, style: Style) throws -> CGImage {
        let W = screen.width, H = screen.height, u = screen.unit
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Failure.noContext }
        ctx.interpolationQuality = .high
        let flip = { (r: CGRect) in CGRect(x: r.minX, y: Double(H) - r.maxY, width: r.width, height: r.height) }

        let measuring = Label(work, style: style, unit: u, ink: paper)   // the ink doesn't change the size
        let layout = Layout(aspect: Double(image.width) / Double(image.height), focus: work.focusPoint, neverCrop: work.neverCrop ?? false,
                            screen: screen, style: style, measure: measuring.map { l in { l.size(maxWidth: $0) } })

        let wall: RGB = switch style.wall {
        case .matched: RGB.mean(of: image).wallTone
        case .charcoal: RGB(0.12, 0.12, 0.125)
        case .black: RGB(0, 0, 0)
        case .gallery: RGB(0.925, 0.915, 0.89)
        case .custom: RGB(hex: style.customWall) ?? RGB(0.12, 0.12, 0.125)
        }
        ctx.setFillColor(wall.cg()); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        if !layout.fills, style.shadow {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -12 * u), blur: 44 * u, color: CGColor(gray: 0, alpha: 0.5))
            ctx.setFillColor(wall.cg()); ctx.fill(flip(layout.image)); ctx.restoreGState()
        }
        ctx.draw(image, in: flip(layout.image))

        if let rect = layout.label {
            // What lies under the label decides between light and dark ink.
            var under = wall
            if layout.fills {
                let k = Double(image.width) / layout.image.width
                under = RGB.mean(of: image, in: CGRect(x: (rect.minX - layout.image.minX) * k, y: (rect.minY - layout.image.minY) * k, width: rect.width * k, height: rect.height * k))
            }
            let dark = switch style.ink { case .automatic: under.lightness >= 58; case .light: false; case .dark: true }
            if layout.fills {
                let L = under.lightness
                let strength = dark ? 0.28 + max(0, 58 - L) / 100 : min(0.6, 0.16 + max(0, L - 22) / 100)
                veil(ctx, behind: rect, position: style.position, width: Double(W), height: Double(H), colour: dark ? RGB(0.925, 0.914, 0.886) : RGB(0.03, 0.03, 0.04), strength: min(0.6, strength))
            }
            let label = Label(work, style: style, unit: u, ink: dark ? black : paper)
            ctx.saveGState()
            if !dark { ctx.setShadow(offset: .zero, blur: 14 * u, color: CGColor(gray: 0, alpha: 0.45)) }
            label?.draw(in: ctx, rect: flip(rect)); ctx.restoreGState()
        }
        guard let out = ctx.makeImage() else { throw Failure.noContext }
        return out
    }

    /// A soft patch in the label's corner so that it reads over a busy painting.
    private static func veil(_ ctx: CGContext, behind label: CGRect, position: Style.Position, width W: Double, height H: Double, colour: RGB, strength: Double) {
        let x: Double = switch position { case .bottomLeft, .topLeft: 0; case .bottomCentre: W / 2; case .bottomRight, .topRight: W }
        let y: Double = position == .topLeft || position == .topRight ? H : 0
        let reachX = max(0.62 * W, label.width * 1.5) * (position == .bottomCentre ? 0.75 : 1), reachY = max(0.52 * H, label.height * 1.8)
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [colour.cg(alpha: strength), colour.cg(alpha: strength * 0.6), colour.cg(alpha: 0)] as CFArray, locations: [0, 0.38, 1]) else { return }
        ctx.saveGState(); ctx.translateBy(x: x, y: y); ctx.scaleBy(x: reachX, y: reachY)
        ctx.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: []); ctx.restoreGState()
    }

    public static func write(_ image: CGImage, to file: URL, quality: Double = 0.93) throws {
        let part = file.appendingPathExtension("part")
        guard let dest = CGImageDestinationCreateWithURL(part as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
        _ = try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: part, to: file)
    }

    /// Changes whenever the finished picture would, because macOS keeps showing a cached copy of a file whose name stays the same.
    public static func fileName(_ work: Artwork, _ screen: ScreenSpec, _ style: Style) -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        var data = (try? encoder.encode(style)) ?? Data()
        data.append((try? encoder.encode(work)) ?? Data())
        data.append(Data("\(version) \(screen)".utf8))
        let hash = data.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        return "\(work.id)-\(screen.width)x\(screen.height)-\(String(hash, radix: 16)).jpg"
    }
}
