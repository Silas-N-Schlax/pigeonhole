import Foundation

/// Words with their :names: turned into emoji, or one that's a picture.
enum EmojiPiece<Words: Equatable>: Equatable {
    case text(Words)
    case picture(String)
}

extension EmojiPiece where Words == String {
    static func url(for picture: String) -> URL? {
        URL(string: "https://github.githubassets.com/images/icons/emoji/\(picture).png")
    }

    /// Follows GitHub: a name counts first thing, after a space, or right
    /// after another emoji, so times and scores like 1:100:2 are safe.
    static func split(_ text: String) -> [EmojiPiece<String>] {
        guard text.contains(":") else { return [.text(text)] }
        var (pieces, words, rest) = ([EmojiPiece<String>](), "", Substring(text))
        var canStart = true
        while let next = rest.first {
            if canStart, next == ":", let match = rest.prefixMatch(of: #/:([a-z0-9_+\-]+):/#) {
                let name = String(match.1)
                if let character = EmojiTable.characters[name] {
                    words += character
                    rest = rest[match.range.upperBound...]
                    continue
                }
                if EmojiTable.pictures.contains(name) {
                    if !words.isEmpty { pieces.append(.text(words)) }
                    words = ""
                    pieces.append(.picture(name))
                    rest = rest[match.range.upperBound...]
                    continue
                }
            }
            words.append(next)
            canStart = next.isWhitespace
            rest = rest.dropFirst()
        }
        if !words.isEmpty { pieces.append(.text(words)) }
        return pieces
    }

    static func split(_ text: AttributedString) -> [EmojiPiece<AttributedString>] {
        var (pieces, words) = ([EmojiPiece<AttributedString>](), AttributedString())
        for run in text.runs {
            let part = AttributedString(text[run.range])
            let plain = String(part.characters)
            let isCode = run.inlinePresentationIntent?.contains(.code) == true
            guard plain.contains(":"), !isCode, !plain.contains("://") else {
                words += part
                continue
            }
            for piece in split(plain) {
                switch piece {
                case .text(let text): words += AttributedString(text, attributes: run.attributes)
                case .picture(let name):
                    if !words.characters.isEmpty { pieces.append(.text(words)) }
                    words = AttributedString()
                    pieces.append(.picture(name))
                }
            }
        }
        if !words.characters.isEmpty { pieces.append(.text(words)) }
        return pieces
    }
}
