import Foundation

/// The Overture Maps restaurants bundled with the app (scripts/update-places.py),
/// searched on the phone to fill in a saved place's address and location.
public actor PlaceIndex {
    private let url: URL
    private var rows: [(key: String, line: Substring)]?

    public init(url: URL) { self.url = url }

    /// Places that could be `name`, best first. `center` limits it to a city.
    public func search(_ name: String, near center: Coordinate?, limit: Int = 8) -> [PlaceDetails] {
        let wanted = Match.key(name)
        guard wanted.count > 1 else { return [] }
        return Match.rank(name, near: center, load().lazy.filter { $0.key.contains(wanted) || wanted.contains($0.key) || Match.isClose($0.key, wanted) }
            .compactMap { Self.read($0.line) }, within: 40_000, limit: limit)
    }

    /// Every bundled place within `meters`, nearest first.
    public func nearby(_ center: Coordinate, within meters: Double, limit: Int = 60) -> [PlaceDetails] {
        load().compactMap { row -> (PlaceDetails, Double)? in
            guard let place = Self.read(row.line), let spot = place.coordinate else { return nil }
            let away = Match.distance(spot, center)
            return away <= meters ? (place, away) : nil
        }.sorted { $0.1 < $1.1 }.prefix(limit).map(\.0)
    }

    private func load() -> [(key: String, line: Substring)] {
        if let rows { return rows }
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let loaded = text.split(separator: "\n").compactMap { line -> (key: String, line: Substring)? in
            let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { return nil }
            let key = Match.key(String(parts[1]))
            return key.count > 1 ? (key, line) : nil
        }
        rows = loaded
        return loaded
    }

    private static func read(_ line: Substring) -> PlaceDetails? {
        let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 9, let latitude = Double(parts[7]), let longitude = Double(parts[8]) else { return nil }
        func some(_ index: Int) -> String? { parts[index].isEmpty ? nil : parts[index] }
        return PlaceDetails(name: parts[1], address: some(2), area: some(3), phone: some(4), website: some(5), cuisine: some(6),
                            source: .overture(parts[0]), coordinate: Coordinate(latitude: latitude, longitude: longitude))
    }
}

/// Decides when two listings are the same restaurant.
public enum Match {
    /// Letters and digits only, without words listings add or drop at will.
    static func key(_ name: String) -> String {
        let filler: Set = ["restaurant", "cafe", "the", "bar", "and", "lounge", "llc", "inc"]
        let words = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).filter { !"'’`".contains($0) }
            .split { !$0.isLetter && !$0.isNumber }
        let kept = words.filter { !filler.contains(String($0)) }
        return (kept.isEmpty ? words : kept).joined()
    }

    public static func sameName(_ a: String, _ b: String) -> Bool { !key(a).isEmpty && key(a) == key(b) }

    /// One letter added, dropped or changed, as in "Pim's Kettle" and "Pim Kettle".
    static func isClose(_ a: String, _ b: String) -> Bool {
        guard min(a.count, b.count) >= 5, abs(a.count - b.count) <= 1 else { return false }
        let start = a.commonPrefix(with: b).count
        let end = zip(a.dropFirst(start).reversed(), b.dropFirst(start).reversed()).prefix { $0 == $1 }.count
        return max(a.count, b.count) - start - end <= 1
    }

    static func rank(_ name: String, near center: Coordinate?, _ options: some Sequence<PlaceDetails>, within limit: Double, limit count: Int) -> [PlaceDetails] {
        let wanted = key(name)
        return options.compactMap { place -> (PlaceDetails, Int, Double)? in
            let away = center.flatMap { center in place.coordinate.map { distance($0, center) } } ?? 0
            let other = key(place.name)
            let score = other == wanted ? 0 : isClose(other, wanted) ? 1 : other.hasPrefix(wanted) || wanted.hasPrefix(other) ? 2 : 3
            return away <= limit ? (place, away < 15_000 ? score : score + 4, away) : nil      // this city first
        }.sorted { ($0.1, $0.2) < ($1.1, $1.2) }.prefix(count).map(\.0)
    }

    /// The option that is surely this restaurant, or nil when a person should
    /// choose. Knowing the spot allows a looser name; without it the name must
    /// be the same and the only one in the city around `center`.
    public static func sure(_ name: String, at spot: Coordinate?, near center: Coordinate?, in options: [PlaceDetails]) -> PlaceDetails? {
        let wanted = key(name)
        guard let spot else {
            let same = options.filter { key($0.name) == wanted }
            guard same.count == 1, let center, let found = same[0].coordinate, distance(found, center) < 15_000 else { return nil }
            return same[0]
        }
        return options.compactMap { place -> (PlaceDetails, Double)? in
            guard let coordinate = place.coordinate else { return nil }
            let away = distance(coordinate, spot), other = key(place.name)
            let same = other == wanted && away < 300
            let similar = away < 120 && min(other.count, wanted.count) >= 3 && (isClose(other, wanted) || other.hasPrefix(wanted) || wanted.hasPrefix(other))
            return same || similar ? (place, away) : nil
        }.min { $0.1 < $1.1 }?.0
    }

    /// Metres, on a flat approximation that is fine across a city.
    public static func distance(_ a: Coordinate, _ b: Coordinate) -> Double {
        let y = (a.latitude - b.latitude) * 111_320
        let x = (a.longitude - b.longitude) * 111_320 * cos(a.latitude * .pi / 180)
        return (x * x + y * y).squareRoot()
    }
}
