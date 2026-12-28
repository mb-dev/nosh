import Foundation
import Testing
import Yams
@testable import NoshCore

/// Restauranteer's golden files (MIT, Fixtures/LICENSE), the ones its own
/// clients are held to.
enum Fixtures {
    static let folder = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!
    static func names(_ path: String, _ suffix: String) -> [String] {
        try! FileManager.default.contentsOfDirectory(atPath: folder.appending(path: path).path)
            .filter { $0.hasSuffix(suffix) && !$0.hasSuffix(".expected" + suffix) && !$0.hasSuffix(".reemit" + suffix) }
            .map { String($0.dropLast(suffix.count)) }.sorted()
    }
    static func text(_ path: String) -> String { String(decoding: try! Data(contentsOf: folder.appending(path: path)), as: UTF8.self) }
    static func json(_ path: String) -> [String: Any] { try! JSONSerialization.jsonObject(with: Data(text(path).utf8)) as! [String: Any] }
}

private func visit(_ json: [String: Any]) -> Visit {
    var visit = Visit(date: json["date"] as! String, meal: json["meal"] as? String, notes: json["notes"] as? String)
    visit.companions = json["companions"] as? String
    visit.rating = json["rating"] as? Double
    visit.photos = json["imagePaths"] as? [String] ?? []
    let ratings = json["areaRatings"] as? [String: Any]
    for area in Visit.Area.allCases {
        let key = area.rawValue.lowercased()
        visit.areas[area] = .init(text: json[key] as? String, rating: ratings?[key] as? Double)
    }
    visit.dishes = (json["dishes"] as? [[String: Any]] ?? []).map {
        Dish(name: $0["name"] as? String ?? "", rating: $0["rating"] as? Int, note: $0["note"] as? String, photo: $0["photoPath"] as? String)
    }
    if json["attributeOverrides"] is [String: Any] { visit.attributes = "dog_friendly=yes, sunday_lunch=no, needs_slugify=yes" }
    return visit
}

@Suite struct FixtureTests {
    @Test(arguments: Fixtures.names("visits/serialize", ".json")) func writesVisits(name: String) {
        let input = Fixtures.json("visits/serialize/\(name).json")["visit"] as! [String: Any]
        #expect(visit(input).markdown == Fixtures.text("visits/serialize/\(name).expected.md"))
    }

    @Test(arguments: Fixtures.names("visits/parse", ".md")) func readsVisits(name: String) {
        let expected = Fixtures.json("visits/parse/\(name).expected.json")["visits"] as! [[String: Any]]
        let visits = Body.visits(in: Fixtures.text("visits/parse/\(name).md"))
        #expect(visits.count == expected.count)
        for (visit, wanted) in zip(visits, expected) {
            let fields = wanted["fields"] as! [String: Any]
            #expect(visit.date == fields["date"] as? String)
            #expect(visit.meal == fields["meal"] as? String)
            #expect(visit.companions == fields["companions"] as? String)
            #expect(visit.notes == fields["notes"] as? String)
            #expect(visit.rating == fields["rating"] as? Double)
            for area in Visit.Area.allCases {
                let key = area.rawValue.lowercased()
                #expect(visit.areas[area]?.text == fields[key] as? String)
                #expect(visit.areas[area]?.rating == fields[key + "Rating"] as? Double)
            }
            let dishes = (fields["dishes"] as! [[String: Any]]).map {
                Dish(name: $0["name"] as! String, rating: $0["rating"] as? Int, note: $0["note"] as? String, photo: $0["photoPath"] as? String)
            }
            #expect(visit.dishes == dishes)
            let photos = Set((visit.photos + visit.dishes.compactMap(\.photo)).filter { $0.hasPrefix("_attachments/") })
            #expect(photos == Set(fields["photoPaths"] as! [String]))
        }
    }

    @Test func editsVisitsInPlace() {
        let cases = Fixtures.json("visits/body-ops.json")
        func each(_ key: String, _ run: (String, [String: Any]) -> String) {
            for item in cases[key] as! [[String: Any]] {
                #expect(run(item["body"] as! String, item) == item["expected"] as! String, "\(key): \(item["name"]!)")
            }
        }
        each("append") { Body.appending(visit($1["visit"] as! [String: Any]), to: $0) }
        each("update") { Body.replacing(visit: $1["index"] as! Int, with: visit($1["visit"] as! [String: Any]), in: $0) }
        each("remove") { Body.removing(visit: $1["index"] as! Int, in: $0) }
    }

