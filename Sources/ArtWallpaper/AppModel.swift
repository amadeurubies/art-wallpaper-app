import AppKit
import Observation
import ServiceManagement
import WallpaperCore

/// The app's state and the clock that drives it. Views read it and call its methods; everything is saved as it changes.
@MainActor @Observable final class AppModel {
    struct Saved: Codable { var history: [Rotation.Shown] = []; var next: Date?; var upcoming: String? }

    let catalogue: Catalogue
    let store: ImageStore
    /// Set ART_WALLPAPER_DRY_RUN=1 to try the app without touching the desktop.
    let dryRun: Bool

    var preferences: Preferences { didSet { if preferences != oldValue { save(preferences, "preferences"); preferencesChanged(from: oldValue) } } }
    private(set) var ratings: Ratings { didSet { if ratings != oldValue { save(ratings, "ratings"); poolChanged() } } }
    private(set) var own: [Artwork] { didSet { save(own, "own-pictures"); poolChanged() } }
    private(set) var saved: Saved { didSet { save(saved, "history") } }
    private(set) var current: Artwork?
    private(set) var busy = false
    private(set) var problem: String?

    private var timer: Timer?
    private var restyle: Task<Void, Never>?
    private var work: Task<Void, Never>?
    private var cause: Cause?   // why the painting now being fetched was asked for
    private var turn = 0
    private var foundNothing = false
    private var observers: [NSObjectProtocol] = []
    private let home: URL

    /// Tests pass their own folder and network configuration; the app uses the environment, then the usual places.
    init(home chosen: URL? = nil, dryRun: Bool? = nil, config: URLSessionConfiguration = .ephemeral) throws {
        let environment = ProcessInfo.processInfo.environment
        self.dryRun = dryRun ?? (environment["ART_WALLPAPER_DRY_RUN"] == "1")
        home = chosen ?? environment["ART_WALLPAPER_HOME"].map { URL(fileURLWithPath: $0) } ?? URL.applicationSupportDirectory.appendingPathComponent("Art Wallpaper")
        catalogue = try Catalogue.load(from: BundledFiles.catalogue)
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        store = try ImageStore(home: home, userAgent: "ArtWallpaper/\(version) (+https://github.com/amadeurubies/art-wallpaper-app)", config: config)
        let home = home
        func load<T: Decodable>(_ name: String, _ empty: T) -> T {
            let file = home.appendingPathComponent(name + ".json")
            guard let data = try? Data(contentsOf: file) else { return empty }
            if let value = try? JSONDecoder().decode(T.self, from: data) { return value }
            // Never overwrite a file we can't read: it may hold someone's ratings.
            try? FileManager.default.moveItem(at: file, to: home.appendingPathComponent("\(name)-unreadable-\(Int(Date().timeIntervalSince1970)).json"))
            return empty
        }
        preferences = load("preferences", Preferences()); ratings = load("ratings", Ratings())
        own = load("own-pictures", []); saved = load("history", Saved())
        current = saved.history.last.flatMap { artwork($0.id) }
    }

