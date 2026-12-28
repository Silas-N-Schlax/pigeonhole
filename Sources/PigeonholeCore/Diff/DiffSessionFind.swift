import PigeonholeDiff

/// What ⌘F is looking for in the code, and what it's found.
struct CodeFind: Equatable {
    var query = ""
    var matches: [FindMatch] = []
    /// The match you're on. Nil until you go to one in this file.
    var index: Int?
    /// Where to look from, so typing more doesn't move you further on.
    var origin: FindSpot?
    /// Bumped to put the cursor back in the box.
    var focus = 0

    /// Another file's matches mean nothing in this one.
    mutating func forget() { (matches, index, origin) = ([], nil, nil) }

    var current: FindMatch? { index.map { matches[$0] } }
}

/// A place in the code to start looking from.
struct FindSpot: Equatable {
    let file: Int
    let isOld: Bool
    let line: Int
    var index = 0
}

/// Lets a search start from what's on screen or highlighted.
@MainActor
final class CodeReader {
    weak var canvas: CodeCanvas?

    /// One line at most. Nobody means to look for a whole paragraph.
    var words: String? { canvas?.selectedText.flatMap { $0.isEmpty || $0.contains("\n") ? nil : $0 } }
    var spot: FindSpot? { canvas?.findSpot }
    var hasFocus: Bool { canvas.map { $0.window?.firstResponder === $0 } ?? false }
}

extension DiffSession {
    func openFind() {
        guard !pane.rows.isEmpty else { return }
        // Once you're typing in the box, what's highlighted is old news.
        let words = find == nil || reader.hasFocus ? reader.words : nil
        if find == nil { find = CodeFind() }
        find?.focus += 1
        if let words {
            find?.origin = reader.spot
            search(for: words)
        } else if find?.current == nil {
            find?.origin = reader.spot
        }
    }

    func closeFind() {
        findTask?.cancel()
        find = nil
    }

    func search(for query: String) {
        guard find != nil else { return }
        find?.query = query
        lookAgain(moves: true)
    }

    /// Looks through what's in the pane now, going to a match only if asked.
    func lookAgain(moves: Bool = false) {
        findTask?.cancel()
        guard let query = find?.query else { return }
        guard !query.isEmpty else {
            find?.index = nil
            find?.matches = []
            return
        }
        let files = pane.files
        findTask = Task { [weak self] in
            let matches = await DiffFind.matches(of: query, in: files)
            guard !Task.isCancelled, let self, let old = find else { return }
            // Set together, so the index never points past the end.
            var new = old
            new.matches = matches
            new.index = moves ? Self.first(in: matches, from: old.origin) : old.current.flatMap(matches.firstIndex(of:))
            find = new
            if moves { revealMatch() }
        }
    }

    func stepMatch(by step: Int) {
        guard let find, !find.matches.isEmpty else { return }
        let count = find.matches.count
        if let index = find.index {
            self.find?.index = (index + step + count) % count
        } else {
            let next = Self.first(in: find.matches, from: reader.spot) ?? 0
            self.find?.index = step > 0 ? next : (next - 1 + count) % count
        }
        revealMatch()
    }

    private func revealMatch() {
        guard let match = find?.current else { return }
        find?.origin = FindSpot(file: match.file, isOld: match.isOld, line: match.line, index: match.range.lowerBound)
        if let key = pane.layout.fold(hiding: match, in: pane.files) { open(fold: key) }
        reached(file: match.file)
        pane.show(.match(match))
    }

    /// The first from a spot on, or the very first when none are.
    private static func first(in matches: [FindMatch], from spot: FindSpot?) -> Int? {
        guard let spot else { return matches.isEmpty ? nil : 0 }
        let onLine = matches.firstIndex {
            $0.file == spot.file && $0.isOld == spot.isOld && $0.line == spot.line && $0.range.lowerBound >= spot.index
        }
        let after = matches.firstIndex { $0.file > spot.file || ($0.file == spot.file && $0.line > spot.line) }
        return onLine ?? after ?? (matches.isEmpty ? nil : 0)
    }
}
