import Foundation

/// Looks up a restaurant the bundled places don't have, through Nominatim.
///
/// Follows https://operations.osmfoundation.org/policies/nominatim/: one
/// request a second at most, only when the owner asks, never while typing, a
/// User-Agent naming the app, cached replies, and a server that can be changed
/// in Settings.
public actor OpenStreetMap {
    public static let publicServer = "https://nominatim.openstreetmap.org"

    private var cache: [URL: [PlaceDetails]] = [:]
    private var nextSlot = Date.distantPast

    public init() {}

    /// Restaurants named like `name` within roughly 20 km of `center`, best first.
    public func search(_ name: String, near center: Coordinate, server: String = publicServer) async throws -> [PlaceDetails] {
        // Rounded, so the service learns the city and not where the phone is.
        let latitude = (center.latitude * 10).rounded() / 10, longitude = (center.longitude * 10).rounded() / 10
        var parts = URLComponents(string: server.trimmed)
        let folder = parts?.path ?? ""
        parts?.path = folder.trimmingSuffix("/") + "/search"
        parts?.queryItems = [
            .init(name: "q", value: name), .init(name: "format", value: "jsonv2"), .init(name: "layer", value: "poi"),
            .init(name: "addressdetails", value: "1"), .init(name: "extratags", value: "1"), .init(name: "limit", value: "10"),
            .init(name: "viewbox", value: String(format: "%.1f,%.1f,%.1f,%.1f", longitude - 0.3, latitude + 0.2, longitude + 0.3, latitude - 0.2)),
            .init(name: "bounded", value: "1"),
        ]
        guard let url = parts?.url else { throw URLError(.badURL) }
        if let known = cache[url] { return known }

        let start = max(nextSlot, .now)
        nextSlot = start.addingTimeInterval(1.1)
        try await Task.sleep(for: .seconds(max(0, start.timeIntervalSinceNow)))
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("Nosh/1.0 (iOS restaurant list)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let found = try Self.read(data)
        cache[url] = found
        return found
    }

    static func read(_ data: Data) throws -> [PlaceDetails] {
        struct Item: Decodable {
            var osm_type: String?
            var osm_id: Int?
            var lat, lon: String
            var name: String?
            var category, type: String?
            var address: [String: String]?
            var extratags: [String: String]?
        }
        let food: Set = ["restaurant", "cafe", "bar", "pub", "fast_food", "ice_cream", "food_court", "biergarten", "nightclub"]
        return try JSONDecoder().decode([Item].self, from: data).compactMap { item in
            let isFood = item.category == "amenity" && food.contains(item.type ?? "") || item.category == "shop" || item.category == "craft"
            guard isFood, let name = item.name.nonEmpty, let latitude = Double(item.lat), let longitude = Double(item.lon) else { return nil }
            let address = item.address ?? [:], tags = item.extratags ?? [:]
            func first(_ keys: String...) -> String? { keys.lazy.compactMap { address[$0] }.first }
            let city = first("city", "town", "village", "municipality")
            let street = [address["house_number"], address["road"]].compactMap { $0 }.joined(separator: " ")
            let region = [address["state"], address["postcode"]].compactMap { $0 }.joined(separator: " ")
            let lines = [street, city ?? "", region].filter { !$0.isEmpty }
            let cuisine = tags["cuisine"]?.split(separator: ";").first.map { $0.replacingOccurrences(of: "_", with: " ").trimmed.capitalized }
            return PlaceDetails(name: name, address: street.isEmpty ? nil : lines.joined(separator: ", "),
                                area: first("neighbourhood", "suburb", "quarter") ?? city,
                                phone: tags["phone"] ?? tags["contact:phone"], website: tags["website"] ?? tags["contact:website"],
                                cuisine: cuisine, source: item.osm_type.flatMap { type in item.osm_id.map { .openStreetMap("\(type)/\($0)") } },
                                coordinate: Coordinate(latitude: latitude, longitude: longitude))
        }
    }
}

private extension String {
    func trimmingSuffix(_ suffix: String) -> String { hasSuffix(suffix) ? String(dropLast(suffix.count)) : self }
}
