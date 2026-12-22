import AppKit
import Observation
import ServiceManagement
import WallpaperCore

/// The app's state and the clock that drives it. Views read it and call its methods; everything is saved as it changes.
@MainActor @Observable final class AppModel {
    struct Saved: Codable { var history: [Rotation.Shown] = []; var next: Date?; var upcoming: String? }

    let catalogue: Catalogue
    let store: ImageStore
    let desktop: Desktop

    var preferences: Preferences { didSet { if preferences != oldValue { save(preferences, "preferences"); preferencesChanged(from: oldValue) } } }
    private(set) var ratings: Ratings { didSet { if ratings != oldValue { save(ratings, "ratings"); poolChanged() } } }
    private(set) var own: [Artwork] { didSet { save(own, "own-pictures"); poolChanged() } }
    private(set) var saved: Saved { didSet { save(saved, "history") } }
    private(set) var current: Artwork?
    /// Something the person should know. Files come first and stay until dealt with, so that a success on the desktop doesn't hide them.
    var problem: String? { unsaved.min { $0.key < $1.key }?.value ?? notice ?? trouble }
    var canDismiss: Bool { unsaved.isEmpty && notice != nil }
    func dismiss() { notice = nil }
    private var unsaved: [String: String] = [:]   // by file name; tried again at every tick
    private var notice: String?                   // stays until dismissed
    private var trouble: String?                  // with the desktop; the next success clears it
    private var locked: Set<String> = []          // files that couldn't be read or moved aside, so must never be overwritten
    /// The painting on its way to the desktop. Whoever replaces or drops it cancels its task, so a task that isn't cancelled still owns it.
    private var request: Request?
    private var unwanted = false      // `current` has been removed or hidden, so it must not be drawn again
    private var redrawAfter = false   // something changed meanwhile, so redraw once the request is over
    private var preparation: (id: String, task: Task<Void, Never>)?
    var busy: Bool { request != nil }

    private var timer: Timer?
    private var restyle: Task<Void, Never>?
    private var foundNothing = false
    private var observers: [NSObjectProtocol] = []
    private let home: URL

    /// Tests pass their own folder and network configuration; the app uses the environment, then the usual places.
    init(home chosen: URL? = nil, dryRun: Bool? = nil, config: URLSessionConfiguration = .ephemeral) throws {
        let environment = ProcessInfo.processInfo.environment
        // Set ART_WALLPAPER_DRY_RUN=1 to try the app without touching the desktop.
        desktop = Desktop(dryRun ?? (environment["ART_WALLPAPER_DRY_RUN"] == "1") ? PretendDesktop() : RealDesktop())
        home = chosen ?? environment["ART_WALLPAPER_HOME"].map { URL(fileURLWithPath: $0) } ?? URL.applicationSupportDirectory.appendingPathComponent("Art Wallpaper")
        catalogue = try Catalogue.load(from: BundledFiles.catalogue)
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        store = try ImageStore(home: home, userAgent: "ArtWallpaper/\(version) (+https://github.com/amadeurubies/art-wallpaper-app)", config: config)
        let home = home; var messages: [String] = [], unreadable: Set<String> = []
        func load<T: Decodable>(_ name: String, _ empty: T) -> T {
            let file = home.appendingPathComponent(name + ".json")
            guard FileManager.default.fileExists(atPath: file.path) else { return empty }
            if let data = try? Data(contentsOf: file), let value = try? JSONDecoder().decode(T.self, from: data) { return value }
            // Never overwrite a file we can't read: it may hold someone's ratings.
            let aside = home.appendingPathComponent("\(name)-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            if (try? FileManager.default.moveItem(at: file, to: aside)) == nil { unreadable.insert(name) }
            messages.append("Couldn’t read your \(Self.contents[name]!). The file is kept at \(((unreadable.contains(name) ? file : aside).path as NSString).abbreviatingWithTildeInPath).")
            return empty
        }
        preferences = load("preferences", Preferences()); ratings = load("ratings", Ratings())
        own = load("own-pictures", []); saved = load("history", Saved())
        current = saved.history.last.flatMap { artwork($0.id) }
        unwanted = current.map { ratings.isHidden($0.id) } ?? false
        locked = unreadable; notice = messages.isEmpty ? nil : messages.joined(separator: " ")
    }

    private static let contents = ["preferences": "settings", "ratings": "ratings", "own-pictures": "list of your own pictures", "history": "list of paintings shown"]

    private func write<T: Encodable>(_ value: T, _ name: String) throws {
        if locked.contains(name) { throw CocoaError(.fileWriteNoPermission) }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: home.appendingPathComponent(name + ".json"), options: .atomic)
    }
    private func save<T: Encodable>(_ value: T, _ name: String) {
        do { try write(value, name); if unsaved[name] != nil { unsaved[name] = nil } }
        catch { unsaved[name] = "Couldn’t save your \(Self.contents[name]!): \(error.localizedDescription)" }
    }
    private func saveAgain() {
        for name in unsaved.keys {
            switch name { case "preferences": save(preferences, name); case "ratings": save(ratings, name); case "own-pictures": save(own, name); default: save(saved, name) }
        }
    }

