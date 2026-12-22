// Draws the app icon: a framed moonlit landscape. Run `swift tools/icon.swift` to write Resources/AppIcon.icns.
import AppKit

func colour(_ hex: UInt32, _ alpha: Double = 1) -> CGColor {
    CGColor(srgbRed: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: alpha)
}

func draw(_ pixels: Int) -> CGImage {
    let c = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: Double(pixels) / 1024, y: Double(pixels) / 1024); c.interpolationQuality = .high
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    func gradient(_ a: UInt32, _ b: UInt32) -> CGGradient { CGGradient(colorsSpace: space, colors: [colour(a), colour(b)] as CFArray, locations: [0, 1])! }

    // The wall, in Apple's icon shape: 824 points wide with room for a shadow.
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: colour(0, 0.3)); c.addPath(tile); c.setFillColor(colour(0xFAF6EF)); c.fillPath(); c.restoreGState()
    c.saveGState(); c.addPath(tile); c.clip(); c.drawLinearGradient(gradient(0xFDFAF5, 0xE9E3D9), start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: []); c.restoreGState()

    // Frame, then picture.
    let frame = CGRect(x: 222, y: 282, width: 580, height: 460), picture = frame.insetBy(dx: 38, dy: 38)
    c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -16), blur: 34, color: colour(0x26221F, 0.45)); c.setFillColor(colour(0x3A2A20)); c.fill(frame); c.restoreGState()
    c.setFillColor(colour(0xB08A4E)); c.fill(frame.insetBy(dx: 26, dy: 26))
    c.saveGState(); c.clip(to: picture)
    c.drawLinearGradient(gradient(0x14284A, 0xD98C6A), start: CGPoint(x: 0, y: picture.maxY), end: CGPoint(x: 0, y: picture.minY + 90), options: .drawsAfterEndLocation)
    c.setFillColor(colour(0xFBEFD5)); c.fillEllipse(in: CGRect(x: 596, y: 566, width: 74, height: 74))
    func hill(_ hex: UInt32, _ points: [(Double, Double)]) {
        c.beginPath(); c.move(to: CGPoint(x: picture.minX, y: picture.minY)); c.addLine(to: CGPoint(x: points[0].0, y: points[0].1))
        for i in stride(from: 1, to: points.count - 1, by: 2) { c.addQuadCurve(to: CGPoint(x: points[i + 1].0, y: points[i + 1].1), control: CGPoint(x: points[i].0, y: points[i].1)) }
        c.addLine(to: CGPoint(x: picture.maxX, y: picture.minY)); c.closePath(); c.setFillColor(colour(hex)); c.fillPath()
    }
    hill(0x6E4A63, [(260, 470), (380, 600), (500, 470), (640, 560), (764, 450)])
    hill(0x8B303D, [(260, 400), (330, 440), (470, 410), (620, 370), (764, 430)])
    hill(0x2A1E2C, [(260, 360), (400, 390), (540, 350), (660, 330), (764, 350)])
    c.restoreGState()
    return c.makeImage()!
}

let set = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set); try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let png = NSBitmapImageRep(cgImage: draw(size * scale)).representation(using: .png, properties: [:])!
        try png.write(to: set.appendingPathComponent("icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"))
    }
}
let make = Process(); make.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil"); make.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try make.run(); make.waitUntilExit(); exit(make.terminationStatus)
