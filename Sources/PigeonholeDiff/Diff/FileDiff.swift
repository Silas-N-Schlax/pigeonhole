import Foundation

/// One line of a file, kept as the bytes git gave so a patch built from it
/// matches even when the file isn't UTF-8 or ends its lines with CRLF.
public struct DiffLine: Equatable, Sendable {
    public let bytes: Data
    public let text: String
    public let old: Int?
    public let new: Int?
    /// The file's last line, with nothing after it.
    public var endsWithoutNewline = false

    init(bytes: Data, old: Int?, new: Int?) {
        self.bytes = bytes
        self.old = old
        self.new = new
        var shown = String(decoding: bytes, as: UTF8.self)
        if shown.unicodeScalars.last == "\r" { shown.unicodeScalars.removeLast() }
        text = shown
    }
}

/// Neighbouring removed and added lines: the smallest thing you can stage.
public struct Change: Equatable, Sendable, Identifiable {
    /// Its place among the file's changes.
    public let id: Int
    public var removed: [DiffLine] = []
    public var added: [DiffLine] = []
}

public enum Segment: Equatable, Sendable {
    case context([DiffLine])
    case change(Change)
    /// Unchanged lines git left out.
    case gap(Int)
}

public struct FileDiff: Equatable, Sendable, Identifiable {
    public var path: String
    public var oldPath: String?
    public var status: FileStatus = .modified
    public var isBinary = false
    public var segments: [Segment] = []

    public init(path: String) { self.path = path }

    public var id: String { path }

    public var changes: [Change] {
        segments.compactMap { if case .change(let change) = $0 { change } else { nil } }
    }

    public var additions: Int { changes.reduce(0) { $0 + $1.added.count } }
    public var deletions: Int { changes.reduce(0) { $0 + $1.removed.count } }

    /// Whether every line is here, rather than a few around each change.
    public var isWhole: Bool {
        !segments.contains { if case .gap = $0 { true } else { false } }
    }

    /// With the unchanged lines a short diff leaves out, taken from the file
    /// as it is after the change. Nil when that's another version of it.
    public func filled(from contents: Data) -> FileDiff? {
        let lines = Self.lines(of: contents)
        var (old, new) = (1, 1)
        var context: [DiffLine] = []
        var filled: [Segment] = []
        func has(_ line: DiffLine) -> Bool {
            guard let number = line.new, lines.indices.contains(number - 1) else { return false }
            return line.text == DiffLine(bytes: lines[number - 1], old: nil, new: nil).text
        }
        func take(_ count: Int) {
            for _ in 0..<count {
                context.append(DiffLine(bytes: lines[new - 1], old: old, new: new))
                (old, new) = (old + 1, new + 1)
            }
        }
        for segment in segments {
            switch segment {
            case .gap(let count):
                guard new - 1 + count <= lines.count else { return nil }
                take(count)
            case .context(let shown):
                guard shown.allSatisfy(has) else { return nil }
                context += shown
                (old, new) = (old + shown.count, new + shown.count)
            case .change(let change):
                guard change.added.allSatisfy(has) else { return nil }
                if !context.isEmpty { filled.append(.context(context)) }
                context = []
                filled.append(segment)
                (old, new) = (old + change.removed.count, new + change.added.count)
            }
        }
        take(max(0, lines.count - new + 1))
        if !context.isEmpty { filled.append(.context(context)) }
        var file = self
        file.segments = filled
        return file
    }

    private static func lines(of contents: Data) -> [Data] {
        var lines = contents.split(separator: 0x0A, omittingEmptySubsequences: false)
        if lines.last?.isEmpty == true { lines.removeLast() }
        return lines.map { Data($0) }
    }

    public var lineCount: Int {
        segments.reduce(0) {
            switch $1 {
            case .context(let lines): $0 + lines.count
            case .change(let change): $0 + change.removed.count + change.added.count
            case .gap: $0 + 1
            }
        }
    }
}
