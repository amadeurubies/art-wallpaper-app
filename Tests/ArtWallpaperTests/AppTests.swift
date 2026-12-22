import AppKit
import Foundation
import Testing
@testable import ArtWallpaper
@testable import WallpaperCore

/// Stands in for every museum's server, so tests never go online. Addresses say how to behave: /slow/, /missing/, /webpage/.
/// `delays` and `broken` do the same for paintings from the catalogue, by the last part of their address.
final class Museum: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var log: [String: (asked: Int, stopped: Int)] = [:]
    static func asked(_ path: String) -> Int { lock.withLock { log[path]?.asked ?? 0 } }
    static func stopped(_ path: String) -> Int { lock.withLock { log[path]?.stopped ?? 0 } }
    nonisolated(unsafe) private static var delays: [String: Double] = [:], broken: Set<String> = []
    static func delay(_ w: Artwork, by seconds: Double) { lock.withLock { delays[w.image.lastPathComponent] = seconds } }
    static func breakLink(_ w: Artwork, _ yes: Bool = true) { lock.withLock { if yes { broken.insert(w.image.lastPathComponent) } else { broken.remove(w.image.lastPathComponent) } } }
    static let picture: Data = {
        let c = CGContext(data: nil, width: 900, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for x in 0..<90 { c.setFillColor(CGColor(srgbRed: Double(x) / 90, green: 0.4, blue: 0.6, alpha: 1)); c.fill(CGRect(x: x * 10, y: 0, width: 10, height: 600)) }
        return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .jpeg, properties: [:])!
    }()
    static var config: URLSessionConfiguration { let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [Museum.self]; return c }

    private var finished = false
    private var path: String { request.url!.path }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let name = request.url!.lastPathComponent
        let (delay, missing) = Self.lock.withLock {
            Self.log[path, default: (0, 0)].asked += 1
            return (Self.delays[name] ?? (path.contains("/slow/") ? 0.6 : 0.02), Self.broken.contains(name) || path.contains("/missing/"))
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in
            guard Self.lock.withLock({ if finished { return false }; finished = true; return true }) else { return }
            let page = path.contains("/webpage/")
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: missing ? 404 : 200, httpVersion: nil, headerFields: ["Content-Type": page ? "text/html" : "image/jpeg"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: page ? Data("<html>Sign in</html>".utf8) : Self.picture)
            client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() { Self.lock.withLock { if !finished { finished = true; Self.log[path, default: (0, 0)].stopped += 1 } } }
}

/// Waits for something that happens in the background, and fails if it doesn't within ten seconds.
@MainActor func eventually(_ what: Comment, _ condition: () -> Bool) async {
    for _ in 0..<500 { if condition() { return }; try? await Task.sleep(for: .milliseconds(20)) }
    Issue.record(what)
}

