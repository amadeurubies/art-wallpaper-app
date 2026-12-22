import Foundation
import Testing
@testable import WallpaperCore

/// The rules every bundled painting must meet. `tools/catalogue.py licences` checks the images' licences online.
struct BundledCatalogue {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")
    let catalogue: Catalogue
    init() throws { catalogue = try Catalogue.load(from: Self.root.appendingPathComponent("catalogue.json")) }

    /// The years in a label. "1868–69" gives 1868 and 1869; "18th century" gives 1800.
    static func years(_ s: String?) -> [Int] {
        let full = (s ?? "").matches(of: #/\b(\d{3,4})(?:[–-](\d{1,2})\b)?/#).flatMap { m -> [Int] in
            let first = String(m.1); return [Int(first)!] + (m.2.map { [Int(first.dropLast($0.count) + $0)!] } ?? [])
        }
        return full + (s ?? "").matches(of: #/(\d{1,2})th century/#).map { Int($0.1)! * 100 }
    }

    @Test func everythingIsOutOfCopyright() {
        for w in catalogue.works {
            #expect(["Public domain", "CC0"].contains(w.licence), "\(w.id): \(w.licence ?? "no licence")")
            #expect(w.source != nil, "\(w.id) has no page stating its licence")
            let made = Self.years(w.date).max()
            // The last year in "Dutch, 1853–1890" is the year of death. "Active 1607–21" doesn't say.
            let died = w.life?.lowercased().contains("active") == true ? nil : Self.years(w.life).max()
            if let made { #expect(made <= 1930, "\(w.id) was made in \(made)") }
            if let died { #expect(died <= 1955, "\(w.id): artist died in \(died)") } else { #expect((made ?? 9999) < 1850, "\(w.id): no year of death, and too recent to be sure") }
            if made == nil { #expect((died ?? 9999) <= 1930, "\(w.id): undated, and the artist lived past 1930") }
        }
    }

    @Test func readsYearsInLabels() {
        #expect(Self.years("1868–69") == [1868, 1869] && Self.years("about 1925–36").max() == 1936 && Self.years("about 800") == [800])
        #expect(Self.years("Dutch, 1853–1890").max() == 1890 && Self.years("early 18th century") == [1800] && Self.years(nil) == [])
    }

    @Test(arguments: ["../secrets", "a/b", "A", "é", "a b", ""]) func idsCannotBePaths(id: String) { #expect(!Catalogue.isSafe(id)) }

    @Test func everyWorkIsComplete() {
        for w in catalogue.works {
            #expect(!w.title.isEmpty && !w.artist.isEmpty && !w.collections.isEmpty, "\(w.id)")
            #expect(w.image.scheme == "https" && w.image.query() == nil, "\(w.id): \(w.image)")
            #expect(FileManager.default.fileExists(atPath: Self.root.appendingPathComponent("Thumbs/\(w.id).jpg").path), "\(w.id) has no thumbnail")
        }
        let thumbs = (try? FileManager.default.contentsOfDirectory(atPath: Self.root.appendingPathComponent("Thumbs").path)) ?? []
        #expect(Set(thumbs.filter { $0.hasSuffix(".jpg") }) == Set(catalogue.works.map { "\($0.id).jpg" }), "stray thumbnails")
    }

    @Test func everyCollectionHasEnoughToRotate() {
        for c in catalogue.collections {
            let works = catalogue.works.filter { $0.collections.contains(c.id) }
            #expect(works.count >= 12, "\(c.name) has only \(works.count)")
            #expect(c.cover.map { id in works.contains { $0.id == id } } ?? false, "\(c.name) needs a cover from its own works")
        }
        #expect(Preferences().collections.isSubset(of: Set(catalogue.collections.map(\.id))))
    }

    /// Few paintings in some collections suit the night, or the day. They must still vary, as matching the time of day is on to begin with.
    @Test func everyCollectionVariesAtEveryTimeOfDay() {
        #expect(Preferences().matchTimeOfDay)
        for c in catalogue.collections {
            let r = Rotation(works: catalogue.works, preferences: prefs { $0.collections = [c.id]; $0.place = Place(name: "", latitude: 0, longitude: 0) }, ratings: Ratings())
            for hour in [0.0, 6, 12, 18.25] {   // night, dawn, day and dusk on the equator
                let start = Date(timeIntervalSince1970: 1_799_971_200 + hour * 3600), seen = run(r, changes: 40, every: 1440, from: start).map(\.id)
                #expect(Set(seen).count >= 8 && !zip(seen, seen.dropFirst()).contains(where: ==), "\(c.name) at \(hour): only \(Set(seen).count)")
            }
        }
    }
}
