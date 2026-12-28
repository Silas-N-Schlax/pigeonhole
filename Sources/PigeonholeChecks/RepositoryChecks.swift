import Foundation
@testable import PigeonholeDiff

private func names(_ files: [ChangedFile]) -> [String] { files.map { "\($0.status.rawValue) \($0.path)" } }

private func refuses(_ needle: String, _ body: () async throws -> Void, line: Int = #line) async {
    do {
        try await body()
        expect(false, "should have refused: \(needle)", line: line)
    } catch {
        expect(error.localizedDescription.contains(needle), "said \(error.localizedDescription)", line: line)
    }
}

/// `parent` is out, two commits past `main`.
private func stackedRepo() throws -> ScratchRepo {
    let scratch = try ScratchRepo()
    try scratch.write("a.txt", "a\n")
    try scratch.commit("Start")
    try scratch.sh("switch", "-q", "-c", "parent")
    for name in ["one", "two"] {
        try scratch.write("\(name).txt", "\(name)\n")
        try scratch.commit(name)
    }
    return scratch
}

private func ownSubjects(_ scratch: ScratchRepo, _ base: String?) async throws -> [String] {
    try await scratch.repo.history(base: base).filter(\.isOwn).map(\.subject)
}

@MainActor
func repositoryChecks() async {
    await check("status reads staged, unstaged, new, renamed and deleted files, odd names included") {
        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        try scratch.write("both.txt", lines(1...20))
        try scratch.write("old name.txt", lines(1...30))
        try scratch.write("gone.txt", "x\n")
        try scratch.commit("first")
        try scratch.write("both.txt", lines(1...20, changing: [2: "staged"]))
        try scratch.sh("add", "both.txt")
        try scratch.write("both.txt", lines(1...20, changing: [2: "staged", 18: "work"]))
        try scratch.sh("mv", "old name.txt", "new náme.txt")
        try FileManager.default.removeItem(at: scratch.url.appendingPathComponent("gone.txt"))
        try scratch.write("a [b]/c*.txt", "new\n")
        let status = try await scratch.repo.status()
        expect(status.branch == "main", "\(status.branch ?? "nil")")
        expect(names(status.staged) == ["M both.txt", "R new náme.txt"], "\(names(status.staged))")
        expect(names(status.work) == ["A a [b]/c*.txt", "M both.txt", "D gone.txt"], "\(names(status.work))")
        expect(status.staged.last?.oldPath == "old name.txt", "old path")
        expect(status.fileCount == 4, "\(status.fileCount)")
    }

    await check("a diff holds the whole file and stages one change at a time") {
        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        try scratch.write("f.txt", lines(1...40))
        try scratch.commit("first")
        let edited = lines(1...40, changing: [3: "three", 6: "six\nsix and a half", 38: "last"])
        try scratch.write("f.txt", edited)
        let repo = scratch.repo
        let file = try await repo.status().work[0]
        let diff = try await repo.diff(file)
        expect(diff.isWhole && diff.changes.count == 3, "\(diff.changes.count) changes")
        expect(diff.lineCount == 44, "\(diff.lineCount) lines")
        try await repo.stage(diff.changes[1], of: diff)
        expect(try scratch.sh("show", ":f.txt") == lines(1...40, changing: [6: "six\nsix and a half"]), "only the middle one staged")
        expect(scratch.read("f.txt") == edited, "the file itself is untouched")

        var status = try await repo.status()
        let work = try await repo.diff(status.work[0])
        try await repo.stage(work.changes[1], of: work)
        status = try await repo.status()
        let staged = try await repo.diff(status.staged[0])
        expect(staged.changes.count == 2, "two staged")
        try await repo.unstage(staged.changes[0], of: staged)
        expect(try scratch.sh("show", ":f.txt") == lines(1...40, changing: [38: "last"]), "the first came back off")
        expect(scratch.read("f.txt") == edited, "still untouched")
    }

    await check("single changes survive CRLF, no last newline, odd bytes, spaces and quotes in names") {
        let cases: [(String, Data, Data)] = [
            ("crlf file.txt", Data("a\r\nb\r\nc\r\nd\r\ne\r\nf\r\ng\r\nh\r\n".utf8), Data("A\r\nb\r\nc\r\nd\r\ne\r\nf\r\ng\r\nH\r\n".utf8)),
            ("no \"end\".txt", Data("a\nb\nc\nd\ne\nf\ng\nh".utf8), Data("A\nb\nc\nd\ne\nf\ng\nh\ni".utf8)),
            ("latin.txt", Data([0x61, 0x0A, 0xE9, 0x0A, 0x62, 0x0A, 0x63, 0x0A, 0x64, 0x0A, 0x65, 0x0A]),
             Data([0x41, 0x0A, 0xE9, 0x0A, 0x62, 0x0A, 0x63, 0x0A, 0x64, 0x0A, 0xE8, 0x0A])),
            ("dashes.sql", Data("-- a/x\n1\n2\n3\n4\n5\n6\n++ b\n".utf8), Data("1\n2\n3\n4\n5\n6\n++ c\n".utf8)),
        ]
        for (name, before, after) in cases {
            let scratch = try ScratchRepo()
            defer { scratch.remove() }
            try scratch.write(name, before)
            try scratch.commit("first")
            try scratch.write(name, after)
            let repo = scratch.repo
            for index in [1, 0] {
                let file = try await repo.status().work[0]
                let diff = try await repo.diff(file)
                expect(diff.path == name, "\(diff.path)")
                expect(diff.changes.count == index + 1, "\(name): \(diff.changes.count) changes")
                try await repo.stage(diff.changes[index], of: diff)
            }
            let status = try await repo.status()
            expect(status.work.isEmpty, "\(name): all staged, piece by piece")
            for _ in 0..<2 {
                let diff = try await repo.diff(try await repo.status().staged[0])
                try await repo.unstage(diff.changes[0], of: diff)
            }
            expect(try await repo.status().staged.isEmpty, "\(name): all unstaged again")
            let undoOne: Undo
            do {
                let diff = try await repo.diff(try await repo.status().work[0])
                undoOne = try await repo.discard(diff.changes[0], of: diff)
            }
            expect(scratch.bytes(name) != after, "\(name): one discarded")
            try await undoOne()
            expect(scratch.bytes(name) == after, "\(name): and undone, byte for byte")
        }
    }

    await check("changes a line apart come off one at a time, from the index and from the file") {
        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        try scratch.write("f.txt", lines(1...9))
        try scratch.commit("first")
        let edited = lines(1...9, changing: [3: "three\nand", 5: "five", 7: "seven"])
        try scratch.write("f.txt", edited)
        let repo = scratch.repo
        try await repo.stageAll()
        let staged = try await repo.diff(try await repo.status().staged[0])
        try await repo.unstage(staged.changes[1], of: staged)
        expect(try scratch.sh("show", ":f.txt") == lines(1...9, changing: [3: "three\nand", 7: "seven"]), "middle unstaged")
        try await repo.unstageAll()
        let work = try await repo.diff(try await repo.status().work[0])
        _ = try await repo.discard(work.changes[1], of: work)
        expect(scratch.read("f.txt") == lines(1...9, changing: [3: "three\nand", 7: "seven"]), "middle discarded")
    }

    await check("staging a stale change refuses instead of guessing") {
        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        try scratch.write("f.txt", lines(1...10))
        try scratch.commit("first")
        try scratch.write("f.txt", lines(1...10, changing: [5: "five"]))
        let repo = scratch.repo
        let diff = try await repo.diff(try await repo.status().work[0])
        try scratch.write("f.txt", lines(1...10, changing: [5: "cinq"]))
        await refuses("changed while you were looking") { _ = try await repo.discard(diff.changes[0], of: diff) }
        expect(scratch.read("f.txt") == lines(1...10, changing: [5: "cinq"]), "newer edit kept")
    }

    await check("discard keeps what's staged, deletes new files, and undo brings all of it back") {
        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        try scratch.write("f.txt", lines(1...10))
        try scratch.write("gone.txt", "here\n")
        try scratch.commit("first")
        try scratch.write("f.txt", lines(1...10, changing: [2: "staged"]))
        try scratch.sh("add", "f.txt")
        let edited = lines(1...10, changing: [2: "staged", 9: "work"])
        try scratch.write("f.txt", edited)
        try scratch.write("new/run.sh", "#!/bin/sh\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scratch.url.appendingPathComponent("new/run.sh").path)
        try FileManager.default.createSymbolicLink(atPath: scratch.url.appendingPathComponent("link").path, withDestinationPath: "f.txt")
        try FileManager.default.removeItem(at: scratch.url.appendingPathComponent("gone.txt"))
        let repo = scratch.repo
        let before = try await repo.status()
        let undo = try await repo.discard(before.work)
        expect(scratch.read("f.txt") == lines(1...10, changing: [2: "staged"]), "back to staged")
        expect(scratch.read("new/run.sh") == nil && scratch.read("gone.txt") == "here\n", "new gone, deleted back")
        expect(try await repo.status().work.isEmpty, "nothing left")
        try await undo()
        expect(try await repo.status() == before, "status as it was")
        expect(scratch.read("f.txt") == edited, "contents as they were")
        let mode = try FileManager.default.attributesOfItem(atPath: scratch.url.appendingPathComponent("new/run.sh").path)[.posixPermissions] as? Int
        expect(mode == 0o755, "still executable")

        let again = try await repo.discard(try await repo.status().work.filter { $0.path == "f.txt" })
        try scratch.write("f.txt", "typed since\n")
        await refuses("lose newer work") { try await again() }
        expect(scratch.read("f.txt") == "typed since\n", "newer work kept")
    }

    await check("stage and unstage whole files, before the first commit and with renames") {
        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        let repo = scratch.repo
        try scratch.write("[a].txt", lines(1...20))
        try scratch.write("a.txt", "a\n")
        var status = try await repo.status()
        try await repo.stage(status.work.first { $0.path == "[a].txt" }!)
        status = try await repo.status()
        expect(names(status.staged) == ["A [a].txt"], "brackets are a name, not a pattern: \(names(status.staged))")
        try await repo.unstage(status.staged[0])
        expect(try await repo.status().staged.isEmpty, "unstaged with no commits yet")
        try await repo.stageAll()
        try await repo.unstageAll()
        expect(try await repo.status().work.count == 2, "all unstaged")

        try scratch.commit("first")
        try scratch.sh("mv", "[a].txt", "b.txt")
        status = try await repo.status()
        let renamed = try await repo.diff(status.staged[0])
        expect(renamed.status == .renamed && renamed.changes.isEmpty, "a pure rename has no changes")
        try await repo.unstage(status.staged[0])
        expect(try await repo.status().staged.isEmpty, "both halves of the rename came off")
    }

    await check("commit takes what's staged, or everything, and undoes cleanly") {
        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        let repo = scratch.repo
        try scratch.write("a.txt", "a\n")
        let undoFirst = try await repo.commit("First\n\n# not a comment")
        expect(try scratch.sh("log", "-1", "--format=%B").contains("# not a comment"), "keeps lines that start with #")
        try await undoFirst?()
        var status = try await repo.status()
        expect(status.head == nil && names(status.work) == ["A a.txt"], "back to no commits, and unstaged")
        _ = try await repo.commit("First")

        try scratch.write("a.txt", "b\n")
        try scratch.write("c.txt", "c\n")
        try scratch.sh("add", "a.txt")
        let before = try await repo.status()
        let undo = try await repo.commit("Second")
        status = try await repo.status()
        expect(names(status.work) == ["A c.txt"], "only staged went in")
        try await undo?()
        expect(try await repo.status() == before, "same head, same staged")
        await refuses("moved on") { try await undo?() }

        try scratch.write(".git/hooks/pre-commit", "#!/bin/sh\necho 'Lint failed: a.txt' >&2\nexit 1\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scratch.url.appendingPathComponent(".git/hooks/pre-commit").path)
        await refuses("Lint failed: a.txt") { _ = try await repo.commit("Third") }
        expect(try await repo.status() == before, "a failed hook leaves things as they were")
    }

    await check("amend folds staged in, reset hands the commit back, and neither touches a pushed one") {
        let origin = try ScratchRepo(bare: true)
        defer { origin.remove() }
        let scratch = try ScratchRepo(clonedFrom: origin)
        defer { scratch.remove() }
        let repo = scratch.repo
        try scratch.write("a.txt", "1\n")
        try scratch.commit("Base")
        try scratch.sh("push", "-q", "-u", "origin", "HEAD:main")
        try scratch.write("a.txt", "2\n")
        await refuses("already pushed") { _ = try await repo.undoLastCommit() }
        try scratch.sh("add", "a.txt")
        await refuses("already pushed") { _ = try await repo.amend(message: "") }

        _ = try await repo.commit("Mine\n\nWith a body")
        await refuses("Stage something") { _ = try await repo.amend(message: " ") }
        try scratch.write("b.txt", "b\n")
        try scratch.write("left.txt", "left\n")
        try scratch.sh("add", "b.txt")
        let before = try await repo.status()
        let undo = try await repo.amend(message: "")
        expect(try scratch.sh("show", "--name-only", "--format=%B", "HEAD").contains("With a body"), "kept its message")
        expect(names(try await repo.status().work) == ["A left.txt"], "unstaged stayed out")
        try await undo()
        expect(try await repo.status() == before, "amend undone")
        _ = try await repo.amend(message: "Renamed")
        expect(try scratch.sh("log", "-1", "--format=%s") == "Renamed\n", "new message")

        let done = try await repo.status()
        let reset = try await repo.undoLastCommit()
        expect(reset.message == "Renamed", reset.message)
        expect(names(try await repo.status().staged) == ["M a.txt", "A b.txt"], "its changes are staged")
        try await reset.undo()
        expect(try await repo.status() == done, "reset undone")
    }

    await check("stashes come back staged as they were, drop undoes, and the right one pops") {
        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        let repo = scratch.repo
        try scratch.write("a.txt", lines(1...9))
        try scratch.commit("first")
        try scratch.write("a.txt", lines(1...9, changing: [1: "one"]))
        try scratch.sh("add", "a.txt")
        try scratch.write("new.txt", "new\n")
        let before = try await repo.status()
        let undo = try await repo.stash(named: "Try it: two columns")
        expect(try await repo.status().isClean, "clean")
        var stashes = try await repo.stashes()
        expect(stashes.map(\.name) == ["Try it: two columns"], "\(stashes.map(\.name))")
        let paths = try await repo.diff(of: stashes[0]).map(\.path)
        expect(paths == ["a.txt", "new.txt"], "shows new files too: \(paths)")
        try await undo()
        expect(try await repo.status() == before, "undo restores staged and new")

        _ = try await repo.stash(named: "older")
        try scratch.write("b.txt", "b\n")
        _ = try await repo.stash(named: "")
        stashes = try await repo.stashes()
        expect(stashes.map(\.name) == ["Unnamed, on main", "older"], "\(stashes.map(\.name))")
        let restore = try await repo.drop(stashes[1])
        expect(try await repo.stashes().count == 1, "dropped")
        try await restore()
        expect(try await repo.stashes().map(\.name).contains("older"), "drop undone")
        try await repo.unstash(stashes[1], keep: true)
        expect(names(try await repo.status().staged) == ["M a.txt"], "applied the one asked for")
        expect(try await repo.stashes().count == 2, "and kept it")
        await refuses("Nothing to stash") {
            try scratch.sh("reset", "-q", "--hard")
            try scratch.sh("clean", "-fdq")
            _ = try await repo.stash(named: "x")
        }
    }

    await check("pulling a branch GitHub rebuilt moves only your own commits") {
        let origin = try ScratchRepo(bare: true)
        defer { origin.remove() }
        let one = try ScratchRepo(clonedFrom: origin)
        defer { one.remove() }
        func commit(_ repo: ScratchRepo, _ name: String) throws {
            try repo.write("\(name).txt", name)
            try repo.commit(name)
        }
        try commit(one, "Base")
        try one.sh("push", "-q", "-u", "origin", "HEAD:main")
        try one.sh("switch", "-q", "-c", "top")
        for name in ["Below 1", "Below 2", "Top"] { try commit(one, name) }
        try one.sh("push", "-q", "-u", "origin", "top")
        // What's left after the PR below is squashed onto main.
        let two = try ScratchRepo(clonedFrom: origin)
        defer { two.remove() }
        try two.sh("switch", "-q", "top")
        try two.sh("reset", "-q", "--soft", "origin/main")
        try two.sh("commit", "-q", "-m", "Below, squashed", "--", "Below 1.txt", "Below 2.txt")
        try two.sh("commit", "-q", "-m", "Top")
        try two.sh("push", "-q", "--force")
        try commit(one, "Mine")
        try one.write("Mine.txt", "not committed\n")
        try await one.repo.pull(branch: "top")
        expect(try one.sh("log", "--format=%s") == "Mine\nTop\nBelow, squashed\nBase\n", "nothing twice: \(try one.sh("log", "--format=%s"))")
        expect(one.read("Mine.txt") == "not committed\n", "work in progress is kept")
    }

    await check("push publishes under its own name, pull merges, and neither forces") {
        let origin = try ScratchRepo(bare: true)
        defer { origin.remove() }
        let one = try ScratchRepo(clonedFrom: origin)
        defer { one.remove() }
        try one.write("a.txt", lines(1...9))
        try one.commit("Base")
        try one.sh("push", "-q", "-u", "origin", "HEAD:main")
        try one.sh("remote", "set-head", "origin", "main")
        try one.sh("switch", "-q", "-c", "topic", "--track", "origin/main")
        try one.write("b.txt", "b\n")
        try one.commit("Topic")
        let repo = one.repo
        var sync = try await repo.syncState(branch: "topic")
        expect(!sync.isPublished && sync.outgoing.map(\.subject) == ["Topic"], "one to publish")
        let mainBefore = try origin.sh("rev-parse", "main")
        try await repo.push(branch: "topic")
        expect(try origin.sh("rev-parse", "main") == mainBefore, "a branch tracking origin/main never pushes to main")
        expect(try origin.sh("log", "-1", "--format=%s", "topic") == "Topic\n", "pushed as itself")

        let two = try ScratchRepo(clonedFrom: origin)
        defer { two.remove() }
        try two.sh("switch", "-q", "topic")
        try two.write("c.txt", "c\n")
        try two.commit("Theirs")
        try two.sh("push", "-q")
        try one.write("d.txt", "d\n")
        try one.commit("Mine")
        await refuses("Pull first") { try await repo.push(branch: "topic") }
        try await repo.fetch()
        sync = try await repo.syncState(branch: "topic")
        expect(sync.incoming.map(\.subject) == ["Theirs"] && sync.outgoing.map(\.subject) == ["Mine"], "one each way")
        try await repo.pull(branch: "topic")
        sync = try await repo.syncState(branch: "topic")
        expect(sync.incoming.isEmpty && one.read("c.txt") == "c\n", "pulled")
        try await repo.push(branch: "topic")
        expect(try await repo.syncState(branch: "topic").outgoing.isEmpty, "pushed")

        let base = await repo.baseRef()
        expect(base == "refs/remotes/origin/main", "\(base ?? "nil")")
        let history = try await repo.history(base: base)
        expect(history.filter(\.isOwn).count == 4 && history.allSatisfy(\.isPushed), "\(history.map(\.subject))")
        let fork = await repo.mergeBase("HEAD", base!)
        expect(try await repo.diff(from: fork!).map(\.path) == ["b.txt", "c.txt", "d.txt"], "whole branch")
        let first = try await repo.diff(of: history.last!)
        expect(first.map(\.path) == ["a.txt"] && first[0].status == .added, "the root commit has a diff")
    }

    await check("a new branch cut from another branch has nothing of its own") {
        let scratch = try stackedRepo()
        defer { scratch.remove() }
        try scratch.sh("switch", "-q", "-c", "fresh")
        let base = await scratch.repo.forkRef(of: "fresh")
        expect(try await ownSubjects(scratch, base) == [], "\(try await ownSubjects(scratch, base))")
    }

    await check("a branch cut from another by name follows it, and keeps its own commits") {
        let scratch = try stackedRepo()
        defer { scratch.remove() }
        try scratch.sh("switch", "-q", "-c", "fresh", "parent")
        try scratch.write("mine.txt", "mine\n")
        try scratch.commit("Mine")
        let base = await scratch.repo.forkRef(of: "fresh")
        expect(base == "refs/heads/parent", "\(base ?? "nil")")
        expect(try await ownSubjects(scratch, base) == ["Mine"], "\(try await ownSubjects(scratch, base))")
    }

    await check("a branch with children still owns its commits") {
        let scratch = try stackedRepo()
        defer { scratch.remove() }
        try scratch.sh("switch", "-q", "-c", "child")
        try scratch.sh("switch", "-q", "parent")
        let base = await scratch.repo.forkRef(of: "parent")
        expect(base == "refs/heads/main", "\(base ?? "nil")")
    }

    await check("commits made on main by mistake go with the branch you move them to") {
        let origin = try ScratchRepo(bare: true)
        defer { origin.remove() }
        let scratch = try ScratchRepo(clonedFrom: origin)
        defer { scratch.remove() }
        try scratch.write("a.txt", "a\n")
        try scratch.commit("Start")
        try scratch.sh("push", "-q", "-u", "origin", "HEAD:main")
        try scratch.write("b.txt", "b\n")
        try scratch.commit("Mine")
        try scratch.sh("switch", "-q", "-c", "topic")
        let base = await scratch.repo.forkRef(of: "topic")
        expect(base == "refs/remotes/origin/main", "\(base ?? "nil")")
    }

    await check("someone else's branch, checked out here, owns all its commits") {
        let origin = try stackedRepo()
        defer { origin.remove() }
        try origin.sh("switch", "-q", "main")
        let scratch = try ScratchRepo(clonedFrom: origin)
        defer { scratch.remove() }
        try scratch.sh("switch", "-q", "parent")
        let base = await scratch.repo.forkRef(of: "parent")
        expect(base == "refs/remotes/origin/main", "\(base ?? "nil")")
    }

    await check("a conflicted pull says so, blocks discarding, and commits once sorted out") {
        let origin = try ScratchRepo(bare: true)
        defer { origin.remove() }
        let one = try ScratchRepo(clonedFrom: origin)
        defer { one.remove() }
        try one.write("a.txt", lines(1...5))
        try one.commit("Base")
        try one.sh("push", "-q", "-u", "origin", "HEAD:main")
        let two = try ScratchRepo(clonedFrom: origin)
        defer { two.remove() }
        try two.write("a.txt", lines(1...5, changing: [3: "theirs"]))
        try two.commit("Theirs")
        try two.sh("push", "-q", "origin", "HEAD:main")
        try one.write("a.txt", lines(1...5, changing: [3: "mine"]))
        try one.commit("Mine")
        let repo = one.repo
        await refuses("conflicts") { try await repo.pull(branch: "main") }
        let status = try await repo.status()
        expect(names(status.work) == ["! a.txt"], "\(names(status.work))")
        let diff = try await repo.diff(status.work[0])
        expect(!diff.changes.isEmpty && diff.path == "a.txt", "conflicts still show a diff")
        await refuses("conflict") { _ = try await repo.discard(status.work) }
        await refuses("merge or rebase") { _ = try await repo.amend(message: "no") }
        await refuses("merge or rebase") { _ = try await repo.undoLastCommit() }
        expect(await repo.mergeMessage()?.hasPrefix("Merge branch") == true, "drafts the merge message")
        try one.write("a.txt", lines(1...5, changing: [3: "both"]))
        try await repo.stage(status.work[0])
        _ = try await repo.commit("Merge theirs")
        expect(try one.sh("log", "-1", "--format=%P").split(separator: " ").count == 2, "a real merge")
        await refuses("is a merge") { _ = try await repo.undoLastCommit() }
    }

    await check("checkouts list a clone and its worktrees with what's uncommitted") {
        let scratch = try ScratchRepo()
        let tree = scratch.url.path + "-tree"
        defer {
            scratch.remove()
            try? FileManager.default.removeItem(atPath: tree)
        }
        try scratch.write("a.txt", "a\n")
        try scratch.commit("first")
        try scratch.sh("worktree", "add", "-q", "-b", "feature/x", tree)
        try Data("b\n".utf8).write(to: URL(fileURLWithPath: tree + "/b.txt"))
        let found = await Checkout.all(of: scratch.url, owner: "me", repo: "a")
        expect(found.map(\.branch) == ["main", "feature/x"], "\(found.map(\.branch))")
        expect(found.map(\.changedFiles) == [0, 1], "\(found.map(\.changedFiles))")
        expect(found.map(\.isDefaultBranch) == [true, false], "default")
        let undo = try await Repository(directory: found[1].directory).commit("In the worktree")
        try await undo?()
        let folders = try await Repository(directory: found[1].directory).gitFolders()
        expect(folders.count == 2, "a worktree has two git folders to watch")
    }

    await check("a worktree on a pushed commit goes by that commit's branch") {
        let origin = try ScratchRepo(bare: true)
        let scratch = try ScratchRepo(clonedFrom: origin)
        let tree = scratch.url.path + "-tree"
        defer {
            [origin, scratch].forEach { $0.remove() }
            try? FileManager.default.removeItem(atPath: tree)
        }
        try scratch.write("a.txt", "a\n")
        try scratch.commit("first")
        try scratch.sh("push", "-q", "origin", "main")
        for name in ["lower", "upper"] {
            try scratch.sh("switch", "-q", "-c", name)
            try scratch.write("\(name).txt", "1\n")
            try scratch.commit(name)
            try scratch.sh("push", "-q", "origin", name)
        }
        try scratch.sh("switch", "-q", "main")
        try scratch.sh("worktree", "add", "-q", "--detach", tree, "origin/upper")
        try Data("b\n".utf8).write(to: URL(fileURLWithPath: tree + "/b.txt"))
        func listed() async -> [String] {
            await Checkout.all(of: scratch.url, owner: "me", repo: "a").map { "\($0.branch) \($0.changedFiles)" }
        }
        expect(await listed() == ["main 0", "upper 1"], "the nearest branch: \(await listed())")
        let folder = Repository(directory: URL(fileURLWithPath: tree))
        expect(try await folder.status().branch == nil, "still no branch to commit to")

        try scratch.sh("-C", tree, "add", "b.txt")
        try scratch.sh("-C", tree, "commit", "-q", "-m", "Not pushed")
        expect(await listed() == ["main 0", "upper 0"], "commits on top: \(await listed())")

        try scratch.sh("switch", "-q", "-c", "other", "lower")
        try scratch.write("other.txt", "1\n")
        try scratch.commit("Older")
        try scratch.write("other.txt", "2\n")
        try scratch.commit("Newer")
        try scratch.sh("push", "-q", "origin", "other")
        try scratch.sh("switch", "-q", "main")
        try scratch.sh("-C", tree, "checkout", "-q", "--detach", "origin/other~1")
        expect(await listed() == ["main 0"], "not the older branch underneath: \(await listed())")

        try scratch.sh("-C", tree, "checkout", "-q", "--detach", "origin/main")
        expect(await listed() == ["main 0"], "nobody's branch on main: \(await listed())")
    }

    check("a short diff takes its missing lines from the file, first, middle and last") {
        let short = "diff --git a/f b/f\n--- a/f\n+++ b/f\n@@ -4,3 +4,4 @@\n line 4\n-line 5\n+five\n+and a half\n line 6\n@@ -20,2 +21,1 @@\n line 20\n-line 21\n"
        let file = DiffParser.parse(Data(short.utf8))[0]
        let after = (1...30).filter { $0 != 21 }.map { $0 == 5 ? "five\nand a half\n" : "line \($0)\n" }.joined()
        let whole = file.filled(from: Data(after.utf8))
        expect(whole?.isWhole == true && whole?.changes == file.changes, "same changes, no gaps")
        expect(whole?.lineCount == 32, "\(whole?.lineCount ?? 0) lines")
        guard case .context(let last)? = whole?.segments.last else { return expect(false, "ends on what follows") }
        expect(last.last?.text == "line 30" && last.last?.old == 30 && last.last?.new == 30, "both numbers: \(String(describing: last.last))")
    }

    check("a file that has moved on since the diff doesn't fill it") {
        let short = "diff --git a/f b/f\n--- a/f\n+++ b/f\n@@ -2 +2 @@\n-line 2\n+two\n"
        let file = DiffParser.parse(Data(short.utf8))[0]
        expect(file.filled(from: Data("line 1\nzwei\nline 3\n".utf8)) == nil, "another version")
        expect(file.filled(from: Data("line 1\n".utf8)) == nil, "too short")
    }

    await check("one huge file doesn't cost the others their whole view") {
        let scratch = try ScratchRepo()
        defer { scratch.remove() }
        try scratch.write("big.txt", String(repeating: String(repeating: "x", count: 99) + "\n", count: 70_000))
        try scratch.write("small.txt", lines(1...40))
        try scratch.commit("Start")
        let start = try scratch.sh("rev-parse", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)
        try scratch.write("big.txt", String(repeating: String(repeating: "x", count: 99) + "\n", count: 70_000) + "end\n")
        try scratch.write("small.txt", lines(1...40, changing: [20: "twenty"]))
        try scratch.commit("Edit")
        let files = try await scratch.repo.diff(from: start)
        expect(files.map(\.path) == ["big.txt", "small.txt"] && files.map(\.isWhole) == [false, true], "\(files.map(\.isWhole))")
        expect(files.last?.lineCount == 41, "\(files.last?.lineCount ?? 0)")
    }

    check("GitHub's short diffs keep the gaps, renames, binaries and quoted names") {
        let text = """
        diff --git a/a b.txt b/a b.txt
        index 1..2 100644
        --- a/a b.txt\t
        +++ b/a b.txt\t
        @@ -10,3 +10,4 @@ def x
         ten
        --- a/not a header
        ++++ b/nor this
        +more
         twelve
        @@ -40,1 +41,0 @@
        -forty
        diff --git a/old.rb b/new.rb
        similarity index 100%
        rename from old.rb
        rename to new.rb
        diff --git a/pic.png b/pic.png
        new file mode 100644
        Binary files /dev/null and b/pic.png differ
        diff --git "a/caf\\303\\251.txt" "b/caf\\303\\251.txt"
        old mode 100644
        new mode 100755
        """
        let files = DiffParser.parse(Data(text.utf8))
        expect(files.map(\.path) == ["a b.txt", "new.rb", "pic.png", "café.txt"], "\(files.map(\.path))")
        expect(files[0].changes.count == 2 && !files[0].isWhole, "gaps")
        expect(files[0].changes[0].removed.first?.text == "-- a/not a header", "content that looks like a header")
        expect(files[0].changes[0].added.map(\.new) == [11, 12], "line numbers")
        expect(files[1].oldPath == "old.rb" && files[1].status == .renamed, "rename")
        expect(files[2].isBinary && files[2].status == .added, "binary")
    }
}
