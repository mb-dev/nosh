import Foundation
import Yams

/// The `---` block at the top of a restaurant file.
///
/// Edits replace only the lines of the key being changed, so comments, key
/// order, quoting and keys this app doesn't know survive untouched.
struct Frontmatter: Equatable {
    struct Block: Equatable {
        var key: String?          // nil for comments and blank lines before the first key
        var lines: [String]
    }

    var blocks: [Block]
    /// False when the YAML is broken or shaped in a way line edits would damage.
    let isEditable: Bool
    private var root: Node.Mapping?

    init(yaml: String) {
        var blocks: [Block] = []
        for line in yaml.isEmpty ? [] : yaml.components(separatedBy: "\n") {
            if let key = Self.key(of: line) {
                blocks.append(Block(key: key, lines: [line]))
            } else if blocks.isEmpty {
                blocks.append(Block(key: nil, lines: [line]))
            } else {
                blocks[blocks.count - 1].lines.append(line)
            }
        }
        self.blocks = blocks
        do {
            let node = try Yams.compose(yaml: yaml)
            root = node?.mapping
            let keys = root?.keys.compactMap(\.string) ?? []
            isEditable = (node == nil || node?.mapping != nil || node?.null != nil) && keys == blocks.compactMap(\.key)
        } catch {
            root = nil
            isEditable = false
        }
    }

    var yaml: String { blocks.flatMap(\.lines).joined(separator: "\n") }

    func node(_ key: String) -> Node? { root?[key] }

    func string(_ key: String) -> String? { Self.text(node(key)) }

    func number(_ key: String) -> Double? { string(key).flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } }

    /// Accepts a list or a single value, since people and bots write both.
    func strings(_ key: String) -> [String] {
        guard let node = node(key) else { return [] }
        if let sequence = node.sequence { return sequence.compactMap(Self.text) }
        return Self.text(node).map { [$0] } ?? []
    }

    func strings(in key: String) -> [String: String] {
        guard let mapping = node(key)?.mapping else { return [:] }
        return mapping.reduce(into: [:]) { result, pair in
            if let name = pair.key.string, let value = Self.text(pair.value) { result[name] = value }
        }
    }

    /// Replaces `key` with these lines, or removes it when nil.
    mutating func set(_ key: String, lines: [String]?) {
        var blocks = blocks
        if let index = blocks.firstIndex(where: { $0.key == key }) {
            if let lines { blocks[index].lines = lines } else { blocks.remove(at: index) }
        } else if let lines {
            blocks.append(Block(key: key, lines: lines))
        }
        self = Frontmatter(yaml: blocks.flatMap(\.lines).joined(separator: "\n"))
    }

    mutating func set(_ key: String, _ value: String?) {
        set(key, lines: value.map { ["\(key): \(Self.scalar($0))"] })
    }

    mutating func set(_ key: String, _ value: Double?) {
        set(key, lines: value.map { ["\(key): \(format($0))"] })
    }

    private static func text(_ node: Node?) -> String? {
        guard let text = node?.scalar?.string.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        if node?.null != nil { return nil }
        return text
    }

    private static func key(of line: String) -> String? {
        guard let first = line.first, !" \t#-[]{},&*!|>%@`".contains(first) else { return nil }
        if first == "\"" || first == "'" {
            guard let end = line.dropFirst().firstIndex(of: first), line[line.index(after: end)...].hasPrefix(":") else { return nil }
            return String(line[line.index(after: line.startIndex)..<end])
        }
        var search = line.startIndex
        while let colon = line[search...].firstIndex(of: ":") {
            let next = line.index(after: colon)
            if next == line.endIndex || line[next] == " " || line[next] == "\t" {
                return line[..<colon].trimmingCharacters(in: .whitespaces)
            }
            search = next
        }
        return nil
    }

    /// Plain when that is plainly safe, quoted otherwise.
    static func scalar(_ value: String) -> String {
        if value.unicodeScalars.contains(where: { $0.properties.generalCategory == .control || $0 == "\u{2028}" || $0 == "\u{2029}" || $0 == "\u{FEFF}" }) {
            let escaped = value.unicodeScalars.map { scalar -> String in
                switch scalar {
                case "\\": "\\\\"
                case "\"": "\\\""
                case "\n": "\\n"
                case "\t": "\\t"
                case "\r": "\\r"
                default:
                    scalar.properties.generalCategory == .control || scalar == "\u{2028}" || scalar == "\u{2029}" || scalar == "\u{FEFF}"
                        ? String(format: "\\u%04X", scalar.value) : String(scalar)
                }
            }.joined()
            return "\"\(escaped)\""
        }
        let words: Set = ["true", "false", "yes", "no", "on", "off", "y", "n", "null"]
        let plain = value.first?.isLetter == true && value.last != " "
            && value.allSatisfy { $0.isLetter || $0.isNumber || " .&'’()/,_-+!".contains($0) }
            && !words.contains(value.lowercased())
        return plain ? value : "'\(value.replacingOccurrences(of: "'", with: "''"))'"
    }
}

/// Writes 4 as "4" and 4.5 as "4.5", as the server does.
func format(_ value: Double) -> String {
    value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
}

func roundedToTenth(_ value: Double) -> Double { (value * 10 + 0.5).rounded(.down) / 10 }