struct Downloads {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("downloads-\(UUID())")
    func work(_ id: String, _ kind: String = "good") -> Artwork { Artwork(id: id, title: id, artist: "A", collections: [], aspect: 1.5, image: URL(string: "https://museum.test/\(kind)/\(id)")!) }
    func kept() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent("Originals").path).sorted() }

    @Test func theLimitHoldsHoweverPaintingsAreFetched() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let store = try ImageStore(home: home, userAgent: "test", config: Museum.config), size = Museum.picture.count
        await store.setLimit(size * 5 / 2)
        for i in 0..<6 { _ = try await store.original(work("limit-\(i)")); #expect(await store.bytesUsed() <= size * 5 / 2) }
        #expect(try kept().contains("limit-5.img"), "the newest must stay, as it is about to be used")
    }

    @Test func aDownloadNobodyWaitsForStops() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let store = try ImageStore(home: home, userAgent: "test", config: Museum.config), id = "gone-\(UUID().uuidString.lowercased())", w = work(id, "slow")
        let only = Task { try await store.original(w) }
        try await Task.sleep(for: .milliseconds(200)); only.cancel()
        await #expect(throws: (any Error).self) { try await only.value }
        try await Task.sleep(for: .milliseconds(700))
        #expect(Museum.stopped("/slow/\(id)") == 1); #expect(try kept().isEmpty)
        #expect(try await store.original(w).lastPathComponent == "\(id).img", "asking again must start afresh")
    }

    @Test func aDownloadSomeoneElseWaitsForCarriesOn() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let store = try ImageStore(home: home, userAgent: "test", config: Museum.config), id = "shared-\(UUID().uuidString.lowercased())", w = work(id, "slow")
        let first = Task { try await store.original(w) }, second = Task { try await store.original(w) }
        try await Task.sleep(for: .milliseconds(200)); first.cancel()
        #expect(try await second.value.lastPathComponent == "\(id).img")
        #expect(Museum.asked("/slow/\(id)") == 1, "one painting, one download")
    }

    @Test func finishedWallpapersDoNotPileUp() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let store = try ImageStore(home: home, userAgent: "test", config: Museum.config), w = work("many"), last = ScreenSpec(width: 340, height: 200)
        for i in 1...34 { _ = try await store.wallpaper(w, screen: ScreenSpec(width: 306 + i, height: 200), style: Style()) }
        let left = try FileManager.default.contentsOfDirectory(atPath: store.wallpapers.path)
        #expect(left.count == 30 && left.contains(Renderer.fileName(w, last, Style())))
    }

    @Test func errorsAndWebPagesAreNotSaved() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let store = try ImageStore(home: home, userAgent: "test", config: Museum.config)
        await #expect(throws: ImageStore.Failure.badResponse(404)) { try await store.original(work("a", "missing")) }
        await #expect(throws: ImageStore.Failure.notAnImage) { try await store.original(work("b", "webpage")) }
        #expect(try kept().isEmpty)
    }
}

/// The app's own state and timer. Every model here is in dry-run mode, so the desktop is never touched.
@MainActor @Suite(.serialized) struct App {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("app-\(UUID())")
    func done() { try? FileManager.default.removeItem(at: home) }

    /// A model whose rotation holds only `count` pictures of the person's own.
    func model(own count: Int) async throws -> AppModel {
        let m = try AppModel(home: home, dryRun: true, config: Museum.config)
        let files = try (0..<count).map { i in let f = home.appendingPathComponent("Picture \(i).jpg"); try Museum.picture.write(to: f); return f }
        m.addPictures(files); await eventually("pictures added") { m.own.count == count && m.preferences.collections.contains("own") }
        m.preferences.collections = ["own"]
        return m
    }
    func show(_ m: AppModel, _ w: Artwork) async { m.show(w); await eventually("\(w.title) shown") { m.current?.id == w.id && !m.busy } }

    @Test func nothingHappensBeforeStart() async throws {
        defer { done() }
        let m = try AppModel(home: home, dryRun: true, config: Museum.config); m.start(); m.tick()
        try await Task.sleep(for: .milliseconds(300)); #expect(m.current == nil && !m.busy && m.nextChange == nil)
    }

    @Test func anEmptyRotationStartsAgain() async throws {
        defer { done() }
        let m = try await model(own: 3); m.begin(); await eventually("started") { m.current != nil && !m.busy }
        m.preferences.minimumStars = 5; m.next()
        #expect(m.problem != nil); #expect(m.nextChange.map { $0 > Date() } == true, "it must keep looking at each change")
        let other = m.own.first { $0.id != m.current!.id }!
        m.rate(other, 5); await eventually("the newly rated picture appears by itself") { m.current?.id == other.id }
        await eventually("the message clears") { m.problem == nil }
    }

    @Test func pausingStopsAChangeUnderWay() async throws {
        defer { done() }
        let m = try await model(own: 1); await show(m, m.own[0])
        var slow = m.catalogue.works[0]; slow.image = URL(string: "https://museum.test/slow/pause")!
        m.show(slow, by: .timer); try await Task.sleep(for: .milliseconds(150)); m.preferences.paused = true
        try await Task.sleep(for: .milliseconds(900)); #expect(m.current?.id == m.own[0].id && !m.busy)
        m.tick(); #expect(!m.busy, "a paused timer does nothing")
        m.show(slow); await eventually("a person's choice still counts while paused") { m.current?.id == slow.id }
        #expect(m.nextChange == nil)
    }

