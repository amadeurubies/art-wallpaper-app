import SwiftUI
import WallpaperCore

struct StylePane: View {
    @Environment(AppModel.self) private var model
    @Local private var preview: NSImage?
    @Local private var sampleID: String?

    private static let families: [String] = NSFontManager.shared.availableFontFamilies.filter { f in !f.hasPrefix(".") && !LabelFont.suggested.contains { $0.id == f } }
    private var sample: Artwork? { sampleID.flatMap { model.artwork($0) } ?? model.current ?? model.rotation.pool.first ?? model.works.first }

    var body: some View {
        @Bindable var model = model
        Page {
            PaneTitle(title: "Style", note: "Changes show here at once, and on your desktop a moment later.")
            VStack(alignment: .leading, spacing: 8) {
                ZStack { Ink.panel; if let preview { Image(nsImage: preview).resizable().aspectRatio(contentMode: .fit) } }
                    .aspectRatio(screen.aspect, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 4)).frame(maxWidth: .infinity, maxHeight: 400, alignment: .leading)
                    .accessibilityLabel("Preview of your wallpaper")
                HStack { Button("Try another painting") { sampleID = model.rotation.pool.randomElement()?.id }; Button("Try an upright one") { sampleID = model.rotation.pool.filter { $0.aspect < 0.95 }.randomElement()?.id } }
            }
            HStack(alignment: .top, spacing: 40) { label($model.preferences.style); picture($model.preferences.style) }
            Button("Restore the original style") { model.preferences.style = Style() }.disabled(model.preferences.style == Style())
        }
        .task(id: PreviewKey(style: model.preferences.style, work: sample?.id)) {
            guard let work = sample else { return }
            let store = model.store, style = model.preferences.style, thumbnail = model.thumbnail(work), screen = screen.scaled(by: min(1, 1500 / Double(screen.width)))
            // Draw from the bundled thumbnail first, then again from the full image once it is here.
            if !store.hasOriginal(work) { preview = await Self.draw(work, thumbnail, trimmed: true, screen, style) ?? preview }
            if let file = try? await store.original(work), !Task.isCancelled, let sharp = await Self.draw(work, file, trimmed: work.image.isFileURL, screen, style), !Task.isCancelled { preview = sharp }
        }
    }

    private struct PreviewKey: Equatable { let style: Style, work: String? }
    private var screen: ScreenSpec { Snapshots.screen ?? NSScreen.main.map { ScreenSpec($0, style: model.preferences.style) } ?? ScreenSpec(width: 2880, height: 1800) }

    private static func draw(_ work: Artwork, _ file: URL, trimmed: Bool, _ screen: ScreenSpec, _ style: Style) async -> NSImage? {
        await Task.detached {
            guard let image = try? Renderer.loadImage(file, trim: trimmed ? nil : work.trim, maxPixels: 2000), let done = try? Renderer.render(image, of: work, on: screen, style: style) else { return nil }
            return NSImage(cgImage: done, size: .zero)
        }.value
    }

    private func label(_ style: Binding<Style>) -> some View {
        Group2(title: "Label") {
            Toggle("Show a label", isOn: style.showLabel)
            Group {
                Row("Font") {
                    Picker("Font", selection: style.font) {
                        ForEach(LabelFont.suggested, id: \.id) { Text($0.name).tag($0.id) }
                        Divider()
                        ForEach(Self.families, id: \.self) { Text($0).tag($0) }
                    }
                }
                Row("Position") {
                    Picker("Position", selection: style.position) {
                        Text("Bottom left").tag(Style.Position.bottomLeft); Text("Bottom centre").tag(Style.Position.bottomCentre); Text("Bottom right").tag(Style.Position.bottomRight)
                        Text("Top left").tag(Style.Position.topLeft); Text("Top right").tag(Style.Position.topRight)
                    }
                }
                Row("Colour") {
                    Picker("Colour", selection: style.ink) { Text("Automatic").tag(Style.Ink.automatic); Text("Light").tag(Style.Ink.light); Text("Dark").tag(Style.Ink.dark) }
                }
                Row("Size") { Slider(value: style.labelScale, in: 0.6...2) { Text("Size") } }
                Toggle("Italic title", isOn: style.italicTitle)
                Toggle("Artist in small capitals", isOn: style.smallCaps)
                Text("Include").foregroundStyle(Ink.second).padding(.top, 4)
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                    GridRow { Toggle("Original title", isOn: style.showOriginalTitle); Toggle("Date", isOn: style.showDate) }
                    GridRow { Toggle("Artist", isOn: style.showArtist); Toggle("Medium", isOn: style.showMedium) }
                    GridRow { Toggle("Nationality and dates", isOn: style.showLife); Toggle("Museum", isOn: style.showMuseum) }
                }
            }
            .disabled(!style.wrappedValue.showLabel)
        }
    }

    private static func explain(_ framing: Style.Framing) -> String {
        switch framing {
        case .automatic: "Fills the screen when little would be cut off. Otherwise shows the whole picture on a wall."
        case .fill: "Crops around the most important part of the picture."
        case .whole: "Never crops. The picture hangs on a wall."
        }
    }

    private func picture(_ style: Binding<Style>) -> some View {
        Group2(title: "Picture") {
            Row("Framing") {
                Picker("Framing", selection: style.framing) {
                    Text("Automatic").tag(Style.Framing.automatic); Text("Fill the screen").tag(Style.Framing.fill); Text("Show the whole picture").tag(Style.Framing.whole)
                }
            }
            Hint(Self.explain(style.wrappedValue.framing))
            Row("Wall") {
                Picker("Wall", selection: style.wall) {
                    Text("Matched to the painting").tag(Style.Wall.matched); Text("Charcoal").tag(Style.Wall.charcoal); Text("Black").tag(Style.Wall.black)
                    Text("Gallery white").tag(Style.Wall.gallery); Text("My own colour").tag(Style.Wall.custom)
                }
            }
            if style.wrappedValue.wall == .custom {
                ColorPicker("Wall colour", selection: Binding { Color(hex: style.wrappedValue.customWall) } set: { style.wrappedValue.customWall = $0.hex }, supportsOpacity: false)
            }
            Row("Space around") { Slider(value: style.marginScale, in: 0...2.5) { Text("Space around") } }
            Toggle("Soft shadow", isOn: style.shadow)
        }
    }
}

extension Color {
    init(hex: String) {
        let v = Int(hex.dropFirst(), radix: 16) ?? 0x2F3A36
        self.init(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
    var hex: String {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "#2F3A36" }
        let part = { (v: CGFloat) in Int((min(1, max(0, v)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", part(c.redComponent), part(c.greenComponent), part(c.blueComponent))
    }
}