    // MARK: Works

    var works: [Artwork] { catalogue.works + own }
    var collections: [ArtCollection] { own.isEmpty ? catalogue.collections : catalogue.collections + [Catalogue.ownCollection] }
    func artwork(_ id: String) -> Artwork? { works.first { $0.id == id } }
    var rotation: Rotation { Rotation(works: works, preferences: preferences, ratings: ratings) }
    func thumbnail(_ work: Artwork) -> URL { work.image.isFileURL ? work.image : BundledFiles.thumbnail(work.id) }

    func addPictures(_ files: [URL]) {
        Task {
            var failed: [String] = []
            for f in files { do { own.append(try await store.addOwn(f)) } catch { failed.append(f.lastPathComponent) } }
            // Only for pictures just added: someone who turned the collection off may not want the older ones back.
            if failed.count < files.count { preferences.collections.insert(Catalogue.ownCollection.id) }
            if !failed.isEmpty { notice = "Couldn’t read " + failed.joined(separator: ", ") }
        }
    }
    func updateOwn(_ work: Artwork) {
        guard let i = own.firstIndex(where: { $0.id == work.id }) else { return }
        own[i] = work
        if current?.id == work.id { current = work }
        if current?.id == work.id || request?.work.id == work.id { reapplySoon() }
    }
    /// Forgets a person's picture completely.
    func removeOwn(_ work: Artwork) {
        own.removeAll { $0.id == work.id }
        ratings.works[work.id] = nil; ratings.comparisons.removeAll { $0.left == work.id || $0.right == work.id }
        saved.history.removeAll { $0.id == work.id }
        if own.isEmpty { preferences.collections.remove(Catalogue.ownCollection.id) }
        let shown = current?.id == work.id
        withdraw(work.id)
        if shown, current?.id == work.id { current = nil }
        // Its wallpapers go once another has taken their place: until then, their address shows that the desktop is ours to change.
        let replacement = request?.task
        Task { await store.removeOwn(work); await replacement?.value; await store.removeWallpapers(ofOwnExcept: Set(own.map(\.id))) }
    }

    // MARK: Rating

    func rate(_ work: Artwork, _ stars: Int?) { ratings.setStars(ratings.stars(work.id) == stars ? nil : stars, for: work.id) }
    func setHidden(_ work: Artwork, _ hidden: Bool) {
        ratings.setHidden(hidden, for: work.id)
        if hidden { withdraw(work.id) } else if current?.id == work.id { unwanted = false }
    }
    func compare(_ left: Artwork, _ right: Artwork, result: Double) { ratings.comparisons.append(Comparison(left: left.id, right: right.id, result: result)) }
    func undoComparison() { _ = ratings.comparisons.popLast() }
    func exportRatings(to file: URL) throws { let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; try e.encode(ratings).write(to: file) }
    func readRatings(from file: URL) throws -> Ratings { try JSONDecoder().decode(Ratings.self, from: Data(contentsOf: file)) }
    /// Swaps in other ratings, or none. The ones being replaced are kept in a dated file, whose address is returned.
    @discardableResult func replaceRatings(with new: Ratings) throws -> URL? {
        var kept: URL?
        if ratings != Ratings() {
            let folder = home.appendingPathComponent("Earlier ratings"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let stamp = Date().formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)", timeZone: .current, calendar: .init(identifier: .gregorian)))
            var file = folder.appendingPathComponent("Ratings \(stamp).json"), n = 2
            while FileManager.default.fileExists(atPath: file.path) { file = folder.appendingPathComponent("Ratings \(stamp) (\(n)).json"); n += 1 }
            try exportRatings(to: file); kept = file
        }
        try write(new, "ratings")   // first, so that a full disk is reported and changes nothing
        ratings = new
        for w in [request?.work, current].compactMap({ $0 }) where new.isHidden(w.id) { withdraw(w.id) }
        return kept
    }

