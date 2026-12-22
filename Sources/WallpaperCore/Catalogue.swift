import Foundation

/// One painting or print. The bundled ones come from Resources/catalogue.json; people's own pictures use the same type.
public struct Artwork: Codable, Identifiable, Hashable, Sendable {
    public struct Trim: Codable, Hashable, Sendable {
        /// Fractions of the source image cut off each edge, for files that show more than the picture.
        public var t, r, b, l: Double
        public init(t: Double = 0, r: Double = 0, b: Double = 0, l: Double = 0) { self.t = t; self.r = r; self.b = b; self.l = l }
    }

    public var id: String
    public var title: String
    public var originalTitle: String?
    public var artist: String
    /// Nationality and life dates, for example "Dutch, 1853–1890".
    public var life: String?
    public var date: String?
    public var medium: String?
    public var museum: String?
    /// Ids of the collections this work belongs to.
    public var collections: [String]
    /// Times of day the picture suits. Empty means any.
    public var times: [DayPeriod]
    /// Width divided by height, after `trim`.
    public var aspect: Double
    /// The point to keep in view when cropping, as fractions from the top left.
    public var focus: [Double]?
    public var trim: Trim?
    /// True when cropping would spoil the picture, so it is always shown whole.
    public var neverCrop: Bool?
    public var image: URL
    /// The page that states the image's licence.
    public var source: URL?
    public var licence: String?

    public init(id: String, title: String, artist: String, collections: [String], aspect: Double, image: URL) {
        self.id = id; self.title = title; self.artist = artist; self.collections = collections
        self.aspect = aspect; self.image = image; self.times = []
    }

    public var focusPoint: CGPoint {
        guard let f = focus, f.count == 2 else { return CGPoint(x: 0.5, y: 0.5) }
        return CGPoint(x: min(1, max(0, f[0])), y: min(1, max(0, f[1])))
    }
}

public struct ArtCollection: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case featured, genre, theme }
    public var id: String
    public var name: String
    public var blurb: String
    public var kind: Kind
    /// The work whose thumbnail stands for the collection.
    public var cover: String?
    public init(id: String, name: String, blurb: String, kind: Kind, cover: String? = nil) {
        self.id = id; self.name = name; self.blurb = blurb; self.kind = kind; self.cover = cover
    }
}

public struct Catalogue: Codable, Sendable {
    public var collections: [ArtCollection]
    public var works: [Artwork]
    public init(collections: [ArtCollection], works: [Artwork]) { self.collections = collections; self.works = works }

    public static let ownCollection = ArtCollection(id: "own", name: "My own pictures", blurb: "Pictures you have added from your Mac.", kind: .featured)

    /// Ids become file names, so they may hold only lowercase letters, digits and hyphens.
    static func isSafe(_ id: String) -> Bool { !id.isEmpty && id.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") } }

    public static func load(from file: URL) throws -> Catalogue {
        let c = try JSONDecoder().decode(Catalogue.self, from: Data(contentsOf: file))
        let known = Set(c.collections.map(\.id))
        guard Set(c.works.map(\.id)).count == c.works.count,
              c.works.allSatisfy({ isSafe($0.id) && $0.aspect > 0 && Set($0.collections).isSubset(of: known) })
        else { throw CocoaError(.fileReadCorruptFile) }
        return c
    }
}

/// Finds the files that ship with the app: inside the app bundle, or in the repository when run with `swift run`.
public enum BundledFiles {
    public static let directory: URL = {
        let fm = FileManager.default
        let candidates = [Bundle.main.resourceURL, URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Resources")]
        return candidates.compactMap { $0 }.first { fm.fileExists(atPath: $0.appendingPathComponent("catalogue.json").path) }
            ?? candidates.compactMap { $0 }[0]
    }()
    public static var catalogue: URL { directory.appendingPathComponent("catalogue.json") }
    public static func thumbnail(_ id: String) -> URL { directory.appendingPathComponent("Thumbs/\(id).jpg") }
    public static var fonts: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: directory.appendingPathComponent("Fonts"), includingPropertiesForKeys: nil)) ?? [])
            .filter { ["ttf", "otf"].contains($0.pathExtension.lowercased()) }
    }
}
