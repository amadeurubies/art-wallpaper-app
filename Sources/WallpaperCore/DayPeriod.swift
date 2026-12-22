import Foundation

public enum DayPeriod: String, Codable, CaseIterable, Sendable { case dawn, day, dusk, night }

public struct Place: Codable, Equatable, Hashable, Sendable {
    public var name: String
    public var latitude, longitude: Double
    public init(name: String, latitude: Double, longitude: Double) { self.name = name; self.latitude = latitude; self.longitude = longitude }

    /// Cities offered in Settings, with the time zones they stand for. The app never asks for the Mac's location.
    public static let cities: [(place: Place, zones: [String])] = [
        ("Oxford", 51.75, -1.26, []), ("London", 51.51, -0.13, ["Europe/London"]), ("Edinburgh", 55.95, -3.19, []),
        ("Dublin", 53.35, -6.26, ["Europe/Dublin"]), ("Lisbon", 38.72, -9.14, ["Europe/Lisbon"]), ("Madrid", 40.42, -3.70, ["Europe/Madrid"]),
        ("Barcelona", 41.39, 2.17, []), ("Paris", 48.86, 2.35, ["Europe/Paris"]), ("Amsterdam", 52.37, 4.90, ["Europe/Amsterdam", "Europe/Brussels"]),
        ("Berlin", 52.52, 13.41, ["Europe/Berlin"]), ("Zürich", 47.38, 8.54, ["Europe/Zurich"]), ("Rome", 41.90, 12.50, ["Europe/Rome"]),
        ("Vienna", 48.21, 16.37, ["Europe/Vienna", "Europe/Budapest", "Europe/Prague"]), ("Copenhagen", 55.68, 12.57, ["Europe/Copenhagen"]),
        ("Stockholm", 59.33, 18.07, ["Europe/Stockholm"]), ("Oslo", 59.91, 10.75, ["Europe/Oslo"]), ("Helsinki", 60.17, 24.94, ["Europe/Helsinki"]),
        ("Warsaw", 52.23, 21.01, ["Europe/Warsaw"]), ("Athens", 37.98, 23.73, ["Europe/Athens"]), ("Istanbul", 41.01, 28.98, ["Europe/Istanbul"]),
        ("Kyiv", 50.45, 30.52, ["Europe/Kiev", "Europe/Kyiv"]), ("Moscow", 55.76, 37.62, ["Europe/Moscow"]), ("Tel Aviv", 32.09, 34.78, ["Asia/Jerusalem"]),
        ("Cairo", 30.04, 31.24, ["Africa/Cairo"]), ("Lagos", 6.52, 3.38, ["Africa/Lagos"]), ("Nairobi", -1.29, 36.82, ["Africa/Nairobi"]),
        ("Cape Town", -33.92, 18.42, ["Africa/Johannesburg"]), ("Dubai", 25.20, 55.27, ["Asia/Dubai"]), ("Karachi", 24.86, 67.00, ["Asia/Karachi"]),
        ("Delhi", 28.61, 77.21, ["Asia/Kolkata", "Asia/Calcutta"]), ("Dhaka", 23.81, 90.41, ["Asia/Dhaka"]), ("Bangkok", 13.76, 100.50, ["Asia/Bangkok"]),
        ("Singapore", 1.35, 103.82, ["Asia/Singapore", "Asia/Kuala_Lumpur"]), ("Jakarta", -6.21, 106.85, ["Asia/Jakarta"]),
        ("Hong Kong", 22.32, 114.17, ["Asia/Hong_Kong"]), ("Shanghai", 31.23, 121.47, ["Asia/Shanghai"]), ("Taipei", 25.03, 121.57, ["Asia/Taipei"]),
        ("Seoul", 37.57, 126.98, ["Asia/Seoul"]), ("Tokyo", 35.68, 139.69, ["Asia/Tokyo"]), ("Perth", -31.95, 115.86, ["Australia/Perth"]),
        ("Sydney", -33.87, 151.21, ["Australia/Sydney", "Australia/Canberra"]), ("Melbourne", -37.81, 144.96, ["Australia/Melbourne"]),
        ("Auckland", -36.85, 174.76, ["Pacific/Auckland"]), ("Honolulu", 21.31, -157.86, ["Pacific/Honolulu"]),
        ("Los Angeles", 34.05, -118.24, ["America/Los_Angeles"]), ("San Francisco", 37.77, -122.42, []), ("Vancouver", 49.28, -123.12, ["America/Vancouver"]),
        ("Denver", 39.74, -104.99, ["America/Denver"]), ("Chicago", 41.88, -87.63, ["America/Chicago"]), ("Mexico City", 19.43, -99.13, ["America/Mexico_City"]),
        ("Toronto", 43.65, -79.38, ["America/Toronto"]), ("New York", 40.71, -74.01, ["America/New_York"]), ("Bogotá", 4.71, -74.07, ["America/Bogota"]),
        ("São Paulo", -23.55, -46.63, ["America/Sao_Paulo"]), ("Buenos Aires", -34.60, -58.38, ["America/Argentina/Buenos_Aires", "America/Buenos_Aires"]),
    ].map { (Place(name: $0.0, latitude: $0.1, longitude: $0.2), $0.3) }

