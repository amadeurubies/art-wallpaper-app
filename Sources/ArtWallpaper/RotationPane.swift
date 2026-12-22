import SwiftUI
import WallpaperCore

struct RotationPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Page {
            PaneTitle(title: "Rotation", note: "When the painting changes, and which one comes next.")
            Group2(title: "When it changes") {
                Picker("Change the painting", selection: $model.preferences.intervalMinutes) { ForEach(Preferences.intervals, id: \.self) { Text(Self.name($0)).tag($0) } }.fixedSize()
                Toggle("Pause on the current painting", isOn: $model.preferences.paused)
                Toggle("Hold one painting during quiet hours", isOn: $model.preferences.quietHours)
                if model.preferences.quietHours {
                    HStack(spacing: 16) { time("From", $model.preferences.quietStart); time("until", $model.preferences.quietEnd) }.padding(.leading, 20)
                }
                Toggle("Open Art Wallpaper when I log in", isOn: $model.opensAtLogin)
            }
            Group2(title: "Time of day") {
                Toggle("Match paintings to the time of day", isOn: $model.preferences.matchTimeOfDay)
                Hint("Sunrises at dawn, twilight at dusk, moonlight at night, using the sunrise and sunset where you are.")
                if model.preferences.matchTimeOfDay {
                    Picker("Nearest city", selection: $model.preferences.place) { ForEach(Place.cities.map(\.place).sorted { $0.name < $1.name }, id: \.self) { Text($0.name).tag($0) } }.fixedSize()
                    if let sun = Sun.times(on: Date(), at: model.preferences.place) {
                        Hint("Today the sun rises at \(sun.rise.formatted(date: .omitted, time: .shortened)) and sets at \(sun.set.formatted(date: .omitted, time: .shortened)).")
                    }
                }
            }
            Group2(title: "How ratings steer it") {
                Picker("Show favourites", selection: $model.preferences.ratingInfluence) {
                    Text("As often as the rest").tag(RatingInfluence.off); Text("More often").tag(RatingInfluence.gentle); Text("Much more often").tag(RatingInfluence.strong)
                }.fixedSize()
                Picker("Include", selection: $model.preferences.minimumStars) {
                    Text("Every painting").tag(0); Text("Rated 3 stars or more").tag(3); Text("Rated 4 stars or more").tag(4); Text("Rated 5 stars only").tag(5)
                }.fixedSize()
                Toggle("Leave out paintings I rated one star", isOn: $model.preferences.hideOneStar).disabled(model.preferences.minimumStars > 0)
                let count = model.rotation.pool.count
                Hint(count == 0 ? "Nothing matches yet. Rate some paintings, or include every painting." : "\(count) painting\(count == 1 ? " fits" : "s fit") these settings.")
            }
        }
    }

    static func name(_ minutes: Int) -> String {
        switch minutes { case 1440: "Once a day"; case 60: "Every hour"; case 61...: "Every \(minutes / 60) hours"; default: "Every \(minutes) minutes" }
    }

    private func time(_ title: String, _ minutes: Binding<Int>) -> some View {
        DatePicker(title, selection: Binding {
            Calendar.current.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60, second: 0, of: Date()) ?? Date()
        } set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); minutes.wrappedValue = c.hour! * 60 + c.minute! }, displayedComponents: .hourAndMinute).fixedSize()
    }
}

struct AboutPane: View {
    @Environment(AppModel.self) private var model
    @Local private var used: Int?
    @Local private var message: String?
    @Local private var confirming = false
    @Local private var incoming: Ratings?

    var body: some View {
        @Bindable var model = model
        Page {
            PaneTitle(title: "About", note: "Art Wallpaper \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "(development build)"), by Ami Rubies. Built with AI. Free and open source.")
            Group2(title: "Privacy") {
                Text("Your ratings, settings and pictures stay on this Mac. The app contacts Wikimedia Commons and museums only to download paintings.").foregroundStyle(Ink.text).fixedSize(horizontal: false, vertical: true)
            }
            Group2(title: "Your ratings") {
                HStack {
                    Button("Save a copy…") {
                        let p = NSSavePanel(); p.nameFieldStringValue = "Art Wallpaper ratings.json"
                        if p.runModal() == .OK, let u = p.url { report("Saved.") { try model.exportRatings(to: u) } }
                    }
                    Button("Load a copy…") {
                        let p = NSOpenPanel(); p.allowedContentTypes = [.json]
                        if p.runModal() == .OK, let u = p.url { report("") { incoming = try model.readRatings(from: u) } }
                    }
                    Button("Clear all ratings…") { confirming = true }
                }
                if let message { Hint(message) }
            }
            Group2(title: "Storage") {
                Picker("Keep downloaded paintings up to", selection: $model.preferences.storageLimitMB) { Text("250 MB").tag(250); Text("500 MB").tag(500); Text("1 GB").tag(1000); Text("3 GB").tag(3000) }.fixedSize()
                if let used { Hint("Using \(ByteCountFormatter.string(fromByteCount: Int64(used), countStyle: .file)) now. The oldest downloads go first.") }
            }
            Group2(title: "Paintings and licences") {
                Text("The paintings supplied with the app were chosen because the artist died in 1955 or earlier (or is unknown and long dead), the work was made before 1931, and its source publishes the image as public domain or CC0. To see the source, click a painting in the Gallery.").foregroundStyle(Ink.text).fixedSize(horizontal: false, vertical: true)
                Link("Project page on GitHub", destination: URL(string: "https://github.com/amadeurubies/art-wallpaper-app")!).foregroundStyle(Ink.text).underline()
            }
        }
        .task { used = await model.store.bytesUsed() }
        .confirmationDialog("Clear every star, comparison and “never show” choice?", isPresented: $confirming) { Button("Clear all ratings", role: .destructive) { replace(with: Ratings(), "Cleared.") } } message: { Text(Self.keeps) }
        .confirmationDialog("Replace your ratings with this copy?", isPresented: Binding { incoming != nil } set: { if !$0 { incoming = nil } }, presenting: incoming) { new in
            Button("Replace my ratings") { replace(with: new, "Loaded.") }
        } message: { new in Text("The copy has \(new.works.count) rated or hidden paintings and \(new.comparisons.count) comparisons. You have \(model.ratings.works.count) and \(model.ratings.comparisons.count) now. \(Self.keeps)") }
    }

    private static let keeps = "The ratings you have now will be kept in a dated file, so you can load them again."
    private func replace(with new: Ratings, _ done: String) {
        do {
            let kept = try model.replaceRatings(with: new)
            message = done + (kept.map { " Your earlier ratings are in \(($0.path as NSString).abbreviatingWithTildeInPath)." } ?? "")
        } catch { message = "Nothing was changed, because your present ratings couldn’t be saved first: \(error.localizedDescription)" }
    }

    private func report(_ success: String, _ action: () throws -> Void) { do { try action(); message = success.isEmpty ? nil : success } catch { message = "Error: \(error.localizedDescription)" } }
}
