import Foundation

/// The theme and languages VS Code is set up with on this Mac. Read from
/// where it keeps them, so diffs look like your editor without shipping
/// anyone's grammars.
final class EditorSetup {
    struct ThemeEntry {
        let label: String
        let isDark: Bool
        let url: URL
        let folder: URL
    }

    private(set) var themes: [ThemeEntry] = []
    private(set) var grammars: [String: URL] = [:]
    private var languageScopes: [String: String] = [:]
    private var languageByExtension: [String: String] = [:]
    private var languageByName: [String: String] = [:]
    let settings: [String: Any]

    static var installed: EditorSetup? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let app = "Applications/Visual Studio Code.app/Contents/Resources/app/extensions"
        let builtIn = [URL(fileURLWithPath: "/" + app), home.appendingPathComponent(app)]
            .first { FileManager.default.fileExists(atPath: $0.path) }
        guard let builtIn else { return nil }
        return EditorSetup(
            extensions: [builtIn, home.appendingPathComponent(".vscode/extensions")],
            settings: home.appendingPathComponent("Library/Application Support/Code/User/settings.json")
        )
    }

    init(extensions: [URL], settings: URL) {
        self.settings = Self.json(settings) ?? [:]
        for root in extensions {
            // Sorted by number, so the newest version of one is read last.
            let folders = ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            for folder in folders { read(folder) }
        }
    }

    private func read(_ folder: URL) {
        guard let package = Self.json(folder.appendingPathComponent("package.json")),
              let adds = package["contributes"] as? [String: Any] else { return }
        for language in adds["languages"] as? [[String: Any]] ?? [] {
            guard let id = language["id"] as? String else { continue }
            for ending in language["extensions"] as? [String] ?? [] { languageByExtension[ending.lowercased()] = id }
            for name in language["filenames"] as? [String] ?? [] { languageByName[name.lowercased()] = id }
        }
        for grammar in adds["grammars"] as? [[String: Any]] ?? [] {
            guard let scope = grammar["scopeName"] as? String, let path = grammar["path"] as? String else { continue }
            grammars[scope] = folder.appendingPathComponent(path)
            if let language = grammar["language"] as? String { languageScopes[language] = scope }
        }
        for theme in adds["themes"] as? [[String: Any]] ?? [] {
            guard let path = theme["path"] as? String else { continue }
            let label = theme["id"] as? String ?? theme["label"] as? String ?? ""
            themes.append(ThemeEntry(
                label: label, isDark: (theme["uiTheme"] as? String)?.hasSuffix("dark") == true || theme["uiTheme"] as? String == "hc-black",
                url: folder.appendingPathComponent(path), folder: folder
            ))
        }
    }

    /// The longest ending wins, so `.html.erb` beats `.erb`.
    func scope(for path: String) -> String? {
        let name = FilePath.name(path).lowercased()
        if let id = languageByName[name], let scope = languageScopes[id] { return scope }
        var rest = Substring(name)
        while let dot = rest.firstIndex(of: ".") {
            if let id = languageByExtension[String(rest[dot...])], let scope = languageScopes[id] { return scope }
            rest = rest[rest.index(after: dot)...]
        }
        return nil
    }

    /// Your theme when it suits the window. Otherwise the one you picked for
    /// that mode, its light or dark sibling, or VS Code's own.
    func theme(isDark: Bool) -> SyntaxTheme? {
        let wanted = settings["workbench.colorTheme"] as? String
        let current = themes.last { $0.label == wanted }
        let preferred = settings["workbench.preferred\(isDark ? "Dark" : "Light")ColorTheme"] as? String
        let fitting = themes.filter { $0.isDark == isDark }
        let picked = (current?.isDark == isDark ? current : nil)
            ?? fitting.last { $0.label == preferred }
            ?? fitting.last { $0.folder == current?.folder }
            ?? fitting.last { $0.label == (isDark ? "Default Dark Modern" : "Default Light Modern") }
            ?? fitting.first
        return picked.flatMap { Self.load($0.url, isDark: isDark) }
    }

    private static func load(_ url: URL, isDark: Bool) -> SyntaxTheme? {
        var chain: [[String: Any]] = []
        var next: URL? = url
        while let file = next, chain.count < 8, let raw = json(file) {
            chain.insert(raw, at: 0)
            next = (raw["include"] as? String).map { file.deletingLastPathComponent().appendingPathComponent($0) }
        }
        guard !chain.isEmpty else { return nil }
        let colors = chain.compactMap { ($0["colors"] as? [String: Any])?["editor.foreground"] as? String }.last
        let semantic = chain.compactMap { $0["semanticTokenColors"] as? [String: Any] }.reduce([:]) { $0.merging($1) { $1 } }
        return SyntaxTheme(
            foreground: colors.flatMap(SyntaxTheme.color) ?? (isDark ? 0xD4D4D4 : 0x24292F),
            tokenColors: chain.flatMap { $0["tokenColors"] as? [[String: Any]] ?? [] },
            semantic: semantic
        )
    }

    /// VS Code lets its JSON have comments and trailing commas.
    static func json(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let plain = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { return plain }
        var output: [UInt8] = []
        let bytes = [UInt8](data)
        var (index, inString) = (0, false)
        while index < bytes.count {
            let byte = bytes[index]
            let next = index + 1 < bytes.count ? bytes[index + 1] : 0
            if inString {
                output.append(byte)
                if byte == UInt8(ascii: "\\") { output.append(next); index += 1 }
                if byte == UInt8(ascii: "\"") { inString = false }
            } else if byte == UInt8(ascii: "/"), next == UInt8(ascii: "/") {
                while index < bytes.count, bytes[index] != 0x0A { index += 1 }
                continue
            } else if byte == UInt8(ascii: "/"), next == UInt8(ascii: "*") {
                index += 2
                while index + 1 < bytes.count, !(bytes[index] == UInt8(ascii: "*") && bytes[index + 1] == UInt8(ascii: "/")) { index += 1 }
                index += 1
            } else {
                if byte == UInt8(ascii: "\"") { inString = true }
                if byte == UInt8(ascii: "}") || byte == UInt8(ascii: "]") {
                    while let last = output.last, last == 0x20 || last == 0x0A || last == 0x0D || last == 0x09 { output.removeLast() }
                    if output.last == UInt8(ascii: ",") { output.removeLast() }
                }
                output.append(byte)
            }
            index += 1
        }
        return try? JSONSerialization.jsonObject(with: Data(output)) as? [String: Any]
    }
}

/// Grammars loaded so far. One can pull in others: ERB needs Ruby, HTML,
/// CSS and JavaScript.
final class GrammarRegistry {
    private let sources: [String: URL]
    private var loaded: [String: Grammar?] = [:]

    init(_ sources: [String: URL]) { self.sources = sources }

    func grammar(scope: String) -> Grammar? {
        if let known = loaded[scope] { return known }
        let raw = sources[scope].flatMap { url -> [String: Any]? in
            if let json = EditorSetup.json(url) { return json }
            guard let data = try? Data(contentsOf: url) else { return nil }
            return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
        }
        let made = raw.flatMap { Grammar($0, registry: self) }
        loaded[scope] = .some(made)
        return made
    }
}