    @Test func namesFiles() {
        let cases = Fixtures.json("filenames/cases.json")
        for item in cases["collision"] as! [[String: Any]] {
            #expect(FileName.free(for: item["name"] as! String, area: item["suburb"] as? String, taken: Set(item["taken"] as! [String])) == item["expected"] as! String)
        }
        for item in cases["sanitize"] as! [[String: String]] { #expect(FileName.clean(item["input"]!) == item["expected"]!) }
    }

    /// Everything the server can write: 200 generated files plus the samples.
    static let serverFiles = Fixtures.text("fuzz/corpus.ndjson").split(separator: "\n").map {
        (try! JSONSerialization.jsonObject(with: Data($0.utf8)) as! [String: Any])["expected"] as! String
    } + ["documents", "frontmatter/serialize"].flatMap { folder in
        try! FileManager.default.contentsOfDirectory(atPath: Fixtures.folder.appending(path: folder).path).filter { $0.hasSuffix(".md") }
            .map { Fixtures.text("\(folder)/\($0)") }
    }

    @Test func readsAndEditsServerFilesWithoutTouchingTheRest() {
        for text in Self.serverFiles where text.hasPrefix("---\n") {
            var file = PlaceFile(text: text)
            let before = file.parts
            #expect(before.front.isEditable, "\(text)")
            #expect(PlaceFile.assemble(before.front, body: before.body) == text)
            file.setStatus(.beenThere)
            let after = file.parts
            #expect(after.front.string("status") == "been_there")
            #expect(after.front.blocks.filter { $0.key != "status" } == before.front.blocks.filter { $0.key != "status" })
            #expect(after.body == before.body)
        }
    }

    @Test(arguments: Fixtures.names("frontmatter/parse", ".md")) func readsFrontmatter(name: String) {
        let expected = Fixtures.json("frontmatter/parse/\(name).expected.json")
        let parts = PlaceFile(text: Fixtures.text("frontmatter/parse/\(name).md")).parts
        #expect(parts.body == (expected["body"] as! String).replacingOccurrences(of: "\r\n", with: "\n"))
        for pair in ((expected["frontmatter"] as? [String: Any])?["v"] as? [[Any]]) ?? [] {
            guard let key = pair[0] as? String, let value = pair[1] as? [String: Any], value["t"] as? String == "str", let text = value["v"] as? String,
                  !name.contains("timestamps") else { continue }
            #expect((parts.front.node(key)?.scalar?.string ?? "") == text, "\(name).\(key)")
        }
    }

    @Test func writesAnyTextSafely() throws {
        for item in Fixtures.json("yaml-scalars/scalars.json")["cases"] as! [[String: Any]] {
            let text = (item["value"] as! [String: Any])["v"] as! String
            let node = try #require(try Yams.compose(yaml: "v: \(Frontmatter.scalar(text))\nnext: 1"))
            #expect(node["v"]?.scalar?.string == text)
            #expect(try Yams.load(yaml: "v: \(Frontmatter.scalar(text))") as? [String: String] == ["v": text])
            #expect(node["next"]?.int == 1)
        }
    }
}

@Suite struct PlaceTests {
    @Test func newPlaceKeepsOnlyWhatIsAllowed() {
        let file = PlaceFile(new: PlaceDetails(name: "Joe's: \"Best\" #1", address: "1 Main St, Reno, NV 89501", area: "Midtown", cuisine: "Thai",
                                               appleID: "I63802885C8189B2B", source: .overture("abc"), coordinate: Coordinate(latitude: 39.5, longitude: -119.8)),
                             status: .wantToTry)
        let place = Place(path: "Restaurants/x.md", file: file)
        #expect(place.name == "Joe's: \"Best\" #1")
        #expect(place.status == .wantToTry)
        #expect(place.coordinate == Coordinate(latitude: 39.5, longitude: -119.8))
        #expect(place.appleID == "I63802885C8189B2B")
        #expect(place.source == .overture("abc"))
        #expect(place.cuisine == ["Thai"])
        #expect(place.visits.isEmpty && place.isEditable)
    }

    @Test func handWrittenFiles() {
        func place(_ text: String) -> Place { Place(path: "Restaurants/Some Place.md", file: PlaceFile(text: text)) }
        #expect(place("just a note").name == "Some Place")
        #expect(place("---\nname: A\nstatus: Been there\ncuisine: Thai\n---\n").status == .beenThere)
        #expect(place("---\nname: A\nstatus: Been there\ncuisine: Thai\n---\n").cuisine == ["Thai"])
        #expect(place("---\nname: A\n---\n## Visits\n\n### 2026-01-01\n").status == .beenThere)
        #expect(place("---\nname: A\n---\n").status == nil)
        #expect(place("---\nname: A\nlists: [Want to try]\n---\n").status == .wantToTry)
        let broken = place("---\nname: \"A\nstatus: been\n---\nbody")
        #expect(!broken.isEditable)
        var file = broken.file
        file.setRating(4)
        #expect(file == broken.file)
    }

