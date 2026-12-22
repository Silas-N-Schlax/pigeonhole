import Foundation

/// A patch holding one change out of a file's diff, for `git apply`.
///
/// Applied forward, it lands on the file as it was before any of the
/// changes. Applied in reverse, it lifts one change off a file that has them
/// all. The other changes are written as context to match whichever it is.
public struct ChangePatch: Sendable {
    public let data: Data

    private static let contextLines = 3

    public init?(file: FileDiff, change id: Int, reversed: Bool) {
        var lines: [(mark: UInt8, line: DiffLine)] = []
        var range: Range<Int>?
        for segment in file.segments {
            switch segment {
            case .context(let context):
                lines += context.map { (UInt8(ascii: " "), $0) }
            case .change(let change) where change.id == id:
                let start = lines.count
                lines += change.removed.map { (UInt8(ascii: "-"), $0) }
                lines += change.added.map { (UInt8(ascii: "+"), $0) }
                range = start..<lines.count
            case .change(let other):
                lines += (reversed ? other.added : other.removed).map { (UInt8(ascii: " "), $0) }
            case .gap:
                // Context can't reach across lines we don't have.
                if range != nil { break }
                lines = []
            }
            if range != nil, case .gap = segment { break }
        }
        guard let range else { return nil }
        let window = max(0, range.lowerBound - Self.contextLines)..<min(lines.count, range.upperBound + Self.contextLines)
        let kept = lines[window]
        let number: (DiffLine) -> Int? = { reversed ? $0.new : $0.old }
        let oldCount = kept.filter { $0.mark != UInt8(ascii: "+") }.count
        let newCount = kept.filter { $0.mark != UInt8(ascii: "-") }.count
        let first = kept.lazy.compactMap { number($0.line) }.first ?? 0

        var data = Data()
        let path = Self.quoted
        data.append(Data("diff --git \(path("a/" + file.path, false)) \(path("b/" + file.path, false))\n".utf8))
        data.append(Data("--- \(path("a/" + file.path, true))\n+++ \(path("b/" + file.path, true))\n".utf8))
        data.append(Data("@@ -\(oldCount == 0 ? 0 : first),\(oldCount) +\(newCount == 0 ? 0 : max(first, 1)),\(newCount) @@\n".utf8))
        for (mark, line) in kept {
            data.append(mark)
            data.append(line.bytes)
            data.append(0x0A)
            if line.endsWithoutNewline { data.append(Data("\\ No newline at end of file\n".utf8)) }
        }
        self.data = data
    }

    private static func quoted(_ path: String, inHeader: Bool) -> String {
        let odd = path.unicodeScalars.contains { $0.value < 0x20 || $0 == "\"" || $0 == "\\" }
        guard odd else { return inHeader && path.contains(" ") ? path + "\t" : path }
        var text = "\""
        for byte in path.utf8 {
            switch byte {
            case UInt8(ascii: "\""): text += "\\\""
            case UInt8(ascii: "\\"): text += "\\\\"
            case 0..<0x20, 0x7F...: text += "\\" + String(format: "%03o", byte)
            default: text.unicodeScalars.append(UnicodeScalar(byte))
            }
        }
        return text + "\""
    }
}