    public static func forCurrentTimeZone(_ zone: TimeZone = .current) -> Place {
        cities.first { $0.zones.contains(zone.identifier) }?.place ?? cities[0].place
    }
}

public enum Sun {
    /// Sunrise and sunset around local noon of the given day, or nil when the sun doesn't rise or set.
    /// The standard low-precision formula: within a few minutes, which is plenty for choosing a picture.
    public static func times(on date: Date, at place: Place, in zone: TimeZone = .current) -> (rise: Date, noon: Date, set: Date)? {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        let midday = cal.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
        let rad = Double.pi / 180, julian = midday.timeIntervalSince1970 / 86400 + 2440587.5
        let n = (julian - 2451545.0009 + place.longitude / 360).rounded()
        let mean = n + 2451545.0009 - place.longitude / 360
        let anomaly = (357.5291 + 0.98560028 * (mean - 2451545)).truncatingRemainder(dividingBy: 360)
        let centre = 1.9148 * sin(anomaly * rad) + 0.02 * sin(2 * anomaly * rad) + 0.0003 * sin(3 * anomaly * rad)
        let longitude = (anomaly + centre + 180 + 102.9372).truncatingRemainder(dividingBy: 360)
        let transit = mean + 0.0053 * sin(anomaly * rad) - 0.0069 * sin(2 * longitude * rad)
        let sinDec = sin(longitude * rad) * sin(23.44 * rad), cosDec = cos(asin(sinDec))
        let cosHour = (sin(-0.833 * rad) - sin(place.latitude * rad) * sinDec) / (cos(place.latitude * rad) * cosDec)
        guard abs(cosHour) <= 1 else { return nil }
        let half = acos(cosHour) / rad / 360
        let day = { (j: Double) in Date(timeIntervalSince1970: (j - 2440587.5) * 86400) }
        return (day(transit - half), day(transit), day(transit + half))
    }

    /// Dawn runs from 45 minutes before sunrise to 2 hours after; dusk from 90 minutes before sunset to 45 minutes after.
    public static func period(at date: Date, place: Place, in zone: TimeZone = .current) -> DayPeriod {
        guard let sun = times(on: date, at: place, in: zone) else {
            var cal = Calendar(identifier: .gregorian); cal.timeZone = zone   // polar day or night: go by the clock
            switch cal.component(.hour, from: date) { case 6..<9: return .dawn; case 9..<17: return .day; case 17..<21: return .dusk; default: return .night }
        }
        let dawnEnd = min(sun.rise.addingTimeInterval(2 * 3600), sun.noon), duskStart = max(sun.set.addingTimeInterval(-90 * 60), sun.noon)
        if date < sun.rise.addingTimeInterval(-45 * 60) || date >= sun.set.addingTimeInterval(45 * 60) { return .night }
        if date < dawnEnd { return .dawn }
        return date < duskStart ? .day : .dusk
    }
}
