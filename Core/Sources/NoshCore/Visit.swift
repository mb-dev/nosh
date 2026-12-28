import Foundation

// The visit format is Restauranteer's (MIT, see THIRD_PARTY_NOTICES.md), kept
// compatible so its server and web pages read what this app writes.

public struct Dish: Equatable, Sendable {
    public var name: String
    public var rating: Int?
    public var note: String?
    public var photo: String?

    public init(name: String, rating: Int? = nil, note: String? = nil, photo: String? = nil) {
        self.name = name
        self.rating = rating
        self.note = note
        self.photo = photo
    }

    var isEmpty: Bool { name.trimmed.isEmpty && rating == nil && (note ?? "").trimmed.isEmpty && photo == nil }
}

/// One dated entry under `## Visits`. The app shows date, meal, dishes, rating
/// and notes; the rest is carried so an edit never drops what others wrote.
public struct Visit: Equatable, Sendable {
    public enum Area: String, CaseIterable, Sendable { case vibe = "Vibe", food = "Food", quality = "Quality", service = "Service" }

    public struct AreaNote: Equatable, Sendable {
        public var text: String?
        public var rating: Double?
        public init(text: String? = nil, rating: Double? = nil) {
            self.text = text
            self.rating = rating
        }
    }

    public var date: String
    public var meal: String?
    public var companions: String?
    public var areas: [Area: AreaNote] = [:]
    public var dishes: [Dish] = []
    public var rating: Double?
    public var attributes: String?
    public var notes: String?
    public var photos: [String] = []

    public init(date: String, meal: String? = nil, dishes: [Dish] = [], notes: String? = nil) {
        self.date = date
        self.meal = meal
        self.dishes = dishes
        self.notes = notes
    }

    /// The written rating, or the average of the rated areas.
    public var overallRating: Double? {
        if let rating, rating > 0 { return rating }
        return Self.average(Area.allCases.compactMap { areas[$0]?.rating })
    }

    static func average(_ values: [Double]) -> Double? {
        let rated = values.filter { $0 > 0 }
        return rated.isEmpty ? nil : roundedToTenth(rated.reduce(0, +) / Double(rated.count))
    }

    // MARK: Writing

    var markdown: String {
        var lines: [String] = []
        let date = date.trimmed
        lines.append(meal.nonEmpty.map { "### \(date) — \($0)" } ?? "### \(date)")
        lines.append("")
        if let companions = companions.nonEmpty { lines.append("**With:** \(companions)  ") }

        let dishes = dishes.filter { !$0.isEmpty }
        var ratings = areas.compactMapValues(\.rating).filter { $0.value > 0 }
        if let average = Self.average(dishes.compactMap { $0.rating.map(Double.init) }) { ratings[.food] = average }

        for area in Area.allCases {
            let text = areas[area]?.text.nonEmpty
            let stars = ratings[area].map(Self.stars)
            let parts = [stars, text].compactMap { $0 }
            if !parts.isEmpty {
                lines.append("**\(area.rawValue):** \(parts.joined(separator: " — "))  ")
            } else if area == .food, !dishes.isEmpty {
                lines.append("**Food:**  ")
            }
            if area == .food {
                for dish in dishes {
                    let line = Self.line(for: dish)
                    lines += dish.photo.map { ["\(line)  ", "  ![](\($0))"] } ?? [line]
                }
            }
        }

        if let average = Self.average(Area.allCases.compactMap { ratings[$0] }) {
            lines.append("**Rating:** \(format(average))/5 (avg)  ")
        } else if let rating, rating > 0 {
            lines.append("**Rating:** \(format(rating))/5  ")
        }
        if let attributes = attributes.nonEmpty { lines.append("**Attributes:** \(attributes)  ") }
        if let notes = notes.nonEmpty { lines += ["", notes] }
        if !photos.isEmpty { lines += [""] + photos.map { "![](\($0))" } }
        lines.append("")
        return lines.joined(separator: "\n")
    }

