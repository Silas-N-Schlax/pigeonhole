import Foundation
@testable import PigeonholeDiff

private func sampleDiff(_ body: String, header: String = "@@ -1,99 +1,99 @@") -> FileDiff {
    let old = body.split(separator: "\n").filter { !$0.hasPrefix("+") }.count
    let new = body.split(separator: "\n").filter { !$0.hasPrefix("-") }.count
    return DiffParser.parse(Data("diff --git a/x.rb b/x.rb\n--- a/x.rb\n+++ b/x.rb\n@@ -1,\(old) +1,\(new) @@\n\(body)\n".utf8))[0]
}

private func describe(_ rows: [DiffRow]) -> [String] {
    rows.map { row in
        func text(_ cell: DiffCell?) -> String {
            guard let cell else { return "·" }
            return (cell.kind == .added ? "+" : cell.kind == .removed ? "-" : " ") + cell.line.text
        }
        switch row.content {
        case .header(let file): return "file \(file)"
        case .line(let cell): return text(cell)
        case .pair(let old, let new): return text(old) + "|" + text(new)
        case .fold(_, let count): return "fold \(count)"
        case .gap(let count): return "gap \(count)"
        case .note(let note): return note
        }
    }
}

@MainActor
func layoutChecks() async {
    check("finding ignores case and counts every match on a line") {
        expect(DiffFind.ranges(of: "menu", in: "Menu.menu(MENUS)") == [0..<4, 5..<9, 10..<14], "\(DiffFind.ranges(of: "menu", in: "Menu.menu(MENUS)"))")
        expect(DiffFind.ranges(of: "", in: "menu").isEmpty, "nothing typed")
        expect(DiffFind.ranges(of: "a.c", in: "abc a.c") == [4..<7], "only as typed")
    }

    await check("finding goes down the file, removed lines before added, and counts unchanged lines once") {
        let file = sampleDiff(" cat\n-cat old\n+new cat\n dog\n")
        let found = await DiffFind.matches(of: "cat", in: [file])
        expect(found.map(\.isOld) == [false, true, false] && found.map(\.range) == [0..<3, 0..<3, 4..<7], "\(found)")
    }

    await check("a match inside a fold knows which one to open") {
        let file = sampleDiff((1...30).map { " line \($0)\n" }.joined() + "-a\n+b\n")
        var layout = DiffLayout()
        layout.showsWholeFile = false
        let far = await DiffFind.matches(of: "line 5", in: [file])
        let near = await DiffFind.matches(of: "line 30", in: [file])
        guard let key = layout.fold(hiding: far[0], in: [file]) else { return expect(false, "no fold") }
        expect(layout.fold(hiding: near[0], in: [file]) == nil, "already showing")
        layout.opened = [key]
        expect(describe(layout.rows(for: [file])).count == 32 && layout.fold(hiding: far[0], in: [file]) == nil, "opened")
    }

    check("whole files show every line, and only-changes folds the rest until opened") {
        let body = (1...10).map { " l\($0)" } + ["-old", "+new"] + (11...30).map { " l\($0)" } + ["+end"]
        let diff = sampleDiff(body.joined(separator: "\n"))
        var layout = DiffLayout()
        expect(layout.rows(for: [diff]).count == 33, "whole")
        layout.showsWholeFile = false
        var rows = describe(layout.rows(for: [diff]))
        expect(rows == ["fold 7", " l8", " l9", " l10", "-old", "+new", " l11", " l12", " l13", "fold 14", " l28", " l29", " l30", "+end"], "\(rows)")
        layout.opened = ["x.rb:1"]
        rows = describe(layout.rows(for: [diff]))
        expect(rows.count == 20 && rows.first == " l1", "opened one: \(rows.count)")
    }

    check("side by side lines both up, and leaves all-new files in one column") {
        let diff = sampleDiff(" a\n-b\n+c\n+d\n e")
        var layout = DiffLayout()
        layout.isSplit = true
        layout.showsHeaders = true
        let rows = describe(layout.rows(for: [diff]))
        expect(rows == ["file 0", " a| a", "-b|+c", "·|+d", " e| e"], "\(rows)")
        let fresh = describe(layout.rows(for: [sampleDiff("+a\n+b")]))
        expect(fresh == ["file 0", "+a", "+b"], "\(fresh)")
    }

    check("changed words are one stretch, and unrelated lines get none") {
        let marks = DiffLayout.changedWords("  total = items.sum(&:price)", "  total = lines.sum(&:price)")
        expect(marks?.old == 10..<14 && marks?.new == 10..<14, "\(String(describing: marks))")
        expect(DiffLayout.changedWords("alpha beta", "x = 1") == nil, "nothing in common")
        let emoji = DiffLayout.changedWords("say 😀 now", "say 😁 now")
        expect(emoji?.old == 4..<6, "keeps an emoji whole: \(String(describing: emoji))")
        let added = DiffLayout.changedWords("a(b)", "a(b, c)")
        expect(added?.old.isEmpty == true && added?.new == 3..<6, "\(String(describing: added))")
    }

    check("shortcut defaults are unique, swap when taken, and survive saving") {
        let keys = DiffCommand.allCases.map(\.standard)
        expect(Set(keys).count == keys.count, "two commands share a key")
        expect(DiffCommand.allCases.filter { $0.group == .git }.allSatisfy { $0.standard.isStrong }, "nothing a stray letter could do to git")
        var map = ShortcutMap()
        expect(map.set(KeyCombo("⌘U"), for: .pull) == .push, "says who it swapped with")
        expect(map.key(for: .push) == KeyCombo("⌘D") && map.command(for: KeyCombo("⌘U")) == .pull, "swapped")
        expect(ShortcutMap(saved: map.saved) == map, "round trip")
        map.reset(.pull)
        expect(!map.isCustomized, "resetting one puts its partner back too")
        expect(!ShortcutMap(saved: ["push": "⌘D"]).isCustomized, "a clash on disk falls back to the defaults")
        expect(KeyCombo("⇧⌘S").isStrong && !KeyCombo("⌫").isStrong && !KeyCombo("⇧P").isStrong, "strong keys")
    }
}