    @Test func goingBackSkipsHiddenPaintings() async throws {
        defer { done() }
        let m = try await model(own: 3); for w in m.own { await show(m, w) }
        m.setHidden(m.own[1], true); m.previous(); await eventually("back to the first") { m.current?.id == m.own[0].id && !m.busy }
        #expect(!m.canGoBack)
    }

    @Test func removingAPictureLeavesNothingBehind() async throws {
        defer { done() }
        let m = try await model(own: 2), gone = m.own[0], other = m.own[1]
        await show(m, gone); m.compare(gone, other, result: 1); m.rate(gone, 4); m.preferences.paused = true
        m.removeOwn(gone); await eventually("replaced, even while paused") { m.current?.id == other.id && !m.busy }
        let traces = { (try? FileManager.default.subpathsOfDirectory(atPath: self.home.path))?.filter { $0.contains(gone.id) } ?? [] }
        await eventually("files deleted") { traces().isEmpty }
        #expect(!m.saved.history.contains { $0.id == gone.id } && m.ratings.comparisons.isEmpty && m.ratings.stars(gone.id) == nil)
        let saved = try FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }
        for f in saved { #expect(try !String(contentsOf: f, encoding: .utf8).contains(gone.id), "\(f.lastPathComponent)") }
    }

    @Test func replacedRatingsAreKept() async throws {
        defer { done() }
        let m = try await model(own: 2); #expect(try m.replaceRatings(with: Ratings()) == nil)
        m.rate(m.own[0], 5); m.setHidden(m.own[1], true); let before = m.ratings
        let first = try #require(try m.replaceRatings(with: Ratings())); #expect(m.ratings == Ratings())
        #expect(try m.readRatings(from: first) == before)
        try m.replaceRatings(with: before); m.rate(m.own[0], 2)
        let second = try #require(try m.replaceRatings(with: Ratings())); #expect(first != second)
    }

    // MARK: Things that happen while a painting is on its way

    func pretend(_ m: AppModel) -> PretendDesktop { m.desktop.system as! PretendDesktop }
    /// Acts as someone choosing another wallpaper in System Settings.
    func chooseElsewhere(_ m: AppModel) -> URL { let u = URL(fileURLWithPath: "/elsewhere/\(UUID()).jpg"); pretend(m).choose(u); return u }
    func onDesktop(_ m: AppModel) -> Set<URL> { Set(pretend(m).pictures.values) }

    @Test func aPausedChangeStaysStoppedEvenIfItsDownloadFails() async throws {
        defer { done() }
        let m = try await model(own: 3), w = m.catalogue.works[1]; Museum.delay(w, by: 0.6); Museum.breakLink(w); defer { Museum.breakLink(w, false); Museum.delay(w, by: 0.02) }
        await show(m, m.own[0])
        let gallery = Task { try? await m.store.original(w) }   // shares the download, which therefore carries on
        m.show(w, by: .timer); try await Task.sleep(for: .milliseconds(150)); m.preferences.paused = true
        #expect(!m.busy); _ = await gallery.value; try await Task.sleep(for: .milliseconds(300))
        #expect(m.current?.id == m.own[0].id && m.problem == nil && m.nextChange == nil && !m.busy)
    }

