import Foundation
@testable import PigeonholeDiff

private let toyGrammar: [String: Any] = [
    "scopeName": "source.toy",
    "patterns": [["include": "#comment"], ["include": "#string"], ["include": "#block"], ["match": #"\b(let) (\w+)\b"#, "captures": ["1": ["name": "keyword.toy"], "2": ["name": "variable.$2.toy"]]]],
    "repository": [
        "comment": [
            "begin": #"(^[ \t]+)?(?=#)"#, "end": #"(?!\G)"#,
            "patterns": [["begin": "#", "end": #"\n"#, "name": "comment.toy"]],
        ],
        "string": ["begin": #"(["'])"#, "end": #"\1"#, "name": "string.toy", "patterns": [["match": #"\\."#, "name": "escape.toy"]]],
        "block": ["begin": #"\{"#, "end": #"\}"#, "name": "meta.block.toy", "patterns": [["include": "$self"]]],
    ],
    "injections": ["L:source.toy - string.toy": ["patterns": [["match": "@@", "name": "marker.toy"]]]],
]

private func scopes(_ lines: [String]) -> [[String]] {
    let registry = GrammarRegistry([:])
    let grammar = Grammar(toyGrammar, registry: registry)!
    let tokenizer = Tokenizer(grammar)
    return withExtendedLifetime(registry) {
        lines.map { line in
            var last: String?
            return tokenizer.tokenize(line).filter { $0.start < line.utf16.count }.compactMap { token in
                let scope = token.scopes.dropFirst().last ?? "-"
                defer { last = scope }
                return scope == last ? nil : "\(token.start):\(scope)"
            }
        }
    }
}

@MainActor
func syntaxChecks() async {
    check("grammars nest, span lines, fill in backreferences and take injections") {
        let found = scopes(["let abc = 'it\"s' @@", "  # note @@", "{ \"two", "lines\" let x }", "let y"])
        expect(found[0] == ["0:keyword.toy", "3:-", "4:variable.abc.toy", "7:-", "10:string.toy", "16:-", "17:marker.toy"], "\(found[0])")
        expect(found[1].contains("2:comment.toy"), "an indented comment: \(found[1])")
        expect(found[2] == ["0:meta.block.toy", "2:string.toy"], "\(found[2])")
        expect(found[3].first == "0:string.toy" && found[3].contains("7:keyword.toy"), "\(found[3])")
        expect(found[4].first == "0:keyword.toy", "the block closed: \(found[4])")
    }

    check("Oniguruma patterns compile and mean the same in ICU") {
        let cases: [(String, String, NSRange?)] = [
            (#"\h+"#, "xyz 1fA", NSRange(location: 4, length: 3)),
            (#"[\h_]+"#, "zz f_0", NSRange(location: 3, length: 3)),
            (#"(?<a_b>x)\k<a_b>"#, "axxb", NSRange(location: 1, length: 2)),
            (#"(?<n>a)|(?<n>b)"#, "b", NSRange(location: 0, length: 1)),
            (#"(?<p>\((?:[^()]|\g<p>)*\))"#, "f(a(b)c)", NSRange(location: 1, length: 7)),
            (#"{x}"#, "a{x}", NSRange(location: 1, length: 3)),
            (#"a{,2}b"#, "aab", NSRange(location: 0, length: 3)),
            (#"a{2,1}b"#, "ab", NSRange(location: 0, length: 2)),
            (#"(?<=^-\s*)x"#, "-   x", NSRange(location: 4, length: 1)),
            (#"(?x) a [ ] b # note"#, "a b", NSRange(location: 0, length: 3)),
            (#"[\x{41 42}]+"#, "xAB", NSRange(location: 1, length: 2)),
            (#"[^]]"#, "]a", NSRange(location: 1, length: 1)),
        ]
        for (pattern, text, wanted) in cases {
            let line = SyntaxLine(text, isFirst: true)
            let match = LinePattern(pattern).match(in: line, from: 0, anchor: -1)
            expect(match?.range == wanted, "\(pattern) gave \(String(describing: match?.range))")
        }
    }

    check("a theme picks the most specific scope and carries the rest down") {
        let theme = SyntaxTheme(foreground: 0x111111, tokenColors: [
            ["settings": ["foreground": "#222"]],
            ["scope": "string, constant", "settings": ["foreground": "#aa0000", "fontStyle": "italic"]],
            ["scope": ["string.quoted"], "settings": ["foreground": "#00bb00cc"]],
            ["scope": "meta.tag string", "settings": ["foreground": "#0000cc", "fontStyle": ""]],
        ])
        expect(theme.style(for: ["source.x"]).color == 0x222222, "the theme's own default")
        let quoted = theme.style(for: ["source.x", "string.quoted.double"])
        expect(quoted == SyntaxStyle(color: 0x00BB00, isItalic: true), "\(quoted)")
        expect(theme.style(for: ["meta.tag.x", "string.y"]) == SyntaxStyle(color: 0x0000CC), "under a parent")
        expect(theme.style(for: ["source.x", "strings"]).color == 0x222222, "a prefix has to end at a dot")
    }

    await check("reads a VS Code setup: comments in JSON, theme includes, newest extension, light and dark") {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pigeonhole-checks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ path: String, _ text: String) throws {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        let grammar = String(decoding: try JSONSerialization.data(withJSONObject: toyGrammar), as: UTF8.self)
        for version in ["1.9.0", "1.10.0"] {
            try write("ext/toy-\(version)/package.json", """
            {"contributes":{"languages":[{"id":"toy","extensions":[".toy",".html.toy"]}],
             "grammars":[{"language":"toy","scopeName":"source.toy","path":"./toy.json"}],
             "themes":[{"label":"Toy","uiTheme":"vs-dark","path":"./dark.json"},{"label":"Toy Light","uiTheme":"vs","path":"./light.json"}]}}
            """)
            try write("ext/toy-\(version)/toy.json", version == "1.10.0" ? grammar : "{}")
            try write("ext/toy-\(version)/base.json", ##"{"tokenColors":[{"scope":"keyword","settings":{"foreground":"#ff0000"}}]}"##)
            try write("ext/toy-\(version)/dark.json", "{ // mine\n \"include\": \"./base.json\", /* fg */ \"colors\": {\"editor.foreground\":\"#eeeeee\",}, }")
            try write("ext/toy-\(version)/light.json", ##"{"tokenColors":[{"scope":"keyword","settings":{"foreground":"#0000ff"}}]}"##)
        }
        try write("settings.json", "{\n  // theme\n  \"workbench.colorTheme\": \"Toy\", \"url\": \"http://x\",\n}")
        let setup = EditorSetup(extensions: [root.appendingPathComponent("ext")], settings: root.appendingPathComponent("settings.json"))
        expect(setup.settings["url"] as? String == "http://x", "slashes in a string aren't a comment")
        expect(setup.scope(for: "a/b.HTML.toy") == "source.toy" && setup.scope(for: "b.txt") == nil, "language by ending")
        let highlighter = SyntaxHighlighter(setup)
        let dark = await highlighter.styles(for: ["let a", ""], path: "x.toy", isDark: true)
        expect(dark?[0].first == StyleRun(length: 3, style: SyntaxStyle(color: 0xFF0000)), "\(String(describing: dark))")
        expect(dark?[0].last?.style.color == 0xEEEEEE && dark?[1].isEmpty == true, "plain text and blank lines")
        let light = await highlighter.styles(for: ["let a"], path: "x.toy", isDark: false)
        expect(light?[0].first?.style.color == 0x0000FF, "its light sibling on a light window")
        let none = await highlighter.styles(for: ["let a"], path: "x.txt", isDark: false)
        expect(none == nil, "unknown languages stay plain")
    }
}
