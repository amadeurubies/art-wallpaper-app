import SwiftUI
import WallpaperCore

struct RatePane: View {
    enum Mode: String, CaseIterable { case single = "One at a time", pairs = "Side by side" }
    @Environment(AppModel.self) private var model
    @Local private var mode = Mode.single
    @Local private var one: Artwork?
    @Local private var pair: (Artwork, Artwork)?
    @Local private var skipped: Set<String> = []

    init(mode: Mode = .single) { _mode = Local(wrappedValue: mode) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PaneTitle(title: "Rate", note: mode == .single
                ? "Give paintings from your collections one to five stars. Favourites come round more often, and one-star paintings stop appearing."
                : "Pick the one you’d rather see. This sorts out paintings you’ve given similar ratings.")
            Picker("Way of rating", selection: $mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
            switch mode { case .single: single; case .pairs: pairs }
        }
        .padding(28).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { if one == nil { drawOne() }; if pair == nil { drawPair() } }
        .onChange(of: model.preferences.collections) { drawOne(); drawPair() }
    }

    private func drawOne() {
        let left = model.rotation.candidates.filter { model.ratings.stars($0.id) == nil && !skipped.contains($0.id) }
        one = left.randomElement()
    }
    private func drawPair() {
        var rng = SystemRandomNumberGenerator()
        // Compare works already rated when there are enough of them: that is where picks add most.
        let rotation = model.rotation, pool = rotation.candidates.filter { !rotation.isUnwelcome($0.id) }, rated = pool.filter { model.ratings.stars($0.id) != nil }
        let ids = (rated.count >= 12 ? rated : pool).map(\.id)
        pair = Scores(model.ratings).nextPair(from: ids, avoiding: model.ratings.comparisons, using: &rng).flatMap { p in
            model.artwork(p.0).flatMap { a in model.artwork(p.1).map { (a, $0) } }
        }
    }

    @ViewBuilder private var single: some View {
        if let work = one {
            FittedArt(work: work)
            HStack(alignment: .center, spacing: 16) {
                caption(work)
                Spacer()
                Stars(value: model.ratings.stars(work.id), size: 26, keys: true) { model.rate(work, $0); drawOne() }
                Button("Skip") { skipped.insert(work.id); drawOne() }.keyboardShortcut(.space, modifiers: [])
            }
            Hint("\(model.ratings.ratedCount) rated so far. Keys: 1 to 5 to rate, space to skip.")
        } else if model.rotation.candidates.isEmpty {
            Text("There’s nothing to rate yet.").font(.serif(20)).foregroundStyle(Ink.text)
            Hint("Turn on a collection first.")
        } else if !skipped.isEmpty {
            Text("You’ve rated or skipped every painting in your collections.").font(.serif(20)).foregroundStyle(Ink.text)
            Button("Go through the skipped ones") { skipped = []; drawOne() }
        } else {
            Text("You’ve rated every painting in your collections.").font(.serif(20)).foregroundStyle(Ink.text)
            Hint("Turn on more collections, or compare paintings side by side to refine the order.")
        }
    }

    @ViewBuilder private var pairs: some View {
        if let (a, b) = pair {
            HStack(spacing: 20) { side(a, wins: 1, key: .leftArrow); side(b, wins: 0, key: .rightArrow) }.frame(maxHeight: .infinity)
            HStack(spacing: 12) {
                Hint("\(model.ratings.comparisons.count) compared so far. Keys: ← or → to pick, ↑ for no preference.")
                Spacer()
                Button("Undo last") { model.undoComparison() }.disabled(model.ratings.comparisons.isEmpty)
                Button("No preference") { model.compare(a, b, result: 0.5); drawPair() }.keyboardShortcut(.upArrow, modifiers: [])
            }
        } else { Hint("Turn on a collection with at least two paintings to compare them.") }
    }

    private func side(_ work: Artwork, wins: Double, key: KeyEquivalent) -> some View {
        Button { if let (a, b) = pair { model.compare(a, b, result: wins); drawPair() } } label: {
            VStack(alignment: .leading, spacing: 8) {
                FittedArt(work: work)
                caption(work)
            }
            .padding(12).background(Ink.panel.opacity(0.6), in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).keyboardShortcut(key, modifiers: []).accessibilityLabel("Prefer \(work.title) by \(work.artist)")
    }

    private func caption(_ work: Artwork) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(work.title).font(.serif(19, italic: true)).foregroundStyle(Ink.text).lineLimit(2).multilineTextAlignment(.leading)
            Text([work.artist, work.date].compactMap { $0 }.joined(separator: ", ")).foregroundStyle(Ink.second).lineLimit(1)
        }
    }
}