    @Test(arguments: [false, true]) func aPictureRemovedOnItsWayNeverArrives(paused: Bool) async throws {
        defer { done() }
        let m = try await model(own: 3), before = m.own[0], gone = m.own[1]; await show(m, before); m.preferences.paused = paused
        m.show(gone); m.removeOwn(gone); await eventually("settled") { !m.busy }
        try await Task.sleep(for: .milliseconds(300))
        #expect(m.current != nil && m.current?.id != gone.id && !m.saved.history.contains { $0.id == gone.id })
        #expect(!onDesktop(m).contains { $0.lastPathComponent.hasPrefix(gone.id) })
        if paused { #expect(m.current?.id == before.id, "nothing else should change while paused") }
        #expect(try FileManager.default.subpathsOfDirectory(atPath: home.path).filter { $0.contains(gone.id) }.isEmpty)
    }

    @Test func aPaintingHiddenOnItsWayNeverArrives() async throws {
        defer { done() }
        let m = try await model(own: 2), w = m.catalogue.works[2]; Museum.delay(w, by: 0.6); defer { Museum.delay(w, by: 0.02) }
        await show(m, m.own[0]); m.show(w); try await Task.sleep(for: .milliseconds(100)); m.setHidden(w, true)
        try await Task.sleep(for: .milliseconds(900)); #expect(m.current != nil && m.current?.id != w.id && !m.busy)
    }

    @Test func whilePausedAWallpaperChosenElsewhereIsLeftAlone() async throws {
        defer { done() }
        let m = try await model(own: 4); await show(m, m.own[0]); m.preferences.paused = true
        let theirs = chooseElsewhere(m)
        m.removeOwn(m.own[0]); await eventually("another becomes current") { m.current != nil && !m.busy }; #expect(onDesktop(m) == [theirs])
        m.setHidden(m.current!, true); await eventually("settled") { !m.busy }; #expect(onDesktop(m) == [theirs])
        m.preferences.style.showLabel.toggle(); try await Task.sleep(for: .milliseconds(1000)); #expect(onDesktop(m) == [theirs])
        let w = m.own.first { !m.ratings.isHidden($0.id) }!; await show(m, w); #expect(!onDesktop(m).contains(theirs), "their own choice in the app still counts")
        let others = chooseElsewhere(m); m.preferences.paused = false; await eventually("resuming brings the painting back") { !onDesktop(m).contains(others) }
    }

    @Test func theTimerWaitsForAPersonsChoice() async throws {
        defer { done() }
        let m = try await model(own: 2), w = m.catalogue.works[3]; Museum.delay(w, by: 0.6); defer { Museum.delay(w, by: 0.02) }
        m.show(w); try await Task.sleep(for: .milliseconds(100)); m.tick()   // a change is due, as nothing has been shown yet
        await eventually("settled") { !m.busy }; #expect(m.saved.history.map(\.id) == [w.id])
        m.show(m.own[0]); m.tick(); await eventually("settled") { !m.busy }; #expect(m.saved.history.map(\.id) == [w.id, m.own[0].id])
    }

    @Test func aNewStyleWaitsForAPersonsChoice() async throws {
        defer { done() }
        let m = try await model(own: 2), w = m.catalogue.works[5]; Museum.delay(w, by: 1.2); defer { Museum.delay(w, by: 0.02) }
        await show(m, m.own[0]); let asked = Museum.asked(w.image.path)
        m.show(w); try await Task.sleep(for: .milliseconds(100)); m.preferences.style.showLabel.toggle()   // redraws after 0.6 s, while w is still downloading
        await eventually("their choice arrives") { m.current?.id == w.id && !m.busy }
        #expect(Museum.asked(w.image.path) == asked + 1, "the download must not start again")
        let screen = NSScreen.screens[0], expected = try await m.store.wallpaper(w, screen: ScreenSpec(screen, style: m.preferences.style), style: m.preferences.style)
        await eventually("then the new style is drawn") { m.desktop.picture(on: screen) == expected.standardizedFileURL }
    }

    @Test func quickChangesLeaveTheRightPaintingUp() async throws {
        defer { done() }
        let m = try await model(own: 2), a = m.own[0], b = m.own[1]; await show(m, a); await show(m, b)
        try await Task.sleep(for: .milliseconds(400)); let there = onDesktop(m)
        await show(m, a); await show(m, b); #expect(onDesktop(m) == there, "macOS still reported b from before when b was asked for again")
        m.previous(); await eventually("back") { m.current?.id == a.id && !m.busy }; #expect(onDesktop(m) != there)
    }

    @Test func goingBackKeepsTheHistoryUntilItWorks() async throws {
        defer { done() }
        let m = try await model(own: 1), w = m.catalogue.works[4]; await show(m, w); await show(m, m.own[0])
        for folder in ["Originals", "Wallpapers"] { for f in try FileManager.default.contentsOfDirectory(at: home.appendingPathComponent(folder), includingPropertiesForKeys: nil) { try FileManager.default.removeItem(at: f) } }
        Museum.breakLink(w); let before = m.saved.history, next = m.nextChange
        m.previous(); await eventually("fails") { !m.busy }
        #expect(m.saved.history == before && m.current?.id == m.own[0].id && m.problem != nil && m.nextChange == next)
        Museum.breakLink(w, false); m.previous(); await eventually("works now") { m.current?.id == w.id && !m.busy }
        #expect(m.saved.history == Array(before.dropLast()) && m.problem == nil)
    }

    @Test func previousWorksWhileTheNextPaintingDownloads() async throws {
        defer { done() }
        let m = try await model(own: 1), works = m.catalogue.works.filter { $0.collections.contains(m.catalogue.collections[0].id) }
        for w in works.dropFirst(2) { Museum.delay(w, by: 1.5) }; defer { for w in works { Museum.delay(w, by: 0.02) } }
        await show(m, works[0]); m.preferences.collections = [m.catalogue.collections[0].id]; await show(m, works[1]); await show(m, works[1])
        let next = try #require(m.saved.upcoming); #expect(!kept().contains(next) && m.canGoBack)
        m.previous(); await eventually("back to a different painting") { m.current?.id == works[0].id && !m.busy }
    }

    @Test func aHiddenPaintingSomeoneAsksForStays() async throws {
        defer { done() }
        let m = try await model(own: 3), w = m.own[2]; await show(m, m.own[0]); m.setHidden(w, true); await show(m, w)
        m.tick(); await eventually("settled") { !m.busy }; #expect(m.current?.id == w.id)
    }

    // MARK: Storage and saving

    func fill(_ names: [String], megabytes: UInt64) throws {
        for n in names { let f = home.appendingPathComponent("Originals/\(n).img"); FileManager.default.createFile(atPath: f.path, contents: nil); let h = try FileHandle(forWritingTo: f); try h.truncate(atOffset: megabytes * 1_000_000); try h.close() }
    }
    func kept() -> Set<String> { Set(((try? FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent("Originals").path)) ?? []).map { String($0.dropLast(4)) }) }

