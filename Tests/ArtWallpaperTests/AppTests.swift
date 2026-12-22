import AppKit
import Foundation
import Testing
@testable import ArtWallpaper
@testable import WallpaperCore

/// Stands in for every museum's server, so tests never go online. Addresses say how to behave: /slow/, /missing/, /webpage/.
final class Museum: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var log: [String: (asked: Int, stopped: Int)] = [:]
    static func asked(_ path: String) -> Int { lock.withLock { log[path]?.asked ?? 0 } }
    static func stopped(_ path: String) -> Int { lock.withLock { log[path]?.stopped ?? 0 } }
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
        Self.lock.withLock { Self.log[path, default: (0, 0)].asked += 1 }
        DispatchQueue.global().asyncAfter(deadline: .now() + (path.contains("/slow/") ? 0.6 : 0.02)) { [self] in
            guard Self.lock.withLock({ if finished { return false }; finished = true; return true }) else { return }
            let page = path.contains("/webpage/")
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: path.contains("/missing/") ? 404 : 200, httpVersion: nil, headerFields: ["Content-Type": page ? "text/html" : "image/jpeg"])!, cacheStoragePolicy: .notAllowed)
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
}
