import Foundation

/// Which change a row belongs to.
public struct ChangeRef: Hashable, Sendable {
    public let file: Int
    public let change: Int

    public init(file: Int, change: Int) {
        self.file = file
        self.change = change
    }
}

/// One line as it's drawn: in one column, or on one side of two.
public struct DiffCell: Equatable, Sendable {
    public enum Kind: Sendable { case context, added, removed }

    public let kind: Kind
    public let line: DiffLine
    /// The words that changed, in UTF-16 units. One stretch, so its
    /// highlight never breaks up.
    public var mark: Range<Int>?

    public var isOld: Bool { kind == .removed }
}

public struct DiffRow: Equatable, Sendable {
    public enum Content: Equatable, Sendable {
        case header(Int)
        case line(DiffCell)
        /// Nil where the other side has more lines.
        case pair(DiffCell?, DiffCell?)
        case fold(key: String, count: Int)
        /// Lines GitHub left out, so there's nothing to open.
        case gap(Int)
        case note(String)
    }

    public let content: Content
    public var change: ChangeRef?
    public let file: Int
}

/// Turns files into rows. Pure, so what shows is checkable without drawing.
public struct DiffLayout: Equatable, Sendable {
    public var showsWholeFile = true
    public var isSplit = false
    public var showsHeaders = false
    /// Folds you've opened, by key.
    public var opened: Set<String> = []

    static let nearby = 3

    public init() {}

    public func rows(for files: [FileDiff]) -> [DiffRow] {
        files.enumerated().flatMap { rows(for: $1, at: $0) }
    }

    private func rows(for file: FileDiff, at index: Int) -> [DiffRow] {
        var rows: [DiffRow] = []
        func add(_ content: DiffRow.Content, _ change: Int? = nil) {
            rows.append(DiffRow(content: content, change: change.map { ChangeRef(file: index, change: $0) }, file: index))
        }
        if showsHeaders { add(.header(index)) }
        if file.isBinary {
            add(.note("This file isn’t text, or it’s too big to show"))
            return rows
        }
        if file.segments.isEmpty {
            add(.note(file.status == .renamed ? "Renamed from \(file.oldPath ?? "another file")" : "No lines changed"))
            return rows
        }
        // A file that's all new or all gone has nothing for the other side.
        let sides = file.segments.contains { if case .context = $0 { true } else { false } }
            || Set(file.changes.flatMap { [$0.removed.isEmpty ? nil : 0, $0.added.isEmpty ? nil : 1].compactMap { $0 } }).count == 2
        let split = isSplit && sides
        for (place, segment) in file.segments.enumerated() {
            switch segment {
            case .gap(let count): add(.gap(count))
            case .context(let lines):
                func show(_ lines: some Sequence<DiffLine>) {
                    for line in lines {
                        let cell = DiffCell(kind: .context, line: line)
                        add(split ? .pair(cell, cell) : .line(cell))
                    }
                }
                if let fold = fold(in: lines, at: place, of: file) {
                    show(lines[..<fold.hidden.lowerBound])
                    add(.fold(key: fold.key, count: fold.hidden.count))
                    show(lines[fold.hidden.upperBound...])
                } else {
                    show(lines)
                }
            case .change(let change):
                let (removed, added) = Self.cells(for: change)
                if split {
                    for row in 0..<max(removed.count, added.count) {
                        add(.pair(row < removed.count ? removed[row] : nil, row < added.count ? added[row] : nil), change.id)
                    }
                } else {
                    (removed + added).forEach { add(.line($0), change.id) }
                }
            }
        }
        return rows
    }

    /// Which of these unchanged lines are folded away, if any are.
    private func fold(in lines: [DiffLine], at place: Int, of file: FileDiff) -> (key: String, hidden: Range<Int>)? {
        let before = place == 0 ? 0 : Self.nearby
        let after = place == file.segments.count - 1 ? 0 : Self.nearby
        let key = "\(file.path):\(lines[0].new ?? 0)"
        // A fold saving a line or two isn't worth the click.
        guard !showsWholeFile, !opened.contains(key), lines.count > before + after + 2 else { return nil }
        return (key, before..<(lines.count - after))
    }

    /// The fold to open to see a match, or nil when it's already showing.
    public func fold(hiding match: FindMatch, in files: [FileDiff]) -> String? {
        guard !match.isOld, files.indices.contains(match.file) else { return nil }
        let file = files[match.file]
        for (place, segment) in file.segments.enumerated() {
            guard case .context(let lines) = segment, let index = lines.firstIndex(where: { $0.new == match.line }) else { continue }
            return fold(in: lines, at: place, of: file).flatMap { $0.hidden.contains(index) ? $0.key : nil }
        }
        return nil
    }

    static func cells(for change: Change) -> (removed: [DiffCell], added: [DiffCell]) {
        var removed = change.removed.map { DiffCell(kind: .removed, line: $0) }
        var added = change.added.map { DiffCell(kind: .added, line: $0) }
        for index in 0..<min(removed.count, added.count) {
            guard let marks = changedWords(removed[index].line.text, added[index].line.text) else { continue }
            removed[index].mark = marks.old.isEmpty ? nil : marks.old
            added[index].mark = marks.new.isEmpty ? nil : marks.new
        }
        return (removed, added)
    }

    /// What's left of two lines once the parts they share at each end are
    /// off. Nil when they share too little to be the same line edited.
    static func changedWords(_ old: String, _ new: String) -> (old: Range<Int>, new: Range<Int>)? {
        let (one, two) = (Array(old.utf16), Array(new.utf16))
        let shortest = min(one.count, two.count)
        var start = 0
        while start < shortest, one[start] == two[start] { start += 1 }
        var end = 0
        while end < shortest - start, one[one.count - 1 - end] == two[two.count - 1 - end] { end += 1 }
        // Never split an emoji's two halves.
        if start > 0, UTF16.isLeadSurrogate(one[start - 1]) { start -= 1 }
        if end > 0, UTF16.isTrailSurrogate(one[one.count - end]) { end -= 1 }
        let space = UInt16(0x20)
        let shared = one[..<start].filter { $0 != space && $0 != 9 }.count + one[(one.count - end)...].filter { $0 != space && $0 != 9 }.count
        let longest = max(one.filter { $0 != space }.count, two.filter { $0 != space }.count)
        guard one != two, shared * 4 >= longest else { return nil }
        return (start..<(one.count - end), start..<(two.count - end))
    }
}
