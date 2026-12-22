import SwiftUI
import WallpaperCore

/// What opens from the menu bar: the current painting, its stars, and the next one.
struct MenuPanel: View {
    let open: (Pane) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let work = model.current { painting(work) } else {
                Text("No painting yet").font(.serif(20)).foregroundStyle(Ink.text)
                Hint("Choose what you’d like to see, then press Start.")
                Button("Choose collections") { open(.collections) }.buttonStyle(PrimaryButton())
            }
            if let problem = model.problem { Text("Note: " + problem).font(.callout).foregroundStyle(Ink.text).padding(8).frame(maxWidth: .infinity, alignment: .leading).background(Ink.panel, in: RoundedRectangle(cornerRadius: 4)) }
            if model.preferences.started {
                HStack {
                    Button("Previous") { model.previous() }.disabled(!model.canGoBack)
                    Button("Next") { model.next() }
                    Spacer()
                    if model.busy { ProgressView().controlSize(.small) }
                    Button(model.preferences.paused ? "Resume" : "Pause") { model.preferences.paused.toggle() }
                }
                Hint(status)
            }
            Rectangle().fill(Ink.rule).frame(height: 1)
            HStack {
                Button("Settings…") { open(.collections) }
                Button("Rate more…") { open(.rate) }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.link).foregroundStyle(Ink.text)
        }
        .padding(16).frame(width: 340).background(Ink.paper).tint(Ink.accent)
    }

    private var status: String {
        guard let next = model.nextChange else { return "Paused. This painting stays until you resume." }
        let day = Calendar.current.isDateInToday(next) ? "" : "tomorrow at "
        return "Next painting \(day.isEmpty ? "at " : day)\(next.formatted(date: .omitted, time: .shortened))"
    }

    @ViewBuilder private func painting(_ work: Artwork) -> some View {
        ArtTile(work: work, ratio: 1.6)
        VStack(alignment: .leading, spacing: 2) {
            Text(work.title).font(.serif(20, italic: true)).foregroundStyle(Ink.text).fixedSize(horizontal: false, vertical: true)
            if !work.artist.isEmpty { Text(work.artist).foregroundStyle(Ink.text) }
            Hint([work.date, work.museum].compactMap { $0 }.joined(separator: " · "))
        }
        HStack {
            Stars(value: model.ratings.stars(work.id), size: 20) { model.rate(work, $0) }
            Spacer()
            Button("Never show again") { model.setHidden(work, true) }.buttonStyle(.link).foregroundStyle(Ink.text)
        }
    }
}
