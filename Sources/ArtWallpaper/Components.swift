import SwiftUI
import WallpaperCore

enum Ink {
    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let v = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: Double(v >> 16) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255, alpha: 1)
        })
    }
    static let paper = dynamic(0xFAF6EF, 0x151515), panel = dynamic(0xEFEBE5, 0x2C2924), rule = dynamic(0xE5E1DA, 0x2F2C26), outline = dynamic(0x8B8782, 0x6C6863)
    static let text = dynamic(0x26221F, 0xF0EFEC), second = dynamic(0x504C49, 0xC3C2B7), muted = dynamic(0x726E6A, 0x8F8D86)
    static let accent = dynamic(0x8B303D, 0xC9707B), primary = dynamic(0x8B303D, 0xF0EFEC), onPrimary = dynamic(0xFAF6EF, 0x151515)
}

extension Font {
    static func serif(_ size: Double, italic: Bool = false) -> Font { let f = Font.custom("EB Garamond", size: size); return italic ? f.italic() : f }
}

struct PrimaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.body.weight(.medium)).padding(.horizontal, 16).frame(minHeight: 32)
            .foregroundStyle(Ink.onPrimary).background(Ink.primary.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 6))
    }
}

/// One to five stars. Choosing the current rating again clears it.
struct Stars: View {
    let value: Int?
    var size = 18.0
    var keys = false
    let set: (Int) -> Void
    @Local private var hover: Int?

    var body: some View {
        HStack(spacing: size * 0.15) {
            ForEach(1...5, id: \.self) { n in
                let on = n <= (hover ?? value ?? 0)
                let button = Button { set(n) } label: {
                    Image(systemName: on ? "star.fill" : "star").font(.system(size: size)).foregroundStyle(on ? Ink.accent : Ink.outline)
                        .frame(width: size * 1.35, height: size * 1.5).contentShape(Rectangle())
                }
                .buttonStyle(.plain).onHover { hover = $0 ? n : (hover == n ? nil : hover) }
                .accessibilityLabel("\(n) star\(n == 1 ? "" : "s")").accessibilityAddTraits(value == n ? .isSelected : [])
                if keys { button.keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: []) } else { button }
            }
        }
        .help(value == nil ? "Rate this painting" : "Click the same star again to clear the rating")
    }
}

/// A whole painting, as large as the space allows. The GeometryReader keeps a picture's shape from stretching the window.
struct FittedArt: View {
    let work: Artwork
    var body: some View {
        GeometryReader { g in ArtImage(work: work, large: true).aspectRatio(work.aspect, contentMode: .fit).frame(width: g.size.width, height: g.size.height) }
    }
}

/// Shows the small bundled image at once, then the full one when `large` is set.
struct ArtImage: View {
    let work: Artwork
    var large = false
    @Environment(AppModel.self) private var model
    @Local private var image: NSImage?
    @Local private var loaded: String?

    private static let cache: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 400; return c }()

    var body: some View {
        let shown = (loaded == work.id + "+" ? image : nil) ?? Self.small(work, model.thumbnail(work))
        Group {
            if let shown { Image(nsImage: shown).resizable().interpolation(.high) } else { Ink.panel }
        }
        .task(id: work.id + (large ? "+" : "")) {
            guard large else { return }
            let work = work, store = model.store
            if !store.hasOriginal(work) { try? await Task.sleep(for: .milliseconds(300)) }   // don't download what is only being skipped past
            guard !Task.isCancelled, let file = try? await store.original(work), !Task.isCancelled,
                  let full = try? await Task.detached(operation: { try Renderer.loadImage(file, trim: work.trim, maxPixels: 1800) }).value, !Task.isCancelled else { return }
            image = NSImage(cgImage: full, size: .zero); loaded = work.id + "+"
        }
        .accessibilityLabel("\(work.title), \(work.artist)")
    }

    static func small(_ work: Artwork, _ file: URL) -> NSImage? {
        if let hit = cache.object(forKey: work.id as NSString) { return hit }
        // Bundled thumbnails are already trimmed.
        guard let cg = try? Renderer.loadImage(file, maxPixels: 640) else { return nil }
        let made = NSImage(cgImage: cg, size: .zero); cache.setObject(made, forKey: work.id as NSString); return made
    }
}

/// An image cropped to a fixed shape around its focal point.
struct ArtTile: View {
    let work: Artwork
    var ratio = 1.5
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height, a = work.aspect
            let size = a > w / max(1, h) ? CGSize(width: h * a, height: h) : CGSize(width: w, height: w / a)
            ArtImage(work: work).frame(width: size.width, height: size.height)
                .offset(x: (w - size.width) * work.focusPoint.x, y: (h - size.height) * work.focusPoint.y)
        }
        .aspectRatio(ratio, contentMode: .fit).clipped().clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

struct PaneTitle: View {
    let title: String, note: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.serif(30)).foregroundStyle(Ink.text).accessibilityAddTraits(.isHeader)
            Text(note).foregroundStyle(Ink.second).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A heading with its controls underneath.
struct Group2<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).foregroundStyle(Ink.text).accessibilityAddTraits(.isHeader)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A control with its name in a column of its own, so that controls line up. The control keeps its label for VoiceOver.
struct Row<Content: View>: View {
    let name: String
    @ViewBuilder let content: Content
    init(_ name: String, @ViewBuilder content: () -> Content) { self.name = name; self.content = content() }
    var body: some View {
        HStack(spacing: 8) { Text(name).frame(width: 92, alignment: .leading).accessibilityHidden(true); content.labelsHidden() }
    }
}

struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.callout).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true) }
}

/// What has gone wrong, if anything. Takes no space otherwise.
struct ProblemNote: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let problem = model.problem {
            HStack(alignment: .firstTextBaseline) {
                Text("Note: " + problem).foregroundStyle(Ink.text).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                if model.canDismiss { Button("Dismiss") { model.dismiss() }.buttonStyle(.link).foregroundStyle(Ink.text) }
            }
        }
    }
}
