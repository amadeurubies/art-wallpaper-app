import CoreGraphics
import Foundation
import Testing
@testable import WallpaperCore

func picture(_ w: Int, _ h: Int, left: CGColor = CGColor(srgbRed: 0.1, green: 0.1, blue: 0.3, alpha: 1), right: CGColor? = nil) -> CGImage {
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.setFillColor(left); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    if let right { c.setFillColor(right); c.fill(CGRect(x: w / 2, y: 0, width: w - w / 2, height: h)) }
    return c.makeImage()!
}

struct Layouts {
    static let screens = [
        ScreenSpec(width: 2880, height: 1864, top: 74, bottom: 160), ScreenSpec(width: 1920, height: 1080, top: 24, left: 80), ScreenSpec(width: 5120, height: 2880, top: 50, bottom: 140),
        ScreenSpec(width: 3440, height: 1440, top: 24, bottom: 70), ScreenSpec(width: 1080, height: 1920, top: 24, bottom: 70),
    ]
    static let labels: [(Double) -> CGSize] = [   // a short label and a long one that wraps when the column is narrow
        { CGSize(width: min($0, 300), height: 70) }, { max in CGSize(width: min(max, 900), height: 60 * (900 / min(max, 900)).rounded(.up) + 40) },
    ]

    /// Nothing may leave the screen, sit under the Dock, or cover the painting's label.
    @Test(arguments: screens, Style.Position.allCases) func wholePicturesAndLabelsNeverCollide(screen: ScreenSpec, position: Style.Position) {
        for aspect in [0.3, 0.6, 0.8, 1, 1.2, 1.24, 1.5, 1.8, 2.5, 5] { for scale in [0.6, 1, 2.0] { for margin in [0.0, 1, 2.5] { for label in Self.labels {
            var style = Style(); style.framing = .whole; style.position = position; style.labelScale = scale; style.marginScale = margin
            let l = Layout(aspect: aspect, focus: CGPoint(x: 0.5, y: 0.5), neverCrop: false, screen: screen, style: style) { let s = label($0 / scale / screen.unit); return CGSize(width: s.width * scale * screen.unit, height: s.height * scale * screen.unit) }
            let safe = CGRect(x: screen.left, y: screen.top, width: Double(screen.width) - screen.left - screen.right, height: Double(screen.height) - screen.top - screen.bottom)
            let what: Comment = "aspect \(aspect), label ×\(scale), margin ×\(margin): \(l)"
            #expect(safe.insetBy(dx: -1, dy: -1).contains(l.image), what)
            #expect(safe.insetBy(dx: -1, dy: -1).contains(l.label!), what)
            #expect(!l.image.intersects(l.label!), what)
            #expect(abs(l.image.width / l.image.height - aspect) < 0.01 && l.image.height > 60, what)
        } } } }
    }

    @Test func automaticFillsOnlyWhenLittleIsLost() {
        let screen = ScreenSpec(width: 2880, height: 1800), c = CGPoint(x: 0.5, y: 0.5)
        func fills(_ a: Double, never: Bool = false) -> Bool { Layout(aspect: a, focus: c, neverCrop: never, screen: screen, style: Style(), measure: nil).fills }
        #expect(fills(1.6) && fills(1.3) && fills(2.0) && !fills(1.1) && !fills(2.2) && !fills(0.7) && !fills(1.6, never: true))
    }

    @Test func fillingCoversTheScreenAndKeepsTheFocusInView() {
        var style = Style(); style.framing = .fill
        for a in [0.5, 1, 1.6, 3] { for f in [0.0, 0.3, 1] {
            let i = Layout(aspect: a, focus: CGPoint(x: f, y: f), neverCrop: false, screen: ScreenSpec(width: 2880, height: 1800), style: style, measure: nil).image
            #expect(i.minX <= 0.5 && i.minY <= 0.5 && i.maxX >= 2879.5 && i.maxY >= 1799.5)
            let point = CGPoint(x: i.minX + i.width * f, y: i.minY + i.height * f)
            #expect(CGRect(x: -1, y: -1, width: 2882, height: 1802).contains(point))
        } }
    }
}

struct Drawing {
    let screen = ScreenSpec(width: 1440, height: 900)
    func label(_ change: (inout Style) -> Void = { _ in }) -> Style { var s = Style(); s.font = "Helvetica Neue"; change(&s); return s }
    /// How much the bottom-left corner differs from the same picture drawn without a label.
    func inkLightness(_ base: CGImage, _ style: Style) throws -> (min: Double, max: Double) {
        let done = try Renderer.render(base, of: work("Title of a painting", artist: "An artist"), on: screen, style: style)
        var values: [Double] = []
        for x in stride(from: 50, to: 330, by: 1) { for y in stride(from: 780, to: 860, by: 2) { values.append(RGB.mean(of: done.cropping(to: CGRect(x: x, y: y, width: 1, height: 1))!).lightness) } }
        return (values.min()!, values.max()!)
    }

