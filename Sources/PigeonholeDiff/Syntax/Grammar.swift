import Foundation

/// Named rules others can include, each compiled once.
final class RuleRepository {
    private let raw: [String: Any]
    private var compiled: [String: GrammarRule] = [:]

    init(_ raw: [String: Any]) { self.raw = raw }

    func rule(_ name: String, in grammar: Grammar, local: [RuleRepository]) -> GrammarRule? {
        if let known = compiled[name] { return known }
        guard let item = raw[name] as? [String: Any] else { return nil }
        let made = GrammarRule(item, in: grammar, local: local)
        compiled[name] = made
        return made
    }
}

/// A TextMate rule. What's inside it is compiled the first time a file
/// reaches it, since most of a big grammar never gets used.
final class GrammarRule {
    enum Kind {
        case group
        case match(LinePattern)
        case beginEnd(begin: LinePattern, end: String, endLast: Bool)
        case beginWhile(begin: LinePattern, whilst: String)
    }

    enum Child {
        case rule(GrammarRule)
        case include(String)
    }

    let kind: Kind
    let name: String?
    let contentName: String?
    let captures: [Int: GrammarRule]
    let endCaptures: [Int: GrammarRule]
    private let rawPatterns: [[String: Any]]
    unowned let grammar: Grammar
    let local: [RuleRepository]
    var hasPatterns: Bool { !rawPatterns.isEmpty }
    private var expanded: [ObjectIdentifier: [GrammarRule]] = [:]

    private(set) lazy var children: [Child] = rawPatterns.compactMap { item in
        if (item["disabled"] as? NSNumber)?.boolValue == true { return nil }
        if let include = item["include"] as? String { return .include(include) }
        return .rule(GrammarRule(item, in: grammar, local: local))
    }

    init(_ raw: [String: Any], in grammar: Grammar, local: [RuleRepository]) {
        self.grammar = grammar
        // A rule can bring its own repository, seen by everything in it.
        let scope = (raw["repository"] as? [String: Any]).map { [RuleRepository($0)] + local } ?? local
        self.local = scope
        name = raw["name"] as? String
        contentName = raw["contentName"] as? String
        rawPatterns = raw["patterns"] as? [[String: Any]] ?? []

        func rules(_ keys: String...) -> [Int: GrammarRule] {
            guard let table = keys.lazy.compactMap({ raw[$0] }).first else { return [:] }
            var found: [Int: GrammarRule] = [:]
            if let table = table as? [String: Any] {
                for (key, value) in table {
                    guard let number = Int(key), let value = value as? [String: Any] else { continue }
                    found[number] = GrammarRule(value, in: grammar, local: scope)
                }
            } else if let list = table as? [[String: Any]] {
                for (number, value) in list.enumerated() { found[number] = GrammarRule(value, in: grammar, local: scope) }
            }
            return found
        }

        if let match = raw["match"] as? String {
            kind = .match(LinePattern(match))
            captures = rules("captures")
            endCaptures = [:]
        } else if let begin = raw["begin"] as? String, let whilst = raw["while"] as? String {
            kind = .beginWhile(begin: LinePattern(begin), whilst: whilst)
            captures = rules("beginCaptures", "captures")
            endCaptures = rules("whileCaptures", "captures")
        } else if let begin = raw["begin"] as? String {
            let endLast = (raw["applyEndPatternLast"] as? NSNumber)?.boolValue ?? false
            kind = .beginEnd(begin: LinePattern(begin), end: raw["end"] as? String ?? "\u{FFFF}", endLast: endLast)
            captures = rules("beginCaptures", "captures")
            endCaptures = rules("endCaptures", "captures")
        } else {
            kind = .group
            captures = [:]
            endCaptures = [:]
        }
    }

    /// The pattern that starts this rule.
    var opening: LinePattern? {
        switch kind {
        case .group: nil
        case .match(let pattern): pattern
        case .beginEnd(let begin, _, _), .beginWhile(let begin, _): begin
        }
    }

    /// Everything that could match inside, includes followed. `$base` is
    /// whichever grammar the file started in, so the answer depends on it.
    func patterns(base: Grammar) -> [GrammarRule] {
        if let known = expanded[ObjectIdentifier(base)] { return known }
        var visited = Set<ObjectIdentifier>()
        var found: [GrammarRule] = []
        expand(base: base, into: &found, visited: &visited)
        expanded[ObjectIdentifier(base)] = found
        return found
    }

    private func expand(base: Grammar, into found: inout [GrammarRule], visited: inout Set<ObjectIdentifier>) {
        for child in children {
            switch child {
            case .rule(let rule):
                rule.join(base: base, into: &found, visited: &visited)
            case .include(let name):
                guard let rule = grammar.resolve(name, base: base, local: local),
                      visited.insert(ObjectIdentifier(rule)).inserted else { continue }
                rule.join(base: base, into: &found, visited: &visited)
            }
        }
    }

    /// A rule with only patterns is a list, so its contents stand in.
    private func join(base: Grammar, into found: inout [GrammarRule], visited: inout Set<ObjectIdentifier>) {
        if case .group = kind {
            expand(base: base, into: &found, visited: &visited)
        } else if opening?.isValid == true {
            found.append(self)
        }
    }
}

final class Grammar {
    let scopeName: String
    private let raw: [String: Any]
    private let repository: RuleRepository
    private unowned let registry: GrammarRegistry
    private(set) lazy var root = GrammarRule(["patterns": raw["patterns"] ?? []], in: self, local: [])
    private(set) lazy var injections: [(selector: ScopeSelector, rule: GrammarRule)] = {
        (raw["injections"] as? [String: Any] ?? [:]).sorted { $0.key < $1.key }.flatMap { key, value in
            guard let value = value as? [String: Any] else { return [(selector: ScopeSelector, rule: GrammarRule)]() }
            let rule = GrammarRule(value, in: self, local: [])
            return ScopeSelector.parse(key).map { (selector: $0, rule: rule) }
        }
    }()

    init?(_ raw: [String: Any], registry: GrammarRegistry) {
        guard let scopeName = raw["scopeName"] as? String else { return nil }
        self.scopeName = scopeName
        self.raw = raw
        self.registry = registry
        repository = RuleRepository(raw["repository"] as? [String: Any] ?? [:])
    }

    func resolve(_ include: String, base: Grammar, local: [RuleRepository]) -> GrammarRule? {
        switch include {
        case "$self": return root
        case "$base": return base.root
        default: break
        }
        if include.hasPrefix("#") {
            let name = String(include.dropFirst())
            for (depth, table) in local.enumerated() {
                if let rule = table.rule(name, in: self, local: Array(local[depth...])) { return rule }
            }
            return repository.rule(name, in: self, local: [])
        }
        let parts = include.split(separator: "#", maxSplits: 1).map(String.init)
        guard let other = registry.grammar(scope: parts[0]) else { return nil }
        return parts.count == 2 ? other.repository.rule(parts[1], in: other, local: []) : other.root
    }
}
