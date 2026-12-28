import Foundation

/// Reads unified diffs from git or from GitHub.
public enum DiffParser {
    public static func parse(_ data: Data) -> [FileDiff] {
        var parser = State()
        // By byte, since Swift counts CRLF as one character.
        var start = data.startIndex
        while start < data.endIndex {
            let end = data[start...].firstIndex(of: 0x0A) ?? data.endIndex
            parser.take(data[start..<end])
            start = end < data.endIndex ? data.index(after: end) : end
        }
        return parser.finish()
    }

    /// One piece per file. Every line of a file's own starts with a space,
    /// plus or minus, so none can look like the start of the next.
    static func sections(_ data: Data) -> [Data] {
        let mark = Data("diff --git ".utf8)
        var starts: [Data.Index] = data.starts(with: mark) ? [data.startIndex] : []
        let newMark = Data([0x0A]) + mark
        var from = data.startIndex
        while let found = data.range(of: newMark, in: from..<data.endIndex) {
            starts.append(found.lowerBound + 1)
            from = found.upperBound
        }
        return starts.enumerated().map { Data(data[$1..<($0 + 1 < starts.count ? starts[$0 + 1] : data.endIndex)]) }
    }

    private struct State {
        var files: [FileDiff] = []
        var file: FileDiff?
        var context: [DiffLine] = []
        var change: Change?
        var changeCount = 0
        var (old, new) = (0, 0)
        /// Lines the current hunk still owes. A removed line reading
        /// "-- a/x" looks just like a header otherwise.
        var (oldLeft, newLeft) = (0, 0)

        mutating func take(_ line: Data) {
            if oldLeft > 0 || newLeft > 0 {
                body(line)
            } else if line.first == UInt8(ascii: "\\") {
                markNoNewline()
            } else {
                header(String(decoding: line, as: UTF8.self))
            }
        }

        mutating func header(_ line: String) {
            if line.hasPrefix("diff --git ") {
                closeFile()
                file = FileDiff(path: Self.symmetricPath(String(line.dropFirst("diff --git ".count))))
            } else if line.hasPrefix("@@ ") {
                beginHunk(line)
            } else if line.hasPrefix("new file mode") {
                file?.status = .added
            } else if line.hasPrefix("deleted file mode") {
                file?.status = .deleted
            } else if line.hasPrefix("rename from ") {
                file?.oldPath = Self.unquote(String(line.dropFirst("rename from ".count)))
                file?.status = .renamed
            } else if line.hasPrefix("rename to ") {
                file?.path = Self.unquote(String(line.dropFirst("rename to ".count)))
            } else if line.hasPrefix("Binary files ") || line == "GIT binary patch" {
                file?.isBinary = true
            } else if line.hasPrefix("--- ") || line.hasPrefix("+++ ") {
                if let path = Self.namedPath(String(line.dropFirst(4))) { file?.path = path }
            }
        }

        mutating func beginHunk(_ line: String) {
            let numbers = line.split(separator: " ").dropFirst().prefix(2).map { range -> (Int, Int) in
                let parts = range.dropFirst().split(separator: ",").map { Int($0) ?? 0 }
                return (parts.first ?? 0, parts.count > 1 ? parts[1] : 1)
            }
            guard numbers.count == 2 else { return }
            closeRun()
            // An empty side starts at the line before, not the line at.
            let start = numbers[1].1 == 0 ? numbers[1].0 + 1 : numbers[1].0
            let skipped = start - max(new, 1)
            if skipped > 0 { file?.segments.append(.gap(skipped)) }
            old = numbers[0].1 == 0 ? numbers[0].0 + 1 : numbers[0].0
            new = start
            (oldLeft, newLeft) = (numbers[0].1, numbers[1].1)
        }

        mutating func body(_ line: Data) {
            let rest = Data(line.dropFirst())
            switch line.first {
            case UInt8(ascii: "+"):
                openChange()
                change?.added.append(DiffLine(bytes: rest, old: nil, new: new))
                new += 1
                newLeft -= 1
            case UInt8(ascii: "-"):
                // A removal after additions starts the next change.
                if change?.added.isEmpty == false { closeRun() }
                openChange()
                change?.removed.append(DiffLine(bytes: rest, old: old, new: nil))
                old += 1
                oldLeft -= 1
            case UInt8(ascii: "\\"):
                markNoNewline()
            default:
                if change != nil { closeRun() }
                context.append(DiffLine(bytes: rest, old: old, new: new))
                old += 1
                new += 1
                oldLeft -= 1
                newLeft -= 1
            }
        }

        mutating func openChange() {
            guard change == nil else { return }
            closeRun()
            change = Change(id: changeCount)
            changeCount += 1
        }

        mutating func markNoNewline() {
            if let open = change {
                if open.added.isEmpty {
                    change?.removed[open.removed.count - 1].endsWithoutNewline = true
                } else {
                    change?.added[open.added.count - 1].endsWithoutNewline = true
                }
            } else if !context.isEmpty {
                context[context.count - 1].endsWithoutNewline = true
            }
        }

        mutating func closeRun() {
            if let change { file?.segments.append(.change(change)) }
            if !context.isEmpty { file?.segments.append(.context(context)) }
            change = nil
            context = []
        }

        mutating func closeFile() {
            closeRun()
            if let file { files.append(file) }
            file = nil
            changeCount = 0
            (old, new, oldLeft, newLeft) = (0, 0, 0, 0)
        }

        mutating func finish() -> [FileDiff] {
            closeFile()
            return files
        }

        /// "a/x b/x", the only name a mode change or an empty file gives.
        static func symmetricPath(_ text: String) -> String {
            if text.hasPrefix("\"") {
                let end = text.dropFirst().indices.first { text[$0] == "\"" && text[text.index(before: $0)] != "\\" }
                return end.map { String(unquote(String(text[...$0])).dropFirst(2)) } ?? text
            }
            return String(text.prefix((text.count - 1) / 2).dropFirst(2))
        }

        /// Nil for /dev/null. Git ends a path that has spaces with a tab.
        static func namedPath(_ text: String) -> String? {
            let path = unquote(text.hasSuffix("\t") ? String(text.dropLast()) : text)
            guard path != "/dev/null", path.count > 2 else { return nil }
            return String(path.dropFirst(2))
        }

        static func unquote(_ text: String) -> String {
            guard text.count >= 2, text.hasPrefix("\""), text.hasSuffix("\"") else { return text }
            var bytes: [UInt8] = []
            let raw = Array(text.dropFirst().dropLast().utf8)
            var index = 0
            while index < raw.count {
                guard raw[index] == UInt8(ascii: "\\"), index + 1 < raw.count else {
                    bytes.append(raw[index])
                    index += 1
                    continue
                }
                let next = raw[index + 1]
                if (UInt8(ascii: "0")...UInt8(ascii: "3")).contains(next), index + 3 < raw.count,
                   let byte = UInt8(String(decoding: raw[(index + 1)...(index + 3)], as: UTF8.self), radix: 8) {
                    bytes.append(byte)
                    index += 4
                    continue
                }
                let escapes: [Character: UInt8] = ["n": 10, "t": 9, "r": 13, "a": 7, "b": 8, "f": 12, "v": 11]
                bytes.append(escapes[Character(UnicodeScalar(next))] ?? next)
                index += 2
            }
            return String(decoding: bytes, as: UTF8.self)
        }
    }
}
