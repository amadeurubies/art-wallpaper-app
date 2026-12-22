import Foundation

/// Everything a person can change. Saved as preferences.json; missing or unknown keys fall back to the defaults,
/// so files from older and newer versions of the app both load.
public struct Preferences: Codable, Equatable, Sendable {
    // What to show
    public var collections: Set<String> = ["famous"]
    public var ratingInfluence: RatingInfluence = .gentle
    /// 0 shows everything, rated or not. 3, 4 or 5 shows only works rated at least that.
    public var minimumStars: Int = 0
    public var hideOneStar: Bool = true

    // When to change
    public var intervalMinutes: Int = 30
    public var paused: Bool = false
    public var matchTimeOfDay: Bool = false
    public var place: Place = .forCurrentTimeZone()
    public var quietHours: Bool = false
    /// Minutes after midnight.
    public var quietStart: Int = 0
    public var quietEnd: Int = 8 * 60

    // How it looks
    public var style: Style = Style()

    // Housekeeping
    /// False until the person presses Start, so the app never replaces a wallpaper unasked.
    public var started: Bool = false
    public var storageLimitMB: Int = 1000

    public static let intervals = [5, 10, 15, 30, 60, 120, 180, 360, 720, 1440]

    public init() {}

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let v = try? c.decode(T.self, forKey: key) { value = v } }
        read(.collections, &collections); read(.ratingInfluence, &ratingInfluence); read(.minimumStars, &minimumStars)
        read(.hideOneStar, &hideOneStar); read(.intervalMinutes, &intervalMinutes); read(.paused, &paused)
        read(.matchTimeOfDay, &matchTimeOfDay); read(.place, &place); read(.quietHours, &quietHours)
        read(.quietStart, &quietStart); read(.quietEnd, &quietEnd); read(.style, &style)
        read(.started, &started); read(.storageLimitMB, &storageLimitMB)
        if !Self.intervals.contains(intervalMinutes) { intervalMinutes = 30 }
        quietStart = min(1439, max(0, quietStart)); quietEnd = min(1439, max(0, quietEnd))
    }
}

public enum RatingInfluence: String, Codable, CaseIterable, Sendable {
    case off, gentle, strong
    /// How many times as often a 5-star work comes round as a 3-star one.
    public var favouritism: Double { switch self { case .off: 1; case .gentle: 3; case .strong: 10 } }
}

public struct Style: Codable, Equatable, Hashable, Sendable {
    public enum Position: String, Codable, CaseIterable, Sendable { case bottomLeft, bottomCentre, bottomRight, topLeft, topRight }
    public enum Ink: String, Codable, CaseIterable, Sendable { case automatic, light, dark }
    public enum Framing: String, Codable, CaseIterable, Sendable {
        /// Fill the screen when little would be cut off, otherwise show the whole picture on a wall.
        case automatic
        case fill, whole
    }
    public enum Wall: String, Codable, CaseIterable, Sendable { case matched, charcoal, black, gallery, custom }

    public var showLabel = true
    public var position: Position = .bottomLeft
    /// A font family name, or one of the `system…` names in `LabelFont`.
    public var font = "EB Garamond"
    /// Multiplies every label size.
    public var labelScale = 1.0
    public var italicTitle = true
    public var smallCaps = true
    public var showOriginalTitle = true
    public var showArtist = true
    public var showLife = true
    public var showDate = true
    public var showMedium = true
    public var showMuseum = true
    public var ink: Ink = .automatic

    public var framing: Framing = .automatic
    public var wall: Wall = .matched
    /// "#RRGGBB", used when `wall` is `.custom`.
    public var customWall = "#2F3A36"
    public var shadow = true
    /// Multiplies the space around a picture shown whole.
    public var marginScale = 1.0

    public init() {}

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let v = try? c.decode(T.self, forKey: key) { value = v } }
        read(.showLabel, &showLabel); read(.position, &position); read(.font, &font); read(.labelScale, &labelScale)
        read(.italicTitle, &italicTitle); read(.smallCaps, &smallCaps); read(.showOriginalTitle, &showOriginalTitle)
        read(.showArtist, &showArtist); read(.showLife, &showLife); read(.showDate, &showDate); read(.showMedium, &showMedium)
        read(.showMuseum, &showMuseum); read(.ink, &ink); read(.framing, &framing); read(.wall, &wall)
        read(.customWall, &customWall); read(.shadow, &shadow); read(.marginScale, &marginScale)
        labelScale = min(2, max(0.6, labelScale)); marginScale = min(2.5, max(0, marginScale))
    }
}
