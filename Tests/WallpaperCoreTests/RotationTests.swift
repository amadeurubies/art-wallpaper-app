import Foundation
import Testing
@testable import WallpaperCore

/// Repeatable randomness, so a failure can be reproduced.
struct Seeded: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15; var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31)
    }
}

func work(_ id: String, artist: String? = nil, _ collections: [String] = ["a"], times: [DayPeriod] = [], aspect: Double = 1.5) -> Artwork {
    var w = Artwork(id: id, title: id, artist: artist ?? "Artist \(id)", collections: collections, aspect: aspect, image: URL(fileURLWithPath: "/dev/null")); w.times = times; return w
}
func prefs(_ change: (inout Preferences) -> Void = { _ in }) -> Preferences { var p = Preferences(); p.collections = ["a"]; change(&p); return p }

/// Runs a rotation for a number of changes and returns what it showed.
func run(_ r: Rotation, changes: Int, every minutes: Double = 30, from start: Date = Date(timeIntervalSince1970: 1_800_000_000), zone: TimeZone = .gmt, seed: UInt64 = 1) -> [(id: String, at: Date)] {
    var rng = Seeded(seed), history: [Rotation.Shown] = []
    for i in 0..<changes {
        let at = start.addingTimeInterval(Double(i) * minutes * 60)
        if let w = r.next(at: at, after: history, in: zone, using: &rng) { history.append(.init(id: w.id, at: at)) }
    }
    return history.map { ($0.id, $0.at) }
}

struct WhichPainting {
    @Test func onlyChosenCollectionsAndNothingHiddenOrOneStar() {
        var ratings = Ratings(); ratings.setHidden(true, for: "w1"); ratings.setStars(1, for: "w2")
        let works = (0..<20).map { work("w\($0)") } + (0..<20).map { work("other\($0)", ["b"]) }
        let shown = Set(run(Rotation(works: works, preferences: prefs(), ratings: ratings), changes: 500).map(\.id))
        #expect(shown == Set((0..<20).map { "w\($0)" }).subtracting(["w1", "w2"]))
    }

    @Test func minimumStarsLeavesOutUnrated() {
        var ratings = Ratings(); for i in 0..<5 { ratings.setStars(i + 1, for: "w\(i)") }
        let r = Rotation(works: (0..<20).map { work("w\($0)") }, preferences: prefs { $0.minimumStars = 4 }, ratings: ratings)
        #expect(Set(r.pool.map(\.id)) == ["w3", "w4"])
    }

