import CoreGraphics
import Foundation

struct RGB: Equatable {
    var r, g, b: Double   // sRGB, 0–1

    init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    init?(hex: String) {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard digits.count == 6, let v = Int(digits, radix: 16) else { return nil }
        self.init(Double(v >> 16) / 255, Double(v >> 8 & 255) / 255, Double(v & 255) / 255)
    }

    static func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    static func gamma(_ v: Double) -> Double { let c = min(1, max(0, v)); return c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055 }

    var luminance: Double { 0.2126 * Self.linear(r) + 0.7152 * Self.linear(g) + 0.0722 * Self.linear(b) }
    /// CIE lightness, 0 (black) to 100 (white).
    var lightness: Double { let y = luminance; return y > 216.0 / 24389 ? 116 * cbrt(y) - 16 : y * 24389 / 27 }

    func cg(alpha: Double = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: alpha) }

    /// A dark, quiet wall in the painting's own hue: OKLCH lightness 0.24, half the chroma of its mean colour, at most 0.035.
    var wallTone: RGB {
        let R = Self.linear(r), G = Self.linear(g), B = Self.linear(b)
        let l = cbrt(0.4122214708 * R + 0.5363325363 * G + 0.0514459929 * B)
        let m = cbrt(0.2119034982 * R + 0.6806995451 * G + 0.1073969566 * B)
        let s = cbrt(0.0883024619 * R + 0.2817188376 * G + 0.6299787005 * B)
        var a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s, b2 = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        let chroma = hypot(a, b2), wanted = min(0.035, chroma / 2), k = chroma > 0 ? wanted / chroma : 0
        a *= k; b2 *= k
        let L = 0.24, l2 = pow(L + 0.3963377774 * a + 0.2158037573 * b2, 3), m2 = pow(L - 0.1055613458 * a - 0.0638541728 * b2, 3), s2 = pow(L - 0.0894841775 * a - 1.2914855480 * b2, 3)
        return RGB(Self.gamma(4.0767416621 * l2 - 3.3077115913 * m2 + 0.2309699292 * s2),
                   Self.gamma(-1.2684380046 * l2 + 2.6097574011 * m2 - 0.3413193965 * s2),
                   Self.gamma(-0.0041960863 * l2 - 0.7034186147 * m2 + 1.7076147010 * s2))
    }

    /// The mean colour of part of an image (in its own pixels), averaged in linear light.
    static func mean(of image: CGImage, in rect: CGRect? = nil) -> RGB {
        let part = rect.flatMap { image.cropping(to: $0.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))) } ?? image
        let n = 24
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return RGB(0.2, 0.2, 0.2) }
        ctx.interpolationQuality = .medium
        ctx.draw(part, in: CGRect(x: 0, y: 0, width: n, height: n))
        var r = 0.0, g = 0.0, b = 0.0
        for i in stride(from: 0, to: px.count, by: 4) { r += linear(Double(px[i]) / 255); g += linear(Double(px[i + 1]) / 255); b += linear(Double(px[i + 2]) / 255) }
        let k = Double(n * n)
        return RGB(gamma(r / k), gamma(g / k), gamma(b / k))
    }
}
