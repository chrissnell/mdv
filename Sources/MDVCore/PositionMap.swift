import Foundation

/// Carries positions from one version of a text to the next, following the content around them.
struct PositionMap {
    private let old: NSString, new: NSString
    private let prefix: Int, suffix: Int        // lengths the two versions share at either end

    init(from old: String, to new: String) {
        self.old = old as NSString
        self.new = new as NSString
        let a = Array(old.utf16), b = Array(new.utf16), shorter = min(a.count, b.count)
        var p = 0, s = 0
        while p < shorter, a[p] == b[p] { p += 1 }
        while s < shorter - p, a[a.count - 1 - s] == b[b.count - 1 - s] { s += 1 }
        prefix = p
        suffix = s
    }

    func map(_ index: Int) -> Int {
        if old.length == 0 { return 0 }
        if index < prefix || old.length == new.length && prefix == old.length { return min(index, new.length) }
        if index >= old.length - suffix { return new.length - (old.length - index) }

        // Between the first and last edits. Look for the paragraph here, or failing that one soon after.
        let here = old.paragraphRange(for: NSRange(location: index, length: 0))
        var paragraph = here
        for _ in 0..<50 {
            if let found = find(paragraph) {
                if paragraph.location == here.location { return found + index - here.location }
                // This one was edited; it still comes before whatever followed it.
                guard found > 0 else { return 0 }
                let edited = new.paragraphRange(for: NSRange(location: found - 1, length: 0))
                return edited.location + min(index - here.location, edited.length - 1)
            }
            let next = NSMaxRange(paragraph)
            guard next < old.length else { break }
            paragraph = old.paragraphRange(for: NSRange(location: next, length: 0))
        }
        return min(index, new.length - suffix)
    }

    /// Where a paragraph now starts. Matching its neighbours too tells repeated lines apart.
    private func find(_ paragraph: NSRange) -> Int? {
        guard paragraph.length > 1 else { return nil }      // blank lines are everywhere
        var end = NSMaxRange(paragraph)
        for _ in 0..<2 where end < old.length { end = NSMaxRange(old.paragraphRange(for: NSRange(location: end, length: 0))) }
        for length in [end - paragraph.location, paragraph.length] {
            let text = old.substring(with: NSRange(location: paragraph.location, length: length))
            let split = min(paragraph.location, new.length)
            let after = nearest(text, in: NSRange(location: split, length: new.length - split), [])
            let before = nearest(text, in: NSRange(location: 0, length: min(new.length, split + length - 1)), .backwards)
            if let hit = [before, after].compactMap({ $0 }).min(by: { abs($0 - split) < abs($1 - split) }) { return hit }
        }
        return nil
    }

    /// The first match that starts a paragraph.
    private func nearest(_ text: String, in range: NSRange, _ direction: NSString.CompareOptions) -> Int? {
        var range = range
        for _ in 0..<100 {
            let hit = new.range(of: text, options: [.literal, direction], range: range)
            guard hit.location != NSNotFound else { return nil }
            if hit.location == 0 || new.character(at: hit.location - 1) == 10 { return hit.location }
            range = direction == .backwards ? NSRange(location: range.location, length: NSMaxRange(hit) - 1 - range.location)
                : NSRange(location: hit.location + 1, length: NSMaxRange(range) - hit.location - 1)
        }
        return nil
    }
}
