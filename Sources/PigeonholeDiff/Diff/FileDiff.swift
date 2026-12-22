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