    @Test(arguments: [1, 2, 3, 5]) func smallCollectionsKeepGoing(count: Int) {
        let shown = run(Rotation(works: (0..<count).map { work("w\($0)", artist: "Same") }, preferences: prefs(), ratings: Ratings()), changes: 40)
        #expect(shown.count == 40)
        #expect(Set(shown.map(\.id)).count == count)
        if count > 1 { #expect(zip(shown, shown.dropFirst()).allSatisfy { $0.id != $1.id }, "the same painting twice running") }
    }

    @Test func nothing() { #expect(run(Rotation(works: [work("w", ["b"])], preferences: prefs(), ratings: Ratings()), changes: 3).isEmpty) }

    @Test func paintingsRestBeforeReturning() {
        let shown = run(Rotation(works: (0..<100).map { work("w\($0)") }, preferences: prefs(), ratings: Ratings()), changes: 2000).map(\.id)
        var last: [String: Int] = [:], shortest = Int.max
        for (i, id) in shown.enumerated() { if let l = last[id] { shortest = min(shortest, i - l) }; last[id] = i }
        #expect(shortest >= 50)
    }

    @Test(arguments: [(RatingInfluence.off, 0.8...1.25), (.gentle, 2.0...4.0), (.strong, 4.0...12.0)])
    func favouritesComeRoundMoreOften(influence: RatingInfluence, expected: ClosedRange<Double>) {
        var ratings = Ratings(); for i in 0..<100 { ratings.setStars(i < 10 ? 5 : 3, for: "w\(i)") }
        let shown = run(Rotation(works: (0..<100).map { work("w\($0)") }, preferences: prefs { $0.ratingInfluence = influence }, ratings: ratings), changes: 20000)
        let loved = Set((0..<10).map { "w\($0)" }), n = Double(shown.filter { loved.contains($0.id) }.count)
        let ratio = (n / 10) / ((20000 - n) / 90)
        #expect(expected.contains(ratio), "5-star works came round \(ratio) times as often as 3-star ones")
    }

    @Test func sameArtistRarelyTwiceRunning() {
        let works = (0..<60).map { work("w\($0)", artist: "Artist \($0 % 6)") }
        let artist = Dictionary(uniqueKeysWithValues: works.map { ($0.id, $0.artist) })
        let shown = run(Rotation(works: works, preferences: prefs(), ratings: Ratings()), changes: 3000)
        let repeats = zip(shown, shown.dropFirst()).filter { artist[$0.id] == artist[$1.id] }.count
        #expect(Double(repeats) / 3000 < 0.06, "chance alone would give 0.17")
    }

    @Test func timeOfDayIsRespected() {
        let works = DayPeriod.allCases.flatMap { p in (0..<12).map { work("\(p.rawValue)\($0)", times: [p]) } }
        let oxford = Place(name: "Oxford", latitude: 51.75, longitude: -1.26)
        let r = Rotation(works: works, preferences: prefs { $0.matchTimeOfDay = true; $0.place = oxford }, ratings: Ratings())
        for (id, at) in run(r, changes: 500) { #expect(id.hasPrefix(Sun.period(at: at, place: oxford, in: .gmt).rawValue)) }
    }

    @Test func thinTimeOfDayBorrowsInsteadOfSticking() {
        let works = [work("only-dawn", times: [.dawn])] + (0..<20).map { work("day\($0)", times: [.day]) }
        let r = Rotation(works: works, preferences: prefs { $0.matchTimeOfDay = true; $0.place = Place(name: "", latitude: 0, longitude: 0) }, ratings: Ratings())
        #expect(Set(run(r, changes: 400).map(\.id)).count == 21)
    }
}

struct WhenItChanges {
    static let zones = ["Europe/London", "America/Los_Angeles", "Asia/Kolkata", "Australia/Lord_Howe"].map { TimeZone(identifier: $0)! }

    /// Walks two years, across every clock change, for each interval.
    @Test(arguments: Preferences.intervals, zones) func changesFallOnRoundTimes(minutes: Int, zone: TimeZone) {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        let p = prefs { $0.intervalMinutes = minutes }
        var at = cal.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 9, minute: 7))!
        let end = cal.date(byAdding: .day, value: minutes < 60 ? 330 : 730, to: at)!
        var odd = 0, steps = 0
        while at < end {
            let next = Rotation.nextChange(after: at, preferences: p, in: zone); steps += 1
            #expect(next > at && next.timeIntervalSince(at) <= Double(minutes) * 60 + 3700, "\(at) → \(next)")
            if next <= at { return }
            let c = cal.dateComponents([.hour, .minute], from: next)
            if (c.hour! * 60 + c.minute!) % minutes != 0 { odd += 1 }
            at = next
        }
        #expect(odd <= 8, "\(odd) of \(steps) changes fell off the round times; only clock changes may do that")
    }

    @Test(arguments: [(0, 480), (1320, 420), (600, 600)]) func quietHoursHoldOnePainting(start: Int, end: Int) {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = .gmt
        let p = prefs { $0.quietHours = true; $0.quietStart = start; $0.quietEnd = end; $0.intervalMinutes = 30 }
        var at = cal.date(from: DateComponents(year: 2026, month: 5, day: 1, hour: 12))!, minutes: Set<Int> = []
        for _ in 0..<200 {
            at = Rotation.nextChange(after: at, preferences: p, in: .gmt)
            let c = cal.dateComponents([.hour, .minute], from: at); minutes.insert(c.hour! * 60 + c.minute!)
        }
        let expected = stride(from: 0, to: 1440, by: 30).filter { m in
            if start == end { return true }
            return start < end ? !(m > start && m < end) : !(m > start || m < end)
        }
        #expect(minutes == Set(expected))
    }
}

struct Daylight {
    // Published times for Oxford, to the minute.
    @Test(arguments: [("2026-06-21", "04:46", "21:26"), ("2026-12-21", "08:10", "15:56"), ("2026-03-20", "06:09", "18:18")])
    func oxford(day: String, rise: String, set: String) throws {
        let zone = TimeZone(identifier: "Europe/London")!, f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.timeZone = zone; f.dateFormat = "yyyy-MM-dd HH:mm"
        let sun = try #require(Sun.times(on: f.date(from: day + " 12:00")!, at: Place(name: "Oxford", latitude: 51.75, longitude: -1.26), in: zone))
        #expect(abs(sun.rise.timeIntervalSince(f.date(from: "\(day) \(rise)")!)) < 300)
        #expect(abs(sun.set.timeIntervalSince(f.date(from: "\(day) \(set)")!)) < 300)
    }

