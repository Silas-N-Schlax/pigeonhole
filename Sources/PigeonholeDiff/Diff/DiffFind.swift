import Foundation

/// One place the words you're looking for turn up.
public struct FindMatch: Hashable, Sendable {
    public let file: Int
    /// On a removed line, which only the old version has.
    public let isOld: Bool
    /// The line's number, in the version it's from.
    public let line: Int
    /// In UTF-16 units, as the code view counts.
    public let range: Range<Int>

    public init(file: Int, isOld: Bool, line: Int, range: Range<Int>) {
        self.file = file
        self.isOld = isOld
        self.line = line
        self.range = range
    }
}

/// Finds words in a diff, whether or not the lines they're on are showing.
public enum DiffFind {
    public static func ranges(of query: String, in text: String) -> [Range<Int>] {
        guard !query.isEmpty else { return [] }
        let text = text as NSString
        var found: [Range<Int>] = []
        var start = 0
        while start < text.length {
            let rest = NSRange(location: start, length: text.length - start)
            let range = text.range(of: query, options: [.caseInsensitive, .literal], range: rest)
            guard range.length > 0 else { break }
            found.append(range.location..<NSMaxRange(range))
            start = NSMaxRange(range)
        }
        return found
    }

    /// Top to bottom. Async so a big diff is searched off the main thread,
    /// and typing on cancels what's no longer wanted.
    public static func matches(of query: String, in files: [FileDiff]) async -> [FindMatch] {
        var found: [FindMatch] = []
        func look(_ lines: [DiffLine], _ file: Int, isOld: Bool) {
            for line in lines {
                guard let number = isOld ? line.old : line.new else { continue }
                found += ranges(of: query, in: line.text).map { FindMatch(file: file, isOld: isOld, line: number, range: $0) }
            }
        }
        for (index, file) in files.enumerated() {
            guard !Task.isCancelled else { return [] }
            for segment in file.segments {
                switch segment {
                case .context(let lines): look(lines, index, isOld: false)
                case .change(let change):
                    look(change.removed, index, isOld: true)
                    look(change.added, index, isOld: false)
                case .gap: break
                }
            }
        }
        return found
    }
}