    private func save<T: Encodable>(_ value: T, _ name: String) {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do { try encoder.encode(value).write(to: home.appendingPathComponent(name + ".json"), options: .atomic) }
        catch { problem = "Couldn’t save your settings: \(error.localizedDescription)" }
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
            if own.count > 0 { preferences.collections.insert(Catalogue.ownCollection.id) }
            if !failed.isEmpty { problem = "Couldn’t read " + failed.joined(separator: ", ") }
        }
    }
    func updateOwn(_ work: Artwork) { if let i = own.firstIndex(where: { $0.id == work.id }) { own[i] = work; if current?.id == work.id { current = work; reapplySoon() } } }
    /// Forgets a person's picture completely. If it is on the desktop, another painting takes its place, even while paused.
    func removeOwn(_ work: Artwork) {
        own.removeAll { $0.id == work.id }
        ratings.works[work.id] = nil; ratings.comparisons.removeAll { $0.left == work.id || $0.right == work.id }
        saved.history.removeAll { $0.id == work.id }
        if own.isEmpty { preferences.collections.remove(Catalogue.ownCollection.id) }
        if current?.id == work.id {
            current = nil
            if preferences.started { advance(by: .person); if foundNothing { problem = "Your desktop may still show the picture you removed. Choose a collection to replace it." } }
        }
        Task { await store.removeOwn(work) }
    }

    // MARK: Rating

    func rate(_ work: Artwork, _ stars: Int?) { ratings.setStars(ratings.stars(work.id) == stars ? nil : stars, for: work.id) }
    func setHidden(_ work: Artwork, _ hidden: Bool) { ratings.setHidden(hidden, for: work.id); if hidden, work.id == current?.id { next() } }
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
        ratings = new
        return kept
    }

    // MARK: Showing paintings

    /// A person's choice is always carried out. The timer's is dropped if they pause meanwhile. A restyle only redraws what is there.
    enum Cause { case person, timer, restyle }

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
        tick()
    }

    private func limitStorage() {
        let bytes = preferences.storageLimitMB * 1_000_000, keep = Set([current?.id].compactMap { $0 })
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
        guard preferences.started else { return }
        let due = saved.next.map { $0 <= Date() } ?? true
        // A date far ahead means the clock or the interval changed since it was set.
        let stale = saved.next.map { $0.timeIntervalSinceNow > Double(preferences.intervalMinutes) * 60 + 86400 } ?? false
        // While paused, leave the desktop alone: the person may have picked another wallpaper in System Settings.
        if preferences.paused { return }
        if due || stale || current == nil { advance(by: .timer) }
        else if let c = current { show(c, record: false, by: .timer); schedule(at: saved.next!) }
    }

    func next() { advance(by: .person) }

    func previous() {
        guard !busy else { return }
        // Skip anything since removed or hidden.
        guard let i = saved.history.dropLast().lastIndex(where: { artwork($0.id) != nil && !ratings.isHidden($0.id) }) else { return }
        saved.history.removeSubrange((i + 1)...)
        show(artwork(saved.history[i].id)!, record: false)
    }
    var canGoBack: Bool { saved.history.dropLast().contains { artwork($0.id) != nil && !ratings.isHidden($0.id) } }

    private func advance(by cause: Cause) {
        let now = Date(); var rng = SystemRandomNumberGenerator()
        let rotation = rotation, allowed = Set(rotation.pool.map(\.id))
        let ready = saved.upcoming.flatMap { allowed.contains($0) && $0 != current?.id ? artwork($0) : nil }
        guard let pick = ready ?? rotation.next(at: now, after: saved.history, using: &rng) else {
            problem = "Nothing to show. Choose a collection, or relax the star filter."; foundNothing = true
            if !preferences.paused { saved.next = Rotation.nextChange(after: now, preferences: preferences); schedule(at: saved.next!) }
            return
        }
        foundNothing = false; saved.upcoming = nil
        show(pick, by: cause)
    }

    /// The painting lined up may no longer fit. If the rotation had run dry, start it again as soon as there is something to show.
    private func poolChanged() {
        saved.upcoming = nil
        if foundNothing, preferences.started, !preferences.paused, !rotation.pool.isEmpty { advance(by: .timer) }
    }

    /// Shows a work now. The rotation carries on from it at the next change.
    func show(_ work: Artwork, record: Bool = true, by cause: Cause = .person, isSpare: Bool = false) {
        if !preferences.started { preferences.started = true }   // choosing a painting counts as starting
        self.work?.cancel(); busy = true; self.cause = cause; turn += 1
        let mine = turn
        self.work = Task {
            defer { if mine == turn { busy = false; self.cause = nil } }
            do {
                try await apply(work, onlyOverOurs: cause == .restyle && preferences.paused)
                if Task.isCancelled { return }
                problem = nil; current = work
                if record {
                    saved.history.append(.init(id: work.id, at: Date())); if saved.history.count > 5000 { saved.history.removeFirst(1000) }
                    saved.next = Rotation.nextChange(after: Date(), preferences: preferences)
                }
                if !preferences.paused { schedule(at: saved.next ?? Rotation.nextChange(after: Date(), preferences: preferences)) }
                if record { limitStorage(); await prepareNext() }
            } catch is CancellationError {} catch let e as URLError where e.code == .cancelled {} catch { failed(work, error, by: cause, trySpare: record && !isSpare) }
        }
    }

    private func failed(_ work: Artwork, _ error: Error, by cause: Cause, trySpare: Bool) {
        log("Couldn’t show \(work.id): \(error)")
        // Offline: carry on with paintings already downloaded, and look again in a few minutes.
        let onDisk = rotation.pool.filter { store.hasOriginal($0) && $0.id != current?.id && $0.id != work.id }
        problem = "Couldn’t show “\(work.title)”. Trying again in five minutes."
        saved.upcoming = nil
        if trySpare, let spare = onDisk.randomElement() { show(spare, by: cause, isSpare: true); return }
        if !preferences.paused { saved.next = Date(timeIntervalSinceNow: 300); schedule(at: saved.next!) }
    }

    /// `onlyOverOurs` leaves alone any screen where the person has since chosen a wallpaper of their own.
    private func apply(_ work: Artwork, onlyOverOurs: Bool) async throws {
        for screen in NSScreen.screens {
            if onlyOverOurs, !dryRun, NSWorkspace.shared.desktopImageURL(for: screen)?.standardizedFileURL.deletingLastPathComponent() != store.wallpapers.standardizedFileURL { continue }
            let file = try await store.wallpaper(work, screen: ScreenSpec(screen, style: preferences.style), style: preferences.style)
            try Task.checkCancellation()
            if dryRun { log("Would show \(work.id) on \(screen.localizedName): \(file.path)"); continue }
            if NSWorkspace.shared.desktopImageURL(for: screen)?.standardizedFileURL != file.standardizedFileURL {
                try NSWorkspace.shared.setDesktopImageURL(file, for: screen, options: [
                    .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue, .allowClipping: true, .fillColor: NSColor.black])
                log("Showing \(work.id) on \(screen.localizedName)")
            }
        }
    }

    /// Chooses and downloads the next painting early, so that the change itself is instant.
    private func prepareNext() async {
        guard !preferences.paused, let at = saved.next else { return }
        var rng = SystemRandomNumberGenerator()
        guard let pick = rotation.next(at: at, after: saved.history, using: &rng) else { return }
        saved.upcoming = pick.id
        for screen in NSScreen.screens { _ = try? await store.wallpaper(pick, screen: ScreenSpec(screen, style: preferences.style), style: preferences.style) }
    }

    private func preferencesChanged(from old: Preferences) {
        let p = preferences
        guard p.started, old.started else { return }
        if p.style != old.style { reapplySoon() }
        if p.collections != old.collections || p.minimumStars != old.minimumStars || p.matchTimeOfDay != old.matchTimeOfDay || p.place != old.place || p.ratingInfluence != old.ratingInfluence || p.hideOneStar != old.hideOneStar { poolChanged() }
        if p.storageLimitMB != old.storageLimitMB { limitStorage() }
        if p.intervalMinutes != old.intervalMinutes || p.quietHours != old.quietHours || p.quietStart != old.quietStart || p.quietEnd != old.quietEnd || p.paused != old.paused {
            saved.next = Rotation.nextChange(after: Date(), preferences: p)
            if p.paused { timer?.invalidate(); if cause == .timer { work?.cancel() } } else { schedule(at: saved.next!); poolChanged() }
        }
    }

    /// Waits for a slider to settle before redrawing the desktop.
    private func reapplySoon() {
        restyle?.cancel()
        restyle = Task { try? await Task.sleep(for: .milliseconds(600)); if !Task.isCancelled, let c = current { show(c, record: false, by: .restyle) } }
    }

    func log(_ message: String) { FileHandle.standardError.write(Data("\(Date().formatted(.iso8601))  \(message)\n".utf8)) }

    // MARK: Open at login

    var opensAtLogin: Bool {
        get { access(keyPath: \.opensAtLogin); return SMAppService.mainApp.status == .enabled }
        set {
            withMutation(keyPath: \.opensAtLogin) {
                do { if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                catch { problem = "Couldn’t change the login setting: \(error.localizedDescription)" }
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
