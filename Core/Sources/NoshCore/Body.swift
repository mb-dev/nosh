import Foundation

/// Edits to the Markdown under the frontmatter, by `## ` section.
enum Body {
    private struct Section { var start: Int; var end: Int }   // line numbers; start is the heading

    private static func section(_ name: String, in lines: [String]) -> Section? {
        guard let start = lines.firstIndex(where: { $0.hasPrefix("## \(name)") && $0.trimmed == "## \(name)" }) else { return nil }
        let next = lines[(start + 1)...].firstIndex { $0.wholeMatch(of: /## \S.*/) != nil }
        return Section(start: start, end: next ?? lines.count)
    }

    private static func join(_ parts: [String]) -> String {
        let text = parts.map(\.trimmed).filter { !$0.isEmpty }.joined(separator: "\n\n")
        return text.isEmpty ? "" : text + "\n"
    }

    static func notes(in body: String) -> String {
        let lines = body.components(separatedBy: "\n")
        guard let section = section("Notes", in: lines) else { return "" }
        return lines[(section.start + 1)..<section.end].joined(separator: "\n").trimmed
    }

    static func settingNotes(_ notes: String, in body: String) -> String {
        let lines = body.components(separatedBy: "\n")
        let text = notes.trimmed
        let written = text.isEmpty ? "" : "## Notes\n\n\(text)"
        let split: (Int, Int)
        if let section = section("Notes", in: lines) {
            split = (section.start, section.end)
        } else if text.isEmpty {
            return body
        } else {
            let start = section("Visits", in: lines)?.start ?? lines.count
            split = (start, start)
        }
        return join([lines[..<split.0].joined(separator: "\n"), written, lines[split.1...].joined(separator: "\n")])
    }

    private static func visitRanges(in lines: [String]) -> [Range<Int>] {
        guard let section = section("Visits", in: lines) else { return [] }
        let starts = ((section.start + 1)..<section.end).filter { lines[$0].wholeMatch(of: /### .+/) != nil }
        return starts.enumerated().map { $1..<($0 + 1 < starts.count ? starts[$0 + 1] : section.end) }
    }

    static func visits(in body: String) -> [Visit] {
        let lines = body.components(separatedBy: "\n")
        return visitRanges(in: lines).map { Visit(markdown: lines[$0].joined(separator: "\n")) }
    }

    static func appending(_ visit: Visit, to body: String) -> String {
        let lines = body.components(separatedBy: "\n")
        guard let section = section("Visits", in: lines) else {
            return join([body, "## Visits", visit.markdown])
        }
        return join([lines[..<section.end].joined(separator: "\n"), visit.markdown, lines[section.end...].joined(separator: "\n")])
    }

    static func replacing(visit index: Int, with visit: Visit, in body: String) -> String {
        var lines = body.components(separatedBy: "\n")
        let ranges = visitRanges(in: lines)
        guard ranges.indices.contains(index) else { return body }
        let blanks = lines[ranges[index]].reversed().prefix { $0.trimmed.isEmpty }
        var block = visit.markdown.components(separatedBy: "\n")
        while block.last?.isEmpty == true { block.removeLast() }
        lines.replaceSubrange(ranges[index], with: block + blanks)
        return lines.joined(separator: "\n")
    }

    static func removing(visit index: Int, in body: String) -> String {
        let lines = body.components(separatedBy: "\n")
        let ranges = visitRanges(in: lines)
        guard ranges.indices.contains(index) else { return body }
        return join([lines[..<ranges[index].lowerBound].joined(separator: "\n"), lines[ranges[index].upperBound...].joined(separator: "\n")])
    }
}