    @Test func aLowerLimitAppliesEvenBeforeStart() async throws {
        defer { done() }
        let m = try AppModel(home: home, dryRun: true, config: Museum.config); m.start(); try await Task.sleep(for: .milliseconds(200))
        try fill(["a", "b", "c"], megabytes: 100); m.preferences.storageLimitMB = 250; await eventually("one deleted") { kept().count == 2 }
    }

    @Test func browsingNeverDeletesTheCurrentOrNextPainting() async throws {
        defer { done() }
        let m = try await model(own: 1), works = m.catalogue.works.filter { $0.collections.contains(m.catalogue.collections[0].id) }
        await show(m, works[0]); m.preferences.collections = [m.catalogue.collections[0].id]; await show(m, works[1])
        m.previous(); await eventually("back") { m.current?.id == works[0].id && !m.busy }
        await eventually("the next one is ready") { m.saved.upcoming.map { kept().contains($0) } == true }
        m.preferences.storageLimitMB = 0; try await Task.sleep(for: .milliseconds(200))
        let seen = m.catalogue.works.filter { ![works[0].id, works[1].id, m.saved.upcoming].contains($0.id) }.prefix(3)
        for w in seen { _ = try await m.store.original(w) }
        #expect(kept() == [works[0].id, m.saved.upcoming!, seen.last!.id])
    }

    @Test func ratingsThatCannotBeSavedAreNotReplaced() async throws {
        defer { done() }
        let m = try await model(own: 1); m.rate(m.own[0], 5); let before = m.ratings, file = home.appendingPathComponent("ratings.json")
        try FileManager.default.removeItem(at: file); try FileManager.default.createDirectory(at: file.appendingPathComponent("in the way"), withIntermediateDirectories: true)
        #expect(throws: (any Error).self) { try m.replaceRatings(with: Ratings()) }
        #expect(m.ratings == before)
    }

