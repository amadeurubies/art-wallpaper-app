import SwiftUI
import WallpaperCore

struct GalleryPane: View {
    enum Filter: String, CaseIterable { case rotation = "In your rotation", all = "Every painting", rated = "Rated", unrated = "Not yet rated", hidden = "Never shown" }

    @Environment(AppModel.self) private var model
    @Local private var search = ""
    @Local private var filter = Filter.rotation
    @Local private var chosen: Artwork?

    private var shown: [Artwork] {
        let base: [Artwork] = switch filter {
        case .rotation: model.rotation.pool
        case .all: model.works
        case .rated: model.works.filter { model.ratings.stars($0.id) != nil }.sorted { (model.ratings.stars($0.id)!, $1.title) > (model.ratings.stars($1.id)!, $0.title) }
        case .unrated: model.works.filter { model.ratings.stars($0.id) == nil && !model.ratings.isHidden($0.id) }
        case .hidden: model.works.filter { model.ratings.isHidden($0.id) }
        }
        let words = search.split(separator: " ")
        return words.isEmpty ? base : base.filter { w in
            let text = [w.title, w.originalTitle, w.artist, w.museum, w.date].compactMap { $0 }.joined(separator: " ")
            return words.allSatisfy { text.localizedStandardContains($0) }
        }
    }

    var body: some View {
        let works = shown
        Page {
            PaneTitle(title: "Gallery", note: "Rate paintings, or click one to read its label and show it now.")
            HStack(spacing: 12) {
                TextField("Search by title, artist or museum", text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 300)
                Picker("Show", selection: $filter) { ForEach(Filter.allCases, id: \.self) { Text($0.rawValue) } }.fixedSize()
                Spacer()
                Text("\(works.count) painting\(works.count == 1 ? "" : "s")").monospacedDigit().foregroundStyle(Ink.muted)
            }
            if works.isEmpty { Hint("Nothing matches. Try another search or filter.") }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 16, alignment: .top)], alignment: .leading, spacing: 24) {
                ForEach(works) { work in
                    VStack(alignment: .leading, spacing: 4) {
                        Button { chosen = work } label: { ArtTile(work: work) }.buttonStyle(.plain)
                        Text(work.title).font(.serif(16, italic: true)).foregroundStyle(Ink.text).lineLimit(1)
                        Text(work.artist).font(.callout).foregroundStyle(Ink.muted).lineLimit(1)
                        Stars(value: model.ratings.stars(work.id), size: 14) { model.rate(work, $0) }
                    }
                }
            }
        }
        .sheet(item: $chosen) { WorkSheet(work: $0) { chosen = nil } }
    }
}

struct WorkSheet: View {
    @Local private var work: Artwork
    let close: () -> Void
    @Environment(AppModel.self) private var model
    init(work: Artwork, close: @escaping () -> Void) { _work = Local(wrappedValue: work); self.close = close }

    var body: some View {
        let mine = work.image.isFileURL
        VStack(alignment: .leading, spacing: 16) {
            ArtImage(work: work, large: true).aspectRatio(work.aspect, contentMode: .fit).frame(maxWidth: 640, maxHeight: 400).frame(maxWidth: .infinity)
            if mine {
                Form {
                    TextField("Title", text: $work.title); TextField("Artist", text: $work.artist)
                    TextField("Date (optional)", text: Binding { work.date ?? "" } set: { work.date = $0.isEmpty ? nil : $0 })
                }
                .onChange(of: work) { model.updateOwn(work) }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(work.title).font(.serif(24, italic: true)).foregroundStyle(Ink.text)
                    if let o = work.originalTitle { Text(o).font(.serif(17, italic: true)).foregroundStyle(Ink.second) }
                    Text([work.artist, work.life].compactMap { $0 }.joined(separator: ", ")).foregroundStyle(Ink.text)
                    Hint([work.date, work.medium, work.museum].compactMap { $0 }.joined(separator: " · "))
                    if let s = work.source { Link("Image source and licence (\(work.licence ?? "public domain"))", destination: s).font(.callout).foregroundStyle(Ink.text).underline().padding(.top, 4) }
                }
            }
            HStack(spacing: 12) {
                Stars(value: model.ratings.stars(work.id), size: 20, keys: !mine) { model.rate(work, $0) }
                Spacer()
                if mine { Button("Remove") { model.removeOwn(work); close() } }
                Button(model.ratings.isHidden(work.id) ? "Allow again" : "Never show") { model.setHidden(work, !model.ratings.isHidden(work.id)) }
                Button("Done", action: close).keyboardShortcut(.cancelAction)
                Button("Show now") { model.show(work); close() }.buttonStyle(PrimaryButton()).help("Put this painting on your desktop and start the rotation from here")
            }
        }
        .padding(24).frame(width: 690).background(Ink.paper).tint(Ink.accent)
    }
}