    @Test func everyCityHasAllFourPeriodsAtTheEquinoxInItsOwnZone() {
        for (place, zones) in Place.cities {
            guard let zone = zones.first.flatMap(TimeZone.init(identifier:)) else { continue }
            var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
            let midnight = cal.date(from: DateComponents(year: 2026, month: 3, day: 20))!
            let periods = (0..<48).map { Sun.period(at: midnight.addingTimeInterval(Double($0) * 1800), place: place, in: zone) }
            #expect(Set(periods) == Set(DayPeriod.allCases), "\(place.name)")
            #expect(periods[25] == .day && periods[2] == .night, "\(place.name): wrong side of the world?")
        }
    }

    @Test func polarDayFallsBackToTheClock() {
        let tromso = Place(name: "Tromsø", latitude: 69.65, longitude: 18.96), june = Date(timeIntervalSince1970: 1_782_000_000)
        #expect(Sun.times(on: june, at: tromso, in: .gmt) == nil)
        #expect(Set((0..<24).map { Sun.period(at: june.addingTimeInterval(Double($0) * 3600), place: tromso, in: .gmt) }).count == 4)
    }
}

struct RatingScores {
    @Test func picksMoveScoresWithinReason() {
        var r = Ratings(); for id in ["a", "b", "c"] { r.setStars(4, for: id) }
        r.comparisons = [Comparison(left: "a", right: "b", result: 1), Comparison(left: "c", right: "a", result: 0), Comparison(left: "b", right: "c", result: 0.5)]
        let s = Scores(r)
        #expect(s.score("a") > 4 && s.score("b") < 4 && s.score("c") < 4 && s.score("a") <= 5.5)
        #expect(abs(s.score("b") - s.score("c")) < 0.01)
        #expect(s.score("never seen") == 3)
    }

    @Test func choosingTheSameStarAgainOrShowingAgainClearsTheRecord() {
        var r = Ratings(); r.setStars(4, for: "a"); r.setStars(nil, for: "a"); r.setHidden(true, for: "b"); r.setHidden(false, for: "b")
        #expect(r.works.isEmpty)
    }

    @Test func pairsAreCloseCallsAndNotRepeated() throws {
        var r = Ratings(); for i in 0..<20 { r.setStars(i < 10 ? 1 : 5, for: "w\(i)") }
        var rng = Seeded(3)
        for _ in 0..<20 {
            let (a, b) = try #require(Scores(r).nextPair(from: (0..<20).map { "w\($0)" }, avoiding: r.comparisons, using: &rng))
            #expect(r.stars(a) == r.stars(b), "a 5 against a 1 teaches nothing")
            #expect(!r.comparisons.contains { Set([$0.left, $0.right]) == Set([a, b]) })
            r.comparisons.append(Comparison(left: a, right: b, result: 1))
        }
    }
}

struct Choosing {
    @Test func thereIsStillSomethingToRateWhenOnlyFavouritesAreShown() {
        var ratings = Ratings(); ratings.setStars(5, for: "a"); ratings.setHidden(true, for: "b")
        let r = Rotation(works: ["a", "b", "c"].map { work($0) } + [work("d", ["other"])], preferences: prefs { $0.minimumStars = 4 }, ratings: ratings)
        #expect(r.pool.map(\.id) == ["a"] && r.candidates.map(\.id) == ["a", "c"])
    }

    @Test func unwelcomeMeansHiddenOrOneStar() {
        var ratings = Ratings(); ratings.setStars(1, for: "a"); ratings.setHidden(true, for: "b"); ratings.setStars(2, for: "c")
        func unwelcome(_ hide: Bool) -> [String] { let r = Rotation(works: [], preferences: prefs { $0.hideOneStar = hide }, ratings: ratings); return ["a", "b", "c", "d"].filter(r.isUnwelcome) }
        #expect(unwelcome(true) == ["a", "b"] && unwelcome(false) == ["b"])
    }

    @Test func aPaintingIsAllowedOnlyAtItsTimeOfDay() {
        let works = (0..<10).map { work("day\($0)", times: [.day]) } + (0..<10).map { work("night\($0)", times: [.night]) }
        let r = Rotation(works: works, preferences: prefs { $0.matchTimeOfDay = true }, ratings: Ratings())
        let noon = Date(timeIntervalSince1970: 1_800_014_400), midnight = noon.addingTimeInterval(43200)   // 12:00 and 00:00 GMT
        #expect(r.allows("day0", at: noon, in: .gmt) && !r.allows("night0", at: noon, in: .gmt) && r.allows("night0", at: midnight, in: .gmt) && !r.allows("day0", at: midnight, in: .gmt))
    }
}
