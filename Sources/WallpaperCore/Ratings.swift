import Foundation

public struct Rating: Codable, Equatable, Sendable {
    /// 1 to 5, or nil when not rated.
    public var stars: Int?
    /// "Never show again".
    public var hidden: Bool
    public init(stars: Int? = nil, hidden: Bool = false) { self.stars = stars; self.hidden = hidden }
}

/// One answer to "which do you prefer?".
public struct Comparison: Codable, Equatable, Sendable {
    public var left, right: String
    /// 1 when the left one won, 0 when the right one did, 0.5 for a tie.
    public var result: Double
    public init(left: String, right: String, result: Double) { self.left = left; self.right = right; self.result = result }
}

public struct Ratings: Codable, Equatable, Sendable {
    public var works: [String: Rating] = [:]
    public var comparisons: [Comparison] = []
    public init() {}

    public func stars(_ id: String) -> Int? { works[id]?.stars }
    public func isHidden(_ id: String) -> Bool { works[id]?.hidden ?? false }
    public var ratedCount: Int { works.values.filter { $0.stars != nil }.count }

    /// Tapping the star a work already has clears it.
    public mutating func setStars(_ stars: Int?, for id: String) {
        var r = works[id] ?? Rating()
        r.stars = stars.map { min(5, max(1, $0)) }
        works[id] = r.stars == nil && !r.hidden ? nil : r
    }
    public mutating func setHidden(_ hidden: Bool, for id: String) {
        var r = works[id] ?? Rating(); r.hidden = hidden
        works[id] = r.stars == nil && !r.hidden ? nil : r
    }
}

/// Turns stars and head-to-head picks into one score per work, on the 1–5 star scale.
///
/// The model is Bradley–Terry with a normal prior: a work starts at its stars (or 3 if unrated) and picks pull it
/// up or down. The maximum is unique because the prior makes the objective strictly concave.
public struct Scores: Sendable {
    public private(set) var value: [String: Double] = [:]
    private var precision: [String: Double] = [:]

    static let unrated = 3.0
    static let priorSD = 0.8, unratedSD = 1.3
    /// How decisive a one-star gap is: a 5 beats a 4 about four times in five.
    static let slope = 1.4

    public init(_ ratings: Ratings) {
        var games: [String: [(other: String, result: Double)]] = [:]
        for c in ratings.comparisons where c.left != c.right {
            games[c.left, default: []].append((c.right, c.result))
            games[c.right, default: []].append((c.left, 1 - c.result))
        }
        let ids = Set(ratings.works.keys).union(games.keys).sorted()
        let prior = Dictionary(uniqueKeysWithValues: ids.map { ($0, Double(ratings.stars($0) ?? 3)) })
        value = prior
        for _ in 0..<60 {
            var moved = 0.0
            for id in ids {
                let sd = ratings.stars(id) == nil ? Self.unratedSD : Self.priorSD, x = value[id]!
                var slope = -(x - prior[id]!) / (sd * sd), curve = 1 / (sd * sd)
                for g in games[id] ?? [] {
                    let p = Self.chance(x, value[g.other]!)
                    slope += Self.slope * (g.result - p); curve += Self.slope * Self.slope * p * (1 - p)
                }
                let step = max(-1, min(1, slope / curve))
                value[id] = x + step; precision[id] = curve; moved = max(moved, abs(step))
            }
            if moved < 1e-5 { break }
        }
    }

    public func score(_ id: String) -> Double { min(5.5, max(0.5, value[id] ?? Self.unrated)) }

    static func chance(_ a: Double, _ b: Double) -> Double { 1 / (1 + exp(-slope * (a - b))) }

    /// The pair whose answer would teach the most: close in score, and still uncertain.
    public func nextPair(from ids: [String], avoiding recent: [Comparison] = [], using rng: inout some RandomNumberGenerator) -> (String, String)? {
        guard ids.count > 1 else { return nil }
        let seen = Set(recent.suffix(200).map { [$0.left, $0.right].sorted() })
        var best: (String, String)?, bestValue = -1.0
        for _ in 0..<200 {
            let a = ids.randomElement(using: &rng)!, b = ids.randomElement(using: &rng)!
            if a == b || seen.contains([a, b].sorted()) { continue }
            let p = Self.chance(score(a), score(b)), loose = 1 / (Self.unratedSD * Self.unratedSD)
            let gain = p * (1 - p) * (1 / (precision[a] ?? loose) + 1 / (precision[b] ?? loose))
            if gain > bestValue { bestValue = gain; best = (a, b) }
        }
        return best
    }
}