    @Test func labelInkContrastsWithThePainting() throws {
        let pale = try inkLightness(picture(1600, 1000, left: CGColor(gray: 0.9, alpha: 1)), label()), dark = try inkLightness(picture(1600, 1000), label())
        #expect(pale.min < 30, "dark ink on a pale painting"); #expect(dark.max > 85, "light ink on a dark painting")
        let none = try inkLightness(picture(1600, 1000), label { $0.showLabel = false })
        #expect(none.max - none.min < 2, "no label, no marks")
    }

    @Test func wallColours() throws {
        func corner(_ wall: Style.Wall, _ hex: String = "#336699") throws -> RGB {
            let done = try Renderer.render(picture(500, 1000), of: work("w"), on: screen, style: label { $0.wall = wall; $0.customWall = hex; $0.showLabel = false; $0.shadow = false })
            return RGB.mean(of: done, in: CGRect(x: 5, y: 5, width: 20, height: 20))
        }
        #expect(try corner(.custom).lightness - RGB(hex: "#336699")!.lightness < 1)
        #expect(try corner(.black).lightness < 1); #expect(try corner(.gallery).lightness > 88)
        let matched = try corner(.matched); #expect(matched.b > matched.r && matched.lightness < 20, "a dark wall in the painting's own blue")
        #expect(try corner(.custom, "nonsense").lightness < 20)
    }

    @Test func trimIsCutOff() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("trim-\(UUID()).jpg"); defer { try? FileManager.default.removeItem(at: file) }
        try Renderer.write(picture(1000, 400, left: CGColor(gray: 0, alpha: 1), right: CGColor(gray: 1, alpha: 1)), to: file)
        let cut = try Renderer.loadImage(file, trim: .init(l: 0.5), maxPixels: 1000)
        #expect(cut.width == 500 && cut.height == 400); #expect(RGB.mean(of: cut).lightness > 97)
    }

    @Test func anyChangeGivesANewFileName() {
        let w = work("w"), base = Renderer.fileName(w, screen, Style()); var bigger = Style(); bigger.labelScale = 1.1; var renamed = w; renamed.title = "New"
        #expect(base == Renderer.fileName(w, screen, Style()))
        #expect(Set([base, Renderer.fileName(w, screen, bigger), Renderer.fileName(renamed, screen, Style()), Renderer.fileName(w, ScreenSpec(width: 1440, height: 900, bottom: 80), Style())]).count == 4)
    }
}

struct Files {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("store-\(UUID())")
    func done() { try? FileManager.default.removeItem(at: home) }

    @Test func ownPicturesAreCopiedInAndDrawn() async throws {
        defer { done() }
        let store = try ImageStore(home: home, userAgent: "test"), source = home.appendingPathComponent("My photo.jpg")
        try Renderer.write(picture(1200, 800), to: source)
        let own = try await store.addOwn(source); try FileManager.default.removeItem(at: source)
        #expect(own.title == "My photo" && own.aspect == 1.5 && own.collections == ["own"])
        let made = try await store.wallpaper(own, screen: ScreenSpec(width: 800, height: 500), style: Style())
        let image = try Renderer.loadImage(made, maxPixels: 4000); #expect(image.width == 800 && image.height == 500)
        await store.setLimit(0); #expect(FileManager.default.fileExists(atPath: own.image.path), "tidying must never delete someone's own picture")
        await store.removeOwn(own); #expect(!FileManager.default.fileExists(atPath: own.image.path))
        try "not a picture".write(to: source, atomically: true, encoding: .utf8)
        await #expect(throws: ImageStore.Failure.notAnImage) { try await store.addOwn(source) }
    }

    @Test func tidyingRemovesTheOldestDownloadsFirst() async throws {
        defer { done() }
        let store = try ImageStore(home: home, userAgent: "test")
        for i in 0..<5 {
            let f = home.appendingPathComponent("Originals/w\(i).img"); try Data(count: 1000).write(to: f)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: Double(i) * 60 - 1000)], ofItemAtPath: f.path)
        }
        await store.setLimit(2500, keeping: ["w0"])
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent("Originals").path)) == ["w0.img", "w4.img"])
    }

    @Test func settingsSurviveUnknownAndDamagedValues() throws {
        let json = #"{"collections":["impressionism"],"intervalMinutes":7,"quietEnd":99999,"style":{"font":"Didot","labelScale":50,"wall":"plaid"},"fromTheFuture":1}"#
        let p = try JSONDecoder().decode(Preferences.self, from: Data(json.utf8))
        #expect(p.collections == ["impressionism"] && p.intervalMinutes == 30 && p.quietEnd == 1439 && p.style.font == "Didot" && p.style.labelScale == 2 && p.style.wall == .matched)
        #expect(!p.started, "a damaged file must not start changing the desktop")
        #expect(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p)) == p)
    }
}
