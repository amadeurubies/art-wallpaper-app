import Foundation

/// Decides which painting comes next and when.
public struct Rotation: Sendable {
    public struct Shown: Codable, Equatable, Sendable {
        public var id: String
        public var at: Date
        public init(id: String, at: Date) { self.id = id; self.at = at }
    }

    public var works: [Artwork]
    public var preferences: Preferences
    public var ratings: Ratings
    private let scores: Scores

    public init(works: [Artwork], preferences: Preferences, ratings: Ratings) {
        self.works = works; self.preferences = preferences; self.ratings = ratings
        scores = Scores(ratings)
    }

    /// Everything in the chosen collections that isn't hidden, whatever its stars: what there is to rate.
    public var candidates: [Artwork] { works.filter { !ratings.isHidden($0.id) && !preferences.collections.isDisjoint(with: $0.collections) } }

    /// Someone has said they don't want to see this one, whichever collections are on.
    public func isUnwelcome(_ id: String) -> Bool { ratings.isHidden(id) || preferences.hideOneStar && ratings.stars(id) == 1 }

    /// Everything the current settings allow, ignoring time of day.
    public var pool: [Artwork] {
        candidates.filter { w in
            let stars = ratings.stars(w.id)
            if preferences.minimumStars > 0 { return (stars ?? 0) >= preferences.minimumStars }
            return !(preferences.hideOneStar && stars == 1)
        }
    }

    public func allows(_ id: String, at date: Date, in zone: TimeZone = .current) -> Bool { pool(at: date, in: zone).contains { $0.work.id == id } }

    /// The pool for one time of day. A thin period borrows from its neighbours and then, more rarely, from the rest,
    /// so a small collection never sticks on a few pictures.
    func pool(at date: Date, in zone: TimeZone) -> [(work: Artwork, factor: Double)] {
        let all = pool
        guard preferences.matchTimeOfDay else { return all.map { ($0, 1) } }
        let period = Sun.period(at: date, place: preferences.place, in: zone)
        let fitting = all.filter { $0.times.isEmpty || $0.times.contains(period) }
        var result = fitting.map { ($0, 1.0) }
        if result.count < 8 {
            let neighbours: [DayPeriod] = switch period { case .dawn: [.day, .dusk]; case .day: [.dawn, .dusk]; case .dusk: [.night, .dawn]; case .night: [.dusk] }
            let have = Set(fitting.map(\.id))
            result += all.filter { !have.contains($0.id) && !Set($0.times).isDisjoint(with: neighbours) }.map { ($0, 0.3) }
        }
        if result.count < 8 { let have = Set(result.map(\.0.id)); result += all.filter { !have.contains($0.id) }.map { ($0, 0.1) } }
        return result
    }

    /// A weighted random choice. Favourites come round more often, nothing returns until it has rested,
    /// and the same artist rarely appears twice running.
    public func next(at date: Date, after history: [Shown], in zone: TimeZone = .current, using rng: inout some RandomNumberGenerator) -> Artwork? {
        let candidates = pool(at: date, in: zone)
        guard candidates.count > 1 else { return candidates.first?.work }
        let steepness = log(preferences.ratingInfluence.favouritism) / 2
        let weights = candidates.map { $0.factor * exp(steepness * (scores.score($0.work.id) - 3)) }
        let total = weights.reduce(0, +)
        let recent = history.suffix(4000)
        var age: [String: Int] = [:]
        for (i, s) in recent.reversed().enumerated() where age[s.id] == nil { age[s.id] = i }
        let artists = Dictionary(works.map { ($0.id, $0.artist) }, uniquingKeysWith: { a, _ in a })
        let lastArtists = recent.suffix(3).compactMap { artists[$0.id] }

        var ready: [(Artwork, Double)] = [], leastTired: (Artwork, Double)?
        for (candidate, weight) in zip(candidates, weights) {
            let work = candidate.work
            // A work's natural gap is total/weight changes; it rests for half of that.
            let rest = min(0.5 * total / weight, Double(candidates.count) * 0.8)
            if let a = age[work.id], Double(a) < rest || a == 0 {
                let readiness = Double(a) / rest
                if a > 0, readiness > (leastTired?.1 ?? -1) { leastTired = (work, readiness) }
                continue
            }
            ready.append((work, weight * (lastArtists.contains(work.artist) ? 0.1 : 1)))
        }
        guard !ready.isEmpty else { return leastTired?.0 ?? candidates.first?.work }
        var draw = Double.random(in: 0..<ready.reduce(0) { $0 + $1.1 }, using: &rng)
        for (work, weight) in ready { draw -= weight; if draw < 0 { return work } }
        return ready.last?.0
    }

    /// The next change after `date`, on round clock times (every 30 minutes means on the hour and half hour).
    public static func nextChange(after date: Date, preferences p: Preferences, in zone: TimeZone = .current) -> Date {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        let time = cal.dateComponents([.hour, .minute], from: date), minute = time.hour! * 60 + time.minute!
        let target = (minute / p.intervalMinutes + 1) * p.intervalMinutes
        var next = clock(target, onDayOf: date, cal)
        if next <= date { next = date.addingTimeInterval(Double(p.intervalMinutes) * 60) }   // clocks going back
        if p.quietHours, isQuiet(next, p, cal) {
            next = clock(p.quietEnd, onDayOf: next, cal)
            if next <= date { next = clock(p.quietEnd + 1440, onDayOf: date, cal) }
        }
        return next
    }

    /// The first moment of quiet hours is not itself quiet: one last change picks the painting that then stays.
    static func isQuiet(_ date: Date, _ p: Preferences, _ cal: Calendar) -> Bool {
        let c = cal.dateComponents([.hour, .minute], from: date), m = c.hour! * 60 + c.minute!
        if p.quietStart == p.quietEnd { return false }
        return p.quietStart < p.quietEnd ? m > p.quietStart && m < p.quietEnd : m > p.quietStart || m < p.quietEnd
    }

    /// A clock time on the day of `date`. A time skipped by the clocks going forward becomes the moment just after the gap
    /// (`date(bySettingHour:)` would jump to the next day instead).
    private static func clock(_ minute: Int, onDayOf date: Date, _ cal: Calendar) -> Date {
        let day = cal.date(byAdding: .day, value: minute / 1440, to: cal.startOfDay(for: date))!
        var c = cal.dateComponents([.year, .month, .day], from: day); c.hour = minute % 1440 / 60; c.minute = minute % 60
        return cal.date(from: c) ?? day
    }
}
