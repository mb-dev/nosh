import Foundation

public enum PlaceStatus: String, CaseIterable, Sendable {
    case wantToTry = "want_to_try"
    case beenThere = "been_there"

    public var label: String { self == .wantToTry ? "Want to try" : "Been there" }

    /// Forgiving about spelling, since people and bots edit these by hand.
    init?(text: String) {
        switch text.lowercased().filter(\.isLetter) {
        case "wanttotry", "totry", "want", "wishlist", "wanttogo": self = .wantToTry
        case "beenthere", "been", "visited", "tried": self = .beenThere
        default: return nil
        }
    }
}

public struct Coordinate: Hashable, Sendable {
    public var latitude, longitude: Double
    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// Where saved details came from. The credit each asks for hangs off this.
public enum PlaceSource: Hashable, Sendable {
    case overture(String)
    case openStreetMap(String)          // "node/123"
}

/// Details that may be written to a file. They come from open data or the
/// owner. Apple's terms allow keeping only the place ID from an Apple search.
public struct PlaceDetails: Equatable, Hashable, Sendable {
    public var name: String
    public var address, area, phone, website, cuisine, appleID: String?
    public var source: PlaceSource?
    public var coordinate: Coordinate?

    public init(name: String, address: String? = nil, area: String? = nil, phone: String? = nil, website: String? = nil,
                cuisine: String? = nil, appleID: String? = nil, source: PlaceSource? = nil, coordinate: Coordinate? = nil) {
        self.name = name
        self.address = address
        self.area = area
        self.phone = phone
        self.website = website
        self.cuisine = cuisine
        self.appleID = appleID
        self.source = source
        self.coordinate = coordinate
    }
}

/// The text of one restaurant file, and the edits the app makes to it.
public struct PlaceFile: Equatable, Sendable {
    public private(set) var text: String

    public init(text: String) { self.text = text }

    public init(new found: PlaceDetails, status: PlaceStatus?, id: UUID = UUID()) {
        var front = Frontmatter(yaml: "")
        front.set("id", lines: ["id: \(id.uuidString.lowercased())"])
        front.set("schema_version", lines: ["schema_version: 1"])
        front.set("name", found.name)
        front.fill(from: found)
        if let status { front.set("status", lines: ["status: \(status.rawValue)"]) }
        front.set("lists", lines: ["lists: []"])
        front.set("tags", lines: ["tags: []"])
        text = Self.assemble(front, body: "## Overview\n\n## Visits\n")
    }

    /// Splits as the server's parser (gray-matter) does. Works on `\n` text.
    var parts: (front: Frontmatter, body: String) {
        var text = text.replacingOccurrences(of: "\r\n", with: "\n")
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        guard text.hasPrefix("---"), !text.hasPrefix("----"), let open = text.firstIndex(of: "\n") else {
            return (Frontmatter(yaml: ""), text)
        }
        guard let close = text.range(of: "\n---", range: open..<text.endIndex) else {
            return (Frontmatter(yaml: String(text[text.index(after: open)...])), "")
        }
        let yaml = close.lowerBound == open ? "" : String(text[text.index(after: open)..<close.lowerBound])
        var body = text[close.upperBound...]
        if body.hasPrefix("\n") { body.removeFirst() }
        return (Frontmatter(yaml: yaml), String(body))
    }

    static func assemble(_ front: Frontmatter, body: String) -> String {
        let body = body.isEmpty || body.hasSuffix("\n") ? body : body + "\n"
        return front.blocks.isEmpty ? body : "---\n\(front.yaml)\n---\n\(body)"
    }

    /// Applies an edit, unless the frontmatter is broken: rewriting that could
    /// destroy it.
    private mutating func edit(_ change: (inout Frontmatter, inout String) -> Void) {
        var (front, body) = parts
        guard front.isEditable else { return }
        let before = (front, body)
        change(&front, &body)
        if front != before.0 || body != before.1 { text = Self.assemble(front, body: body) }
    }

    public mutating func setStatus(_ status: PlaceStatus?) {
        edit { front, _ in front.set("status", lines: status.map { ["status: \($0.rawValue)"] }) }
    }

    public mutating func setRating(_ rating: Double?) { edit { front, _ in front.set("rating", rating) } }

    public mutating func setNotes(_ notes: String) { edit { $1 = Body.settingNotes(notes, in: $1) } }

    /// Having a visit means having been there.
    public mutating func addVisit(_ visit: Visit) {
        edit { front, body in
            body = Body.appending(visit, to: body)
            front.set("status", lines: ["status: \(PlaceStatus.beenThere.rawValue)"])
        }
    }

    public mutating func replaceVisit(at index: Int, with visit: Visit) {
        edit { $1 = Body.replacing(visit: index, with: visit, in: $1) }
    }

    public mutating func removeVisit(at index: Int) { edit { $1 = Body.removing(visit: index, in: $1) } }

    /// Puts a place on the map, keeping any address, phone or area it already has.
    /// `replacing` is for a listing the owner chose over the current one.
    public mutating func locate(_ found: PlaceDetails, replacing: Bool = false) {
        edit { front, _ in
            if replacing { for key in ["address", "phone", "website"] { front.set(key, lines: nil) } }
            front.fill(from: found)
        }
    }

