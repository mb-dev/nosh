import MapKit
import NoshCore

extension Coordinate {
    init(_ location: CLLocation) { self.init(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude) }
    var map: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

/// Apple Maps search. Results are for showing: only the place ID is ever
/// written to a file (Apple Developer Program License, Attachment 6).
@MainActor
enum AppleSearch {
    struct Area: Equatable {
        var name: String
        var region: MKCoordinateRegion
        static func == (a: Self, b: Self) -> Bool { a.name == b.name }
    }

    private static var food: MKPointOfInterestFilter {
        MKPointOfInterestFilter(including: [.restaurant, .cafe, .bakery, .brewery, .winery, .distillery, .nightlife, .foodMarket])
    }

    static func nearby(_ center: Coordinate, meters: Double = 800) async throws -> [MKMapItem] {
        let request = MKLocalPointsOfInterestRequest(center: center.map, radius: meters)
        request.pointOfInterestFilter = food
        return try await MKLocalSearch(request: request).start().mapItems
            .sorted { Match.distance(Coordinate($0.location), center) < Match.distance(Coordinate($1.location), center) }
    }

    static func restaurants(_ text: String, in region: MKCoordinateRegion?) async throws -> [MKMapItem] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        request.resultTypes = .pointOfInterest
        request.pointOfInterestFilter = food
        if let region { request.region = region }
        return try await items(request)
    }

    static func areas(_ text: String) async throws -> [Area] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        request.resultTypes = .address
        let response = try await MKLocalSearch(request: request).start()
        return response.mapItems.map { item in
            let region = response.mapItems.count == 1 ? response.boundingRegion : around(Coordinate(item.location))
            return Area(name: item.name ?? text, region: region)
        }
    }

    static func around(_ center: Coordinate, meters: Double = 8000) -> MKCoordinateRegion {
        MKCoordinateRegion(center: center.map, latitudinalMeters: meters, longitudinalMeters: meters)
    }

    /// Where Apple says a saved place is now. Held in memory only.
    static func location(of appleID: String) async -> Coordinate? {
        guard let id = MKMapItem.Identifier(rawValue: appleID),
              let item = try? await MKMapItemRequest(mapItemIdentifier: id).mapItem else { return nil }
        return Coordinate(item.location)
    }

    private static func items(_ request: MKLocalSearch.Request) async throws -> [MKMapItem] {
        do {
            return try await MKLocalSearch(request: request).start().mapItems
        } catch let error as MKError where error.code == .placemarkNotFound {
            return []
        }
    }
}

/// A restaurant that can be saved, from Apple Maps or the bundled list.
struct Listing: Identifiable, Hashable {
    let id: String
    let name: String
    let address, kind, appleID: String?
    let appleIDs: Set<String>
    let coordinate: Coordinate?
    /// Set when the listing itself may be written to a file.
    let details: PlaceDetails?

    @MainActor init(_ item: MKMapItem) {
        name = item.name ?? "Unnamed"
        address = item.address?.shortAddress ?? item.address?.fullAddress
        kind = item.kind
        appleID = item.identifier?.rawValue
        appleIDs = Set(([item.identifier].compactMap { $0 } + item.alternateIdentifiers).map(\.rawValue))
        coordinate = Coordinate(item.location)
        details = nil
        id = appleID ?? "\(name)|\(item.location.coordinate.latitude)|\(item.location.coordinate.longitude)"
    }

    init(_ details: PlaceDetails) {
        name = details.name
        address = details.address
        kind = details.cuisine
        appleID = nil
        appleIDs = []
        coordinate = details.coordinate
        self.details = details
        id = "\(details.name)|\(details.address ?? "")|\(details.coordinate.debugDescription)"
    }
}

extension MKMapItem {
    var kind: String? {
        switch pointOfInterestCategory {
        case .cafe: "Cafe"
        case .bakery: "Bakery"
        case .brewery: "Brewery"
        case .winery: "Winery"
        case .distillery: "Distillery"
        case .nightlife: "Bar"
        case .foodMarket: "Market"
        case .restaurant: "Restaurant"
        default: nil
        }
    }
}
