import SwiftUI
import WallpaperCore

enum Pane: String, CaseIterable, Identifiable {
    case collections = "Collections", gallery = "Gallery", rate = "Rate", style = "Style", rotation = "Rotation", about = "About"
    var id: String { rawValue }
}

struct MainWindow: View {
    @Local private var pane: Pane
    @Environment(AppModel.self) private var model
    private let rateMode: RatePane.Mode
    init(pane: Pane, rateMode: RatePane.Mode = .single) { _pane = Local(wrappedValue: pane); self.rateMode = rateMode }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Pane.allCases) { p in
                    Button { pane = p } label: {
                        Text(p.rawValue).fontWeight(p == pane ? .semibold : .regular).foregroundStyle(Ink.text)
                            .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                            .background(p == pane ? Ink.panel : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(p == pane ? .isSelected : [])
                }
                Spacer()
            }
            .padding(12).padding(.top, 32).frame(width: 170)
            Rectangle().fill(Ink.rule).frame(width: 1)
            VStack(spacing: 0) {
                if !model.preferences.started { startBanner }
                Group {
                    switch pane {
                    case .collections: CollectionsPane()
                    case .gallery: GalleryPane()
                    case .rate: RatePane(mode: rateMode)
                    case .style: StylePane()
                    case .rotation: RotationPane()
                    case .about: AboutPane()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let problem = model.problem {
                    Text("Note: " + problem).foregroundStyle(Ink.text).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Ink.panel)
                }
            }
        }
        .background(Ink.paper).tint(Ink.accent).ignoresSafeArea(edges: .top)
        .frame(minWidth: 820, minHeight: 560)
    }

    private var startBanner: some View {
        HStack(spacing: 16) {
            Text("Your desktop hasn’t been changed yet. Choose some collections, adjust the style if you like, then press Start.").foregroundStyle(Ink.text).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Start") { model.begin() }.buttonStyle(PrimaryButton()).disabled(model.rotation.pool.isEmpty)
        }
        .padding(.horizontal, 28).padding(.vertical, 14).padding(.top, 20).background(Ink.panel)
    }
}

/// The scrolling page every pane sits on.
struct Page<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 28) { content }.padding(28).frame(maxWidth: 1000, alignment: .leading).frame(maxWidth: .infinity, alignment: .leading) }
    }
}

struct CollectionsPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let count = model.rotation.pool.count
        Page {
            PaneTitle(title: "Collections", note: "\(count) painting\(count == 1 ? "" : "s") in your rotation. Choose as many collections as you like.")
            section("Start here", .featured); section("Genres", .genre); section("Subjects and moods", .theme)
            Group2(title: "Your own pictures") {
                Hint("Add images from your Mac to the rotation. They stay on your Mac.")
                Button("Add pictures…") {
                    let panel = NSOpenPanel(); panel.allowedContentTypes = [.image]; panel.allowsMultipleSelection = true
                    if panel.runModal() == .OK { model.addPictures(panel.urls) }
                }
            }
        }
    }

    private func section(_ title: String, _ kind: ArtCollection.Kind) -> some View {
        Group2(title: title) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 16, alignment: .top)], alignment: .leading, spacing: 20) {
                ForEach(model.collections.filter { $0.kind == kind }) { card($0) }
            }
        }
    }

    private func card(_ c: ArtCollection) -> some View {
        let works = model.works.filter { $0.collections.contains(c.id) }, on = model.preferences.collections.contains(c.id)
        let cover = c.cover.flatMap { model.artwork($0) } ?? works.first
        return Button {
            if on { model.preferences.collections.remove(c.id) } else { model.preferences.collections.insert(c.id) }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                if let cover { ArtTile(work: cover).opacity(on ? 1 : 0.75).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Ink.accent, lineWidth: on ? 3 : 0)) }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: on ? "checkmark.square.fill" : "square").foregroundStyle(on ? Ink.accent : Ink.outline)
                    Text(c.name).fontWeight(on ? .semibold : .regular).foregroundStyle(Ink.text).multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    Text("\(works.count)").monospacedDigit().foregroundStyle(Ink.muted)
                }
                Hint(c.blurb).multilineTextAlignment(.leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityAddTraits(.isToggle)
        .accessibilityLabel("\(c.name), \(works.count) paintings").accessibilityValue(on ? "On" : "Off")
    }
}