    // MARK: Showing paintings

    /// Why a painting is being shown, which decides how it gives way to other events.
    enum Cause {
        case person        // always carried out
        case timer         // dropped if they pause meanwhile
        case replacement   // the last one was removed or hidden. While paused, it touches only screens still showing our wallpaper
        case redraw        // the same painting again, by the same rule as a replacement
    }
    /// What a change does to the list of paintings shown, once it has succeeded.
    private enum Record { case add, keep, back(to: Rotation.Shown) }
    /// `drawn`: the rotation picked it, rather than a person.
    private struct Request { let work: Artwork, cause: Cause, drawn: Bool, task: Task<Void, Never> }

    var nextChange: Date? { preferences.started && !preferences.paused ? saved.next : nil }

    func start() {
        let workspace = NSWorkspace.shared.notificationCenter, centre = NotificationCenter.default
        let changed: @Sendable (Notification) -> Void = { [weak self] _ in Task { @MainActor in self?.schedule(at: Date(timeIntervalSinceNow: 1.5)) } }
        for n in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            observers.append(workspace.addObserver(forName: n, object: nil, queue: .main, using: changed))
        }
        for n in [NSApplication.didChangeScreenParametersNotification, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            observers.append(centre.addObserver(forName: n, object: nil, queue: .main, using: changed))
        }
        limitStorage()
        let mine = Set(own.map(\.id)); Task { await store.removeWallpapers(ofOwnExcept: mine) }   // in case the app quit while removing a picture
        tick()
    }

    /// The painting on the desktop, the one on its way and the one lined up are kept whatever the limit.
    private func limitStorage() {
        let bytes = preferences.storageLimitMB * 1_000_000, keep = Set([current?.id, request?.work.id, saved.upcoming].compactMap { $0 })
        Task { await store.setLimit(bytes, keeping: keep) }
    }

    /// The first run ends here: until then the desktop is left alone.
    func begin() { preferences.started = true; preferences.paused = false; next() }

    private func schedule(at date: Date) {
        timer?.invalidate()
        guard preferences.started else { return }
        timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in Task { @MainActor in self?.tick() } }
        timer!.tolerance = 1
        RunLoop.main.add(timer!, forMode: .common)
    }

    func tick() {
        saveAgain()
        // While paused, leave the desktop alone: the person may have picked another wallpaper in System Settings.
        guard preferences.started, !preferences.paused else { return }
        // Never cut short a painting on its way. When it is over, `settle` comes back here if need be.
        if let request, request.cause != .redraw { redrawAfter = true; return }
        let due = saved.next.map { $0 <= Date() } ?? true
        // A date far ahead means the clock or the interval changed since it was set.
        let stale = saved.next.map { $0.timeIntervalSinceNow > Double(preferences.intervalMinutes) * 60 + 86400 } ?? false
        if due || stale || current == nil || unwanted { advance(by: .timer) } else { redraw(); schedule(at: saved.next!) }
    }

    func next() { advance(by: .person) }

    func previous() { if let entry = earlier { show(artwork(entry.id)!, .back(to: entry), by: .person) } }
    var canGoBack: Bool { earlier != nil && (request == nil || request?.cause == .redraw) }
    /// The last painting shown before this one, skipping anything since removed, hidden or given one star.
    private var earlier: Rotation.Shown? {
        let rotation = rotation
        return saved.history.last { $0.id != current?.id && artwork($0.id) != nil && !rotation.isUnwelcome($0.id) }
    }

    private func advance(by cause: Cause) {
        let now = Date(); var rng = SystemRandomNumberGenerator()
        let rotation = rotation
        // The one lined up may have been meant for another time of day, if the Mac has been asleep.
        let ready = saved.upcoming.flatMap { $0 != current?.id && rotation.allows($0, at: now) ? artwork($0) : nil }
        guard let pick = ready ?? rotation.next(at: now, after: saved.history, using: &rng) else {
            trouble = "Nothing to show. Choose a collection, or relax the star filter."; foundNothing = true
            if !preferences.paused { saved.next = Rotation.nextChange(after: now, preferences: preferences); schedule(at: saved.next!) }
            return
        }
        foundNothing = false; saved.upcoming = nil
        show(pick, .add, by: cause, drawn: true)
    }

    /// The painting lined up, or drawn and on its way, may no longer fit. If the rotation had run dry, start it again as soon as there is something to show.
    private func poolChanged() {
        saved.upcoming = nil
        if let r = request, r.drawn, !rotation.pool.contains(where: { $0.id == r.work.id }) { drop(); advance(by: r.cause) }
        if foundNothing, preferences.started, !preferences.paused, !rotation.pool.isEmpty { advance(by: .timer) }
    }

    /// A painting was removed or hidden. If it is on the desktop, or on its way there, another takes its place.
    private func withdraw(_ id: String) {
        let coming = request?.work.id == id, shown = current?.id == id
        guard preferences.started, coming || shown else { return }
        if shown { unwanted = true }
        if coming { drop() } else if request?.cause == .person || request?.cause == .replacement { return }   // that will take its place
        // While paused, the painting before it stays; it only needs putting back on any screen the other had reached.
        if !shown, preferences.paused { redraw() } else { advance(by: .replacement) }
        if shown, request == nil { trouble = "There’s nothing else to show, so your desktop may still show the last picture. Choose a collection to replace it." }
    }

    private func drop() { request?.task.cancel(); request = nil; redrawAfter = false }

    /// Shows a work now. The rotation carries on from it at the next change.
    func show(_ work: Artwork, by cause: Cause = .person) { show(work, .add, by: cause) }

    private func show(_ work: Artwork, _ record: Record, by cause: Cause, drawn: Bool = false, isSpare: Bool = false) {
        if !preferences.started { preferences.started = true }   // choosing a painting counts as starting
        drop()
        if cause != .redraw, preparation?.id != work.id { stopPreparing() }
        request = Request(work: work, cause: cause, drawn: drawn, task: Task {
            do { try await apply(work, by: cause) } catch {
                if !Task.isCancelled { failed(work, error, record, by: cause, isSpare: isSpare) }
                return
            }
            if !Task.isCancelled { succeeded(work, record, isSpare: isSpare) }
        })
        limitStorage()
    }

    private func succeeded(_ work: Artwork, _ record: Record, isSpare: Bool) {
        request = nil; unwanted = false; current = artwork(work.id) ?? work   // its label may have been edited meanwhile
        if !foundNothing, !isSpare { trouble = nil }
        var s = saved
        switch record {
        case .add:
            s.history.append(.init(id: work.id, at: Date())); if s.history.count > 5000 { s.history.removeFirst(1000) }
            s.next = Rotation.nextChange(after: Date(), preferences: preferences)
        case .back(let entry): if let i = s.history.lastIndex(of: entry) { s.history.removeSubrange((i + 1)...) }
        case .keep: break
        }
        if s.next == nil { s.next = Rotation.nextChange(after: Date(), preferences: preferences) }
        saved = s
        if !preferences.paused { schedule(at: saved.next!) }
        limitStorage()
        if !settle() { prepareNext() }
    }

    private func failed(_ work: Artwork, _ error: Error, _ record: Record, by cause: Cause, isSpare: Bool) {
        log("Couldn’t show \(work.id): \(error)")
        request = nil
        let again = Date(timeIntervalSinceNow: 300)
        trouble = "Couldn’t show “\(work.title)”. " + (preferences.paused ? "Check your internet connection, or choose another painting." : "Trying again in five minutes.")
        switch record {
        case .add:
            saved.upcoming = nil
            // Offline: carry on with paintings already downloaded.
            if !isSpare, let spare = rotation.pool.filter({ store.hasOriginal($0) && $0.id != current?.id && $0.id != work.id }).randomElement() {
                trouble = "Couldn’t download “\(work.title)”, so here is one you already have."
                show(spare, .add, by: cause, drawn: true, isSpare: true); return
            }
            if !preferences.paused { saved.next = again; schedule(at: again) }
        case .keep: if !preferences.paused { schedule(at: min(saved.next ?? again, again)) }
        case .back: trouble = "Couldn’t go back to “\(work.title)”. Check your internet connection, then try again."
        }
        settle()
    }

    /// Carries out whatever had to wait for the last request to be over.
    @discardableResult private func settle() -> Bool {
        guard redrawAfter else { return false }
        redrawAfter = false
        if preferences.paused { redraw() } else { tick() }
        return true
    }

    /// Draws the present painting again, for a new style, screen or Space.
    private func redraw() {
        if let request, request.cause != .redraw { redrawAfter = true; return }
        if let current, !unwanted { show(current, .keep, by: .redraw) }
    }

    private func apply(_ work: Artwork, by cause: Cause) async throws {
        for screen in NSScreen.screens {
            // While paused, only a person's own choice may cover a wallpaper they chose elsewhere. Checked again after any download.
            func isTheirs() -> Bool {
                guard preferences.paused, cause != .person else { return false }
                return desktop.picture(on: screen)?.deletingLastPathComponent().path != store.wallpapers.standardizedFileURL.path
            }
            if isTheirs() { continue }
            let file = try await store.wallpaper(work, screen: ScreenSpec(screen, style: preferences.style), style: preferences.style)
            try Task.checkCancellation()
            guard !isTheirs(), NSScreen.screens.contains(where: { $0.id == screen.id }), desktop.picture(on: screen) != file.standardizedFileURL else { continue }
            try desktop.show(file, on: screen)
            log("\(desktop.system is PretendDesktop ? "Would show" : "Showing") \(work.id) on \(screen.localizedName): \(file.path)")
        }
    }

    /// Chooses and downloads the next painting early, so that the change itself is instant.
    private func prepareNext() {
        guard !preferences.paused, let at = saved.next else { return }
        var rng = SystemRandomNumberGenerator()
        let ready = saved.upcoming.flatMap { $0 != current?.id && rotation.allows($0, at: at) ? artwork($0) : nil }
        guard let pick = ready ?? rotation.next(at: at, after: saved.history, using: &rng) else { return }
        if saved.upcoming != pick.id { saved.upcoming = pick.id }
        if preparation?.id == pick.id { return }
        stopPreparing(); limitStorage()
        preparation = (pick.id, Task {
            for screen in NSScreen.screens where !Task.isCancelled { _ = try? await store.wallpaper(pick, screen: ScreenSpec(screen, style: preferences.style), style: preferences.style) }
            if !Task.isCancelled { preparation = nil }
        })
    }
    private func stopPreparing() { preparation?.task.cancel(); preparation = nil }

    private func preferencesChanged(from old: Preferences) {
        let p = preferences
        if p.storageLimitMB != old.storageLimitMB { limitStorage() }
        guard p.started, old.started else { return }
        if p.style != old.style { reapplySoon() }
        if p.collections != old.collections || p.minimumStars != old.minimumStars || p.matchTimeOfDay != old.matchTimeOfDay || p.place != old.place || p.ratingInfluence != old.ratingInfluence || p.hideOneStar != old.hideOneStar { poolChanged() }
        if p.intervalMinutes != old.intervalMinutes || p.quietHours != old.quietHours || p.quietStart != old.quietStart || p.quietEnd != old.quietEnd || p.paused != old.paused {
            saved.next = Rotation.nextChange(after: Date(), preferences: p)
            if p.paused {
                timer?.invalidate(); stopPreparing()
                if request?.cause == .timer { let owed = redrawAfter; drop(); if owed { redraw() } }
            } else {
                schedule(at: saved.next!); poolChanged()
                if old.paused { redraw() }   // they may have chosen another wallpaper meanwhile, or plugged in a screen
            }
        }
    }

    /// Waits for a slider to settle before redrawing the desktop.
    private func reapplySoon() {
        restyle?.cancel()
        restyle = Task { try? await Task.sleep(for: .milliseconds(600)); if !Task.isCancelled { redraw() } }
    }

    func log(_ message: String) { FileHandle.standardError.write(Data("\(Date().formatted(.iso8601))  \(message)\n".utf8)) }

    // MARK: Open at login

    var opensAtLogin: Bool {
        get { access(keyPath: \.opensAtLogin); return SMAppService.mainApp.status == .enabled }
        set {
            withMutation(keyPath: \.opensAtLogin) {
                do { if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                catch { notice = "Couldn’t change the login setting: \(error.localizedDescription)" }
            }
        }
    }
}

extension ScreenSpec {
    /// Pixel size, with the strips the menu bar and Dock cover so the label can stay clear of them.
    @MainActor init(_ screen: NSScreen, style: Style) {
        let k = screen.backingScaleFactor, f = screen.frame, v = screen.visibleFrame
        self.init(width: Int((f.width * k).rounded()), height: Int((f.height * k).rounded()),
                  top: (f.maxY - v.maxY) * k, left: (v.minX - f.minX) * k, bottom: (v.minY - f.minY) * k, right: (f.maxX - v.maxX) * k)
    }
}
