import Foundation
import ImageIO

/// Keeps downloaded paintings and finished wallpapers on disk.
///
/// Files:  <home>/Originals/<id>.img   as downloaded
///         <home>/Wallpapers/*.jpg     as drawn for a screen
///         <home>/Own/*                pictures people add themselves (never cleaned up)
public actor ImageStore {
    public enum Failure: Error, Equatable { case badResponse(Int), notAnImage }

    public nonisolated let home: URL
    private let session: URLSession
    private struct Download { let task: Task<URL, Error>; var waiting: Int }
    private var running: [String: Download] = [:]
    private var limit = Int.max
    private var keep: Set<String> = []

    /// `config` is replaceable so that tests can stand in for the museums' servers.
    public init(home: URL, userAgent: String, config: URLSessionConfiguration = .ephemeral) throws {   // ephemeral: no cookies or browsing traces
        self.home = home
        config.httpAdditionalHeaders = ["User-Agent": userAgent]
        config.timeoutIntervalForRequest = 30; config.timeoutIntervalForResource = 300
        config.httpMaximumConnectionsPerHost = 2
        session = URLSession(configuration: config)
        for folder in ["Originals", "Wallpapers", "Own"] {
            try FileManager.default.createDirectory(at: home.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
    }

    public nonisolated var wallpapers: URL { home.appendingPathComponent("Wallpapers", isDirectory: true) }
    private nonisolated func originalFile(_ work: Artwork) -> URL {
        work.image.isFileURL ? work.image : home.appendingPathComponent("Originals/\(work.id).img")
    }
    public nonisolated func hasOriginal(_ work: Artwork) -> Bool { FileManager.default.isReadableFile(atPath: originalFile(work).path) }

    /// The painting's own image, downloaded the first time it is needed.
    public func original(_ work: Artwork) async throws -> URL {
        let file = originalFile(work)
        if hasOriginal(work) {
            if !work.image.isFileURL { try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path) }
            return file
        }
        if work.image.isFileURL { throw CocoaError(.fileReadNoSuchFile) }
        if running[work.id] != nil { running[work.id]!.waiting += 1; return try await finish(work.id) }
        let task = Task { [session] in
            let (temporary, response) = try await session.download(from: work.image)
            defer { try? FileManager.default.removeItem(at: temporary) }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw Failure.badResponse(status) }
            guard let source = CGImageSourceCreateWithURL(temporary as CFURL, nil), CGImageSourceGetCount(source) > 0,
                  CGImageSourceGetStatus(source) == .statusComplete, CGImageSourceCopyPropertiesAtIndex(source, 0, nil) != nil
            else { throw Failure.notAnImage }
            _ = try? FileManager.default.removeItem(at: file)
            try FileManager.default.moveItem(at: temporary, to: file)
            return file
        }
        running[work.id] = Download(task: task, waiting: 1)
        let done = try await finish(work.id)
        tidy()
        return done
    }

    /// Waits for a download. It stops once nobody is waiting for it, so skipping quickly through paintings doesn't fetch them all.
    private func finish(_ id: String) async throws -> URL {
        let task = running[id]!.task
        defer { if running[id]?.task == task { running[id] = nil } }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { Task { await self.leave(id, task) } }
    }
    private func leave(_ id: String, _ task: Task<URL, Error>) {
        guard running[id]?.task == task else { return }
        running[id]!.waiting -= 1
        if running[id]!.waiting == 0 { running[id] = nil; task.cancel() }   // forgotten at once, so a new request starts afresh
    }

    /// The finished wallpaper for a screen, drawn if it isn't on disk yet.
    public func wallpaper(_ work: Artwork, screen: ScreenSpec, style: Style) async throws -> URL {
        let file = home.appendingPathComponent("Wallpapers/" + Renderer.fileName(work, screen, style))
        if FileManager.default.isReadableFile(atPath: file.path) {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
            return file
        }
        let original = try await original(work)
        defer { tidy() }
        try autoreleasepool {
            let image = try Renderer.loadImage(original, trim: work.trim, maxPixels: max(screen.width, screen.height) * 5 / 4)
            try Renderer.write(try Renderer.render(image, of: work, on: screen, style: style), to: file)
        }
        return file
    }

    /// Copies a person's own picture in, so it still works if they move the original.
    public func addOwn(_ file: URL) throws -> Artwork {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              var w = info[kCGImagePropertyPixelWidth] as? Double, var h = info[kCGImagePropertyPixelHeight] as? Double, w > 0, h > 0
        else { throw Failure.notAnImage }
        if let o = info[kCGImagePropertyOrientation] as? Int, o >= 5 { swap(&w, &h) }
        let id = "own-" + UUID().uuidString.lowercased()
        let copy = home.appendingPathComponent("Own/\(id).\(file.pathExtension.lowercased())")
        try FileManager.default.copyItem(at: file, to: copy)
        return Artwork(id: id, title: file.deletingPathExtension().lastPathComponent, artist: "", collections: [Catalogue.ownCollection.id], aspect: w / h, image: copy)
    }
    public func removeOwn(_ work: Artwork) {
        guard work.image.isFileURL, work.image.deletingLastPathComponent().standardizedFileURL == home.appendingPathComponent("Own").standardizedFileURL else { return }
        try? FileManager.default.removeItem(at: work.image)
    }
    /// Deletes finished wallpapers of pictures that have been removed. Files are named after the work: own-<UUID>-….
    public func removeWallpapers(ofOwnExcept ids: Set<String>) {
        for f in files("Wallpapers") where f.url.lastPathComponent.hasPrefix("own-") && !ids.contains(String(f.url.lastPathComponent.prefix(40))) { try? FileManager.default.removeItem(at: f.url) }
    }

    public func bytesUsed() -> Int { files("Originals").reduce(0) { $0 + $1.size } + files("Wallpapers").reduce(0) { $0 + $1.size } }

    /// Sets how much to keep on disk, and the works never to delete. Applied now, and after every download or drawing.
    public func setLimit(_ bytes: Int, keeping ids: Set<String> = []) { limit = bytes; keep = ids; tidy() }

    /// Deletes the least recently used files above the limit: downloads first, because other Spaces may still show recent wallpapers.
    private func tidy() {
        for f in files("Wallpapers").dropFirst(30) { try? FileManager.default.removeItem(at: f.url) }
        var total = bytesUsed()
        // The newest download stays whatever its size: something is about to use it.
        for f in files("Originals").dropFirst().reversed() where total > limit && !keep.contains(f.url.deletingPathExtension().lastPathComponent) {
            try? FileManager.default.removeItem(at: f.url); total -= f.size
        }
        for f in files("Wallpapers").dropFirst(6).reversed() where total > limit { try? FileManager.default.removeItem(at: f.url); total -= f.size }
    }

    /// Newest first.
    private func files(_ folder: String) -> [(url: URL, size: Int, date: Date)] {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
        return ((try? FileManager.default.contentsOfDirectory(at: home.appendingPathComponent(folder), includingPropertiesForKeys: Array(keys))) ?? [])
            .compactMap { u in (try? u.resourceValues(forKeys: keys)).map { (u, $0.fileSize ?? 0, $0.contentModificationDate ?? .distantPast) } }
            .sorted { $0.2 > $1.2 }
    }
}