    @Test func notesAndRating() {
        var file = PlaceFile(text: "---\nname: A # mine\nrating: 3\nodd: {a: 1}\n---\n## Overview\n\nHi\n\n## Visits\n\n### 2026-01-01\n\nok\n")
        file.setRating(5)
        file.setNotes("Ask for the patio\n")
        #expect(file.text == "---\nname: A # mine\nrating: 5\nodd: {a: 1}\n---\n## Overview\n\nHi\n\n## Notes\n\nAsk for the patio\n\n## Visits\n\n### 2026-01-01\n\nok\n")
        file.setNotes("")
        file.setRating(nil)
        #expect(file.text == "---\nname: A # mine\nodd: {a: 1}\n---\n## Overview\n\nHi\n\n## Visits\n\n### 2026-01-01\n\nok\n")
    }

    @Test func visitGoesBeforeLaterSections() {
        var file = PlaceFile(text: "---\nname: A\n---\n## Visits\n\n## Links\n\nx\n")
        file.addVisit(Visit(date: "2026-01-01", dishes: [Dish(name: "Pho", rating: 5)]))
        #expect(file.text.contains("## Visits\n\n### 2026-01-01\n\n**Food:** ★★★★★  \n- **Pho** ★★★★★\n**Rating:** 5/5 (avg)\n\n## Links"))
        #expect(Place(path: "Restaurants/A.md", file: file).status == .beenThere)
    }

    @Test func choosingAListingReplacesAWrongOne() {
        var file = PlaceFile(new: PlaceDetails(name: "A", address: "wrong", area: "Mine", phone: "1", source: .overture("x")), status: nil)
        file.locate(PlaceDetails(name: "B", address: "right", area: "Theirs", source: .overture("y")))
        #expect(Place(path: "Restaurants/A.md", file: file).address == "wrong")
        file.locate(PlaceDetails(name: "B", address: "right", area: "Theirs", source: .overture("y")), replacing: true)
        let place = Place(path: "Restaurants/A.md", file: file)
        #expect(place.address == "right" && place.phone == nil && place.area == "Mine" && place.name == "A")
    }

    @Test func droppedPinReplacesTheSource() {
        var file = PlaceFile(text: "---\nname: A\nlat: 1\nlng: 2\nplace_ids:\n  apple: I1\n  osm: node/5\n---\n")
        file.pin(Coordinate(latitude: 3, longitude: 4))
        #expect(file.text == "---\nname: A\nlat: 3\nlng: 4\nplace_ids:\n  apple: I1\n---\n")
    }
}

@Suite struct MatchTests {
    let spot = Coordinate(latitude: 37.7955, longitude: -122.3937)       // the Ferry Building
    @Test func names() {
        #expect(Match.key("Fig, plum") == Match.key("Fig Plum"))
        #expect(Match.key("Copper Fig Restaurant") == Match.key("Copper Fig"))
        #expect(Match.isClose(Match.key("Pim's Kettle"), Match.key("Pim Kettle")))
        #expect(!Match.isClose("velk", "volk"))
    }
    @Test func sureOnlyWhenItIs() {
        let here = PlaceDetails(name: "VELK Restaurant & Lounge - San Francisco", coordinate: spot)
        let far = PlaceDetails(name: "Velk", coordinate: Coordinate(latitude: 37.5, longitude: -122.2))
        #expect(Match.sure("VELK", at: spot, near: spot, in: [far, here]) == here)
        #expect(Match.sure("VELK", at: nil, near: spot, in: [far, here]) == nil)          // the namesake is in another city
        #expect(Match.sure("Velk", at: nil, near: far.coordinate, in: [far, here]) == far)
        #expect(Match.sure("Tamsin", at: nil, near: spot, in: [PlaceDetails(name: "Tamsin", coordinate: spot), PlaceDetails(name: "Tamsin", coordinate: spot)]) == nil)
    }
    @Test func searchLooksEverywhere() {
        let text = "---\nname: Copper Fig\nsuburb: North Beach\ncuisine:\n  - Greek\n---\n## Notes\n\nGood for a group.\n\n## Visits\n\n### 2026-05-01\n\n**Food:** ★★★☆☆\n- **Lamb flatbread** ★★★☆☆\n\nCame early.\n"
        let place = Place(path: "Restaurants/Copper Fig.md", file: PlaceFile(text: text))
        for search in ["fig", "beach greek", "GROUP", "flatbread copper", "came early", ""] { #expect(place.matches(search), "\(search)") }
        #expect(!place.matches("fig sushi"))
    }
    @Test func connectionDetails() {
        #expect(ServerSettings(address: "mac.example.ts.net:8798", token: " t ")?.url.absoluteString == "https://mac.example.ts.net:8798")
        #expect(ServerSettings(address: "http://mac:1", token: "t") == nil)
        #expect(ServerSettings(pairingCode: #"{"v":1,"url":"https://mac.example.ts.net:8798/","token":"abc"}"#)?.token == "abc")
    }
}