    private static func line(for dish: Dish) -> String {
        var parts = ["- **\(dish.name.trimmed.isEmpty ? "Dish" : dish.name.trimmed)**"]
        if let rating = dish.rating, rating > 0 { parts.append(stars(Double(rating))) }
        if let note = dish.note.nonEmpty { parts.append("— \(note)") }
        return parts.joined(separator: " ")
    }

    private static func stars(_ rating: Double) -> String {
        let full = max(0, min(5, Int((rating + 0.5).rounded(.down))))
        return String(repeating: "★", count: full) + String(repeating: "☆", count: 5 - full)
    }

    // MARK: Reading

    init(markdown block: String) {
        var lines = block.components(separatedBy: "\n")
        let headline = lines.removeFirst().dropFirst(3).trimmed
        if let match = headline.wholeMatch(of: /(\d{4}-\d{2}-\d{2})(?:\s*[—\-]\s*(.+))?/) {
            date = String(match.1)
            meal = match.2.map(String.init)
        } else {
            date = headline
        }

        var usedAreaRatings = false, isAverage = false
        var written: Double?
        var index = 0
        while index < lines.count {
            let line = lines[index].trimmed
            if line.isEmpty { index += 1; continue }
            let field = line.wholeMatch(of: /(?i)\*\*(With|Vibe|Food|Quality|Service|Rating|Attributes):\*\*\s*(.*)/)
            guard let field, !field.2.isEmpty || field.1.lowercased() == "food" else { break }
            let value = field.2.trimmed
            index += 1
            switch field.1.lowercased() {
            case "with": companions = value
            case "attributes": attributes = value
            case "rating":
                if let number = value.firstMatch(of: /\d+(?:\.\d+)?/) { written = Double(number.0) }
                if value.lowercased().contains("(avg)") { isAverage = true }
            case let label:
                guard let area = Area(rawValue: label.capitalized) else { break }
                let count = value.filter { $0 == "★" }.count
                let text = value.replacing(/[★☆]+\s*/, with: "", maxReplacements: 1).replacing(/^—\s*/, with: "").trimmed
                if count > 0 || !text.isEmpty {
                    areas[area] = AreaNote(text: text.isEmpty ? nil : text, rating: count > 0 ? Double(count) : nil)
                }
                if count > 0 { usedAreaRatings = true }
                if area == .food {
                    index = readDishes(lines, from: index)
                    if let average = Self.average(dishes.compactMap { $0.rating.map(Double.init) }) {
                        areas[.food, default: AreaNote()].rating = average
                        usedAreaRatings = true
                    }
                }
            }
        }
        if !usedAreaRatings, !isAverage { rating = written }

        var rest: [String] = []
        for line in lines[index...] {
            if let image = line.trimmed.wholeMatch(of: /!\[[^\]]*\]\(([^)]+)\)/) {
                photos.append(String(image.1))
            } else {
                rest.append(line)
            }
        }
        let text = rest.joined(separator: "\n").trimmed
        notes = text.isEmpty ? nil : text
    }

    private mutating func readDishes(_ lines: [String], from start: Int) -> Int {
        var index = start
        while index < lines.count {
            let line = lines[index].trimmed
            if let match = line.wholeMatch(of: /[\-*]\s+\*\*(.+?)\*\*\s*([★☆]*)\s*(?:[—\-]\s*(.*))?/) {
                let stars = match.2.filter { $0 == "★" }.count
                let note = match.3?.trimmed ?? ""
                dishes.append(Dish(name: match.1.trimmed, rating: stars > 0 ? stars : nil, note: note.isEmpty ? nil : note))
            } else if let image = line.wholeMatch(of: /!\[[^\]]*\]\(([^)]+)\)/), let last = dishes.indices.last, dishes[last].photo == nil {
                dishes[last].photo = String(image.1)
            } else {
                break
            }
            index += 1
        }
        return index
    }
}

extension StringProtocol {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

extension String? {
    var nonEmpty: String? { self?.trimmed.isEmpty == false ? self?.trimmed : nil }
}
