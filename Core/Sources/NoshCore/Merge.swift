import Foundation

/// Combines edits made on the phone with edits made elsewhere since the last
/// sync. Each frontmatter key merges on its own and the phone wins a tie; body
/// text merges by line and keeps both sides of a tie, so no writing is lost.
enum Merge {
    static func files(base: PlaceFile?, ours: PlaceFile, theirs: PlaceFile) -> PlaceFile {
        if ours == theirs || base == ours { return theirs }
        if base == theirs { return ours }
        let mine = ours.parts, other = theirs.parts
        // Broken frontmatter can't be merged by key. Keep theirs whole: the
        // phone never edits a file it can't read, so nothing of ours is in it.
        guard mine.front.isEditable, other.front.isEditable else { return theirs }
        let old = base?.parts

        func written(_ front: Frontmatter?, _ key: String) -> [String]? { front?.blocks.first { $0.key == key }?.lines }
        var front = other.front
        for key in Set((mine.front.blocks + (old?.front.blocks ?? [])).compactMap(\.key)) {
            let wrote = written(mine.front, key)
            // Without a shared past, only fill in what the other side lacks.
            let changed = old == nil ? written(other.front, key) == nil : wrote != written(old?.front, key)
            if changed { front.set(key, lines: wrote) }
        }
        let bodies = [old?.body, mine.body, other.body].map { ($0 ?? "").components(separatedBy: "\n") }
        let shared = old == nil ? common(bodies[1], bodies[2]) : bodies[0]
        let body = lines(base: shared, ours: bodies[1], theirs: bodies[2]).joined(separator: "\n")
        return PlaceFile(text: PlaceFile.assemble(front, body: body))
    }

    /// Lines in both, in order.
    private static func common(_ a: [String], _ b: [String]) -> [String] {
        a.applying(CollectionDifference(b.difference(from: a).removals)!)!
    }

    static func lines(base: [String], ours: [String], theirs: [String]) -> [String] {
        let mine = matches(base, ours), other = matches(base, theirs)
        var result: [String] = []
        var b = 0, o = 0, t = 0
        while true {
            // The next base line that both sides kept.
            var anchor = b
            while anchor < base.count, mine[anchor] == nil || other[anchor] == nil { anchor += 1 }
            let oEnd = anchor < base.count ? mine[anchor]! : ours.count
            let tEnd = anchor < base.count ? other[anchor]! : theirs.count
            let old = Array(base[b..<anchor]), new = Array(ours[o..<oEnd]), newer = Array(theirs[t..<tEnd])
            if new == old || new == newer {
                result += newer
            } else if newer == old {
                result += new
            } else {
                // Whole paragraphs from each side, never the same one twice.
                let kept = new.trimmingBlankEnds
                result += newer
                if !newer.containsRun(kept) {
                    if newer.last?.trimmed.isEmpty == false { result.append("") }
                    result += kept
                    if new.last?.trimmed.isEmpty == true || anchor < base.count { result.append("") }
                }
            }
            guard anchor < base.count else { return result }
            result.append(base[anchor])
            (b, o, t) = (anchor + 1, oEnd + 1, tEnd + 1)
        }
    }

    /// For each base line, where it still is in `other`.
    private static func matches(_ base: [String], _ other: [String]) -> [Int?] {
        let difference = other.difference(from: base)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var position = 0
        return base.indices.map { index in
            if removed.contains(index) { return nil }
            while inserted.contains(position) { position += 1 }
            defer { position += 1 }
            return position
        }
    }
}

private extension [String] {
    var trimmingBlankEnds: [String] {
        guard let first = firstIndex(where: { !$0.trimmed.isEmpty }), let last = lastIndex(where: { !$0.trimmed.isEmpty }) else { return [] }
        return Array(self[first...last])
    }

    func containsRun(_ run: [String]) -> Bool {
        run.isEmpty || (count >= run.count && (0...(count - run.count)).contains { Array(self[$0..<($0 + run.count)]) == run })
    }
}