    /// A pin the owner dropped replaces whatever location was there.
    public mutating func pin(_ coordinate: Coordinate) {
        edit { front, _ in
            front.set(coordinate)
            front.setPlaceIDs(front.strings(in: "place_ids").filter { $0.key != "osm" && $0.key != "overture" })
        }
    }
}

private extension Frontmatter {
    mutating func fill(from found: PlaceDetails) {
        func missing(_ key: String, _ value: String?) -> String? { string(key) == nil ? value.nonEmpty : nil }
        if let address = missing("address", found.address) { set("address", address) }
        if let area = missing("suburb", found.area) { set("suburb", area) }
        if let coordinate = found.coordinate { set(coordinate) }
        if let phone = missing("phone", found.phone) { set("phone", phone) }
        if let website = missing("website", found.website) { set("website", website) }
        if strings("cuisine").isEmpty, let cuisine = found.cuisine.nonEmpty {
            set("cuisine", lines: ["cuisine:", "  - \(Self.scalar(cuisine))"])
        }
        var ids = strings(in: "place_ids")
        ids["apple"] = found.appleID ?? ids["apple"]
        switch found.source {
        case .overture(let id): ids["overture"] = id; ids["osm"] = nil
        case .openStreetMap(let id): ids["osm"] = id; ids["overture"] = nil
        case nil: break
        }
        setPlaceIDs(ids)
    }

    mutating func set(_ coordinate: Coordinate) {
        set("lat", coordinate.latitude)
        set("lng", coordinate.longitude)
    }

    mutating func setPlaceIDs(_ ids: [String: String]) {
        guard ids != strings(in: "place_ids") else { return }
        set("place_ids", lines: ids.isEmpty ? nil : ["place_ids:"] + ids.sorted { $0.key < $1.key }.map { "  \($0.key): \(Self.scalar($0.value))" })
    }
}

/// A restaurant as the app shows it.
public struct Place: Identifiable, Equatable, Sendable {
    public let path: String
    public var id: String { path }
    public let file: PlaceFile
    public let name: String
    public let area, address, phone, website, appleID: String?
    public let source: PlaceSource?
    public let cuisine: [String]
    public let priceLevel: Int?
    public let coordinate: Coordinate?
    public let status: PlaceStatus?
    public let rating: Double?
    public let notes: String
    /// In file order, which is what the visit edits count by.
    public let visits: [Visit]
    /// False when the frontmatter can't be read; the app then only shows it.
    public let isEditable: Bool
    let uuid: String?

    public init(path: String, file: PlaceFile) {
        let (front, body) = file.parts
        self.path = path
        self.file = file
        let fileName = (path as NSString).lastPathComponent
        name = front.string("name") ?? (fileName.hasSuffix(".md") ? String(fileName.dropLast(3)) : fileName)
        area = front.string("suburb")
        address = front.string("address")
        phone = front.string("phone")
        website = front.string("website")
        let ids = front.strings(in: "place_ids")
        appleID = ids["apple"]
        source = ids["overture"].map(PlaceSource.overture) ?? ids["osm"].map(PlaceSource.openStreetMap)
        cuisine = front.strings("cuisine")
        priceLevel = front.number("price_level").flatMap { (1...4).contains($0) ? Int($0) : nil }
        if let latitude = front.number("lat"), let longitude = front.number("lng"), abs(latitude) <= 90, abs(longitude) <= 180 {
            coordinate = Coordinate(latitude: latitude, longitude: longitude)
        } else {
            coordinate = nil
        }
        rating = front.number("rating").flatMap { $0 > 0 ? min($0, 5) : nil }
        notes = Body.notes(in: body)
        visits = Body.visits(in: body)
        uuid = front.string("id")
        isEditable = front.isEditable
        status = front.string("status").flatMap(PlaceStatus.init(text:))
            ?? front.strings("lists").lazy.compactMap(PlaceStatus.init(text:)).first
            ?? (visits.isEmpty ? nil : .beenThere)
    }

    public func matches(_ search: String) -> Bool {
        var texts: [String] = [name, area ?? "", address ?? "", notes] + cuisine
        for visit in visits {
            texts += visit.dishes.map(\.name)
            texts.append(visit.notes ?? "")
        }
        let everything = texts.joined(separator: "\n")
        return search.split(separator: " ").allSatisfy { everything.localizedStandardContains($0) }
    }
}

public enum FileName {
    static func clean(_ name: String) -> String {
        let text = name.filter { !#"\/:*?"<>|"#.contains($0) }.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // A leading dot would make it a hidden file, which the server refuses.
        let visible = String(text.drop { $0 == "." })
        return visible.isEmpty ? "Restaurant" : visible
    }

    /// `Name.md`, then `Name (Area).md`, then `Name (2).md`. Ignores case,
    /// because the Mac's disk does.
    static func free(for name: String, area: String?, taken: Set<String>) -> String {
        let base = clean(name)
        let used = Set(taken.map { $0.lowercased() })
        let options = [base] + (area.nonEmpty.map { ["\(base) (\(clean($0)))"] } ?? [])
        return (options.lazy.map { $0 } + (2...9999).lazy.map { "\(base) (\($0))" })
            .map { "\($0).md" }.first { !used.contains($0.lowercased()) } ?? "\(base) (\(UUID().uuidString)).md"
    }
}