    @Test(arguments: [false, true]) func loadedRatingsThatHideTheCurrentPaintingReplaceIt(paused: Bool) async throws {
        defer { done() }
        let m = try await model(own: 2), hidden = m.own[0]; await show(m, hidden); m.preferences.paused = paused
        var new = Ratings(); new.setHidden(true, for: hidden.id); try m.replaceRatings(with: new)
        await eventually("replaced") { m.current?.id == m.own[1].id && !m.busy }; m.tick(); await eventually("settled") { !m.busy }
        #expect(m.current?.id == m.own[1].id && !onDesktop(m).contains { $0.lastPathComponent.hasPrefix(hidden.id) })
    }

    // MARK: What someone has turned away must not come back

    @Test(arguments: [false, true]) func aHiddenPictureWithNothingToReplaceItIsNotDrawnAgain(replacementFails: Bool) async throws {
        defer { done() }
        let m = try await model(own: 1), hidden = m.own[0], c = m.catalogue.collections[1].id, broken = m.catalogue.works.filter { $0.collections.contains(c) }
        await show(m, hidden)
        if replacementFails { for w in broken { Museum.breakLink(w) }; m.preferences.collections = ["own", c] }; defer { for w in broken { Museum.breakLink(w, false) } }
        m.setHidden(hidden, true); await eventually("settled") { !m.busy }; #expect(m.problem != nil)
        let theirs = chooseElsewhere(m); m.tick(); m.preferences.style.showLabel.toggle(); try await Task.sleep(for: .milliseconds(900)); await eventually("settled") { !m.busy }
        #expect(onDesktop(m) == [theirs])
        m.setHidden(hidden, false); m.tick(); await eventually("allowed again") { !m.busy && !onDesktop(m).contains(theirs) }
    }

    @Test func aHiddenPictureIsReplacedWhenTheAppStartsAgain() async throws {
        defer { done() }
        let first = try await model(own: 2), hidden = first.own[0]; await show(first, hidden)
        var r = Ratings(); r.setHidden(true, for: hidden.id); try JSONEncoder().encode(r).write(to: home.appendingPathComponent("ratings.json"))
        let m = try AppModel(home: home, dryRun: true, config: Museum.config); #expect(m.current?.id == hidden.id && m.nextChange! > Date())
        m.start(); await eventually("replaced at once") { m.current?.id == first.own[1].id && !m.busy }
    }

    @Test func aFailedImportDoesNotTurnTheCollectionOn() async throws {
        defer { done() }
        let m = try await model(own: 1), w = m.catalogue.works[6]; await show(m, w); m.preferences.collections = []; m.next(); #expect(m.problem != nil)
        let bad = home.appendingPathComponent("bad.jpg"); try Data("not a picture".utf8).write(to: bad); m.addPictures([bad])
        await eventually("reported") { m.problem?.contains("bad.jpg") == true }; try await Task.sleep(for: .milliseconds(300))
        #expect(m.preferences.collections.isEmpty && m.current?.id == w.id && !m.busy)
        m.preferences.collections = ["own"]; await eventually("starts again") { m.current?.id == m.own[0].id && !m.busy }; #expect(m.problem?.contains("bad.jpg") == true && m.canDismiss, "a success on the desktop must not hide it"); m.dismiss(); #expect(!m.canDismiss)
    }

    @Test func aPaintingGivenOneStarDoesNotComeBack() async throws {
        defer { done() }
        let m = try await model(own: 3); for w in m.own { await show(m, w) }
        m.rate(m.own[1], 1); m.previous(); await eventually("skips it") { m.current?.id == m.own[0].id && !m.busy }
        m.preferences.hideOneStar = false; await show(m, m.own[1]); await show(m, m.own[2]); m.previous(); await eventually("unless they don’t mind") { m.current?.id == m.own[1].id && !m.busy }
    }

    @Test func aPaintingRuledOutOnItsWayIsReplaced() async throws {
        defer { done() }
        let m = try await model(own: 1), c = m.catalogue.collections[2].id, all = m.catalogue.works.filter { $0.collections.contains(c) }, two = Array(all.prefix(2))
        for w in all.dropFirst(2) { m.setHidden(w, true) }; for w in two { Museum.delay(w, by: 0.6) }; defer { for w in two { Museum.delay(w, by: 0.02) } }
        m.preferences.collections = [c]; let before = two.map { Museum.asked($0.image.path) }; m.begin(); try await Task.sleep(for: .milliseconds(200))
        let coming = try #require(two.indices.first { Museum.asked(two[$0].image.path) > before[$0] }); m.rate(two[coming], 1)
        await eventually("the other one") { m.current != nil && !m.busy }; #expect(m.current?.id == two[1 - coming].id && !m.saved.history.contains { $0.id == two[coming].id })
    }

    @Test func aPaintingLinedUpForAnotherTimeOfDayIsDropped() async throws {
        defer { done() }
        var p = Preferences(); p.started = true; p.matchTimeOfDay = true
        let catalogue = try Catalogue.load(from: BundledFiles.catalogue), r = Rotation(works: catalogue.works, preferences: p, ratings: Ratings())
        let wrong = try #require(r.pool.first { !r.allows($0.id, at: Date()) }, "every painting suits this moment")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try JSONEncoder().encode(p).write(to: home.appendingPathComponent("preferences.json"))
        try JSONEncoder().encode(AppModel.Saved(history: [], next: Date(timeIntervalSinceNow: -36000), upcoming: wrong.id)).write(to: home.appendingPathComponent("history.json"))
        let m = try AppModel(home: home, dryRun: true, config: Museum.config); m.start(); await eventually("shown") { m.current != nil && !m.busy }
        #expect(m.current?.id != wrong.id && r.allows(m.current!.id, at: Date()))
    }

    @Test func aStyleChosenDuringTheFirstDownloadIsUsed() async throws {
        defer { done() }
        let m = try AppModel(home: home, dryRun: true, config: Museum.config), w = m.catalogue.works[7]; Museum.delay(w, by: 1.2); defer { Museum.delay(w, by: 0.02) }
        m.show(w); try await Task.sleep(for: .milliseconds(100)); m.preferences.style.showLabel = false; await eventually("shown") { m.current?.id == w.id }
        let screen = NSScreen.screens[0], expected = try await m.store.wallpaper(w, screen: ScreenSpec(screen, style: m.preferences.style), style: m.preferences.style).standardizedFileURL
        await eventually("in the new style") { !m.busy && m.desktop.picture(on: screen) == expected }
    }

    // MARK: Files that can't be read or saved

    @Test(arguments: [false, true]) func ratingsThatCannotBeReadAreKept(damaged: Bool) async throws {
        defer { done() }
        let first = try await model(own: 1); first.rate(first.own[0], 5); let file = home.appendingPathComponent("ratings.json")
        if damaged { try Data("{".utf8).write(to: file) }; let before = try Data(contentsOf: file)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        let m = try AppModel(home: home, dryRun: true, config: Museum.config); #expect(m.problem?.contains("ratings") == true && m.canDismiss)
        m.rate(m.own[0], 2)
        let kept = try #require(try FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("ratings-unreadable") })
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: kept.path); #expect(try Data(contentsOf: kept) == before)
    }

    @Test func aFailedSaveIsReportedUntilItWorks() async throws {
        defer { done() }
        let m = try await model(own: 2), file = home.appendingPathComponent("ratings.json"), obstacle = file.appendingPathComponent("in the way")
        try FileManager.default.createDirectory(at: obstacle, withIntermediateDirectories: true); m.rate(m.own[0], 5); #expect(m.problem?.contains("ratings") == true)
        await show(m, m.own[1]); #expect(m.problem?.contains("ratings") == true && !m.canDismiss)
        try FileManager.default.removeItem(at: file); m.tick(); #expect(m.problem == nil); #expect(try m.readRatings(from: file) == m.ratings)
    }
}
