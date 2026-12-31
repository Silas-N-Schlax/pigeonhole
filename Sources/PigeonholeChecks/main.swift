import AppKit
import Carbon.HIToolbox
import Foundation
@testable import PigeonholeCore

// Git finds your config through these, and a setting like pull.rebase would
// change what the checks see. Set before anything runs git.
setenv("HOME", "/var/empty", 1)
unsetenv("XDG_CONFIG_HOME")

// Run with `swift run PigeonholeChecks`. Exits non-zero if anything fails.
// Name a group, like `swift run PigeonholeChecks repository`, to run only it.

let groups: [String: @MainActor () async -> Void] = [
    "repository": repositoryChecks,
    "syntax": syntaxChecks,
    "layout": layoutChecks,
    "session": sessionChecks,
]

var failures = 0
var currentCase = "<no case>"

func check(_ name: String, _ body: () throws -> Void) {
    currentCase = name
    do { try body() } catch { fail("threw \(error)") }
}

@MainActor
func check(_ name: String, _ body: () async throws -> Void) async {
    currentCase = name
    do { try await body() } catch { fail("threw \(error)") }
}

func expect(_ condition: Bool, _ message: String, line: Int = #line) {
    if !condition { fail("\(message) (line \(line))") }
}

func fail(_ message: String) {
    failures += 1
    print("✗ \(currentCase): \(message)")
}

let base = Date(timeIntervalSince1970: 1_790_000_000)

@MainActor
func finish() -> Never {
    print(failures == 0 ? "✓ all checks passed" : "\(failures) check(s) failed")
    exit(failures == 0 ? 0 : 1)
}

let asked = CommandLine.arguments.dropFirst().filter { $0 != "board" }
for name in asked { await groups[name]?() }
if !asked.isEmpty { finish() }

func pr(
    _ title: String = "Something",
    owner: String = "silasns",
    repo: String = "pigeonhole",
    draft: Bool = false,
    decision: ReviewDecision? = .reviewRequired,
    pending: Int = 0,
    approvals: Int = 0,
    unresolved: Int = 0,
    checks: CheckState = .passing
) -> PullRequest {
    PullRequest(
        id: UUID().uuidString, number: 1, title: title,
        url: URL(string: "https://github.com/\(owner)/\(repo)/pull/1")!,
        owner: owner, repo: repo, branch: "branch", author: "someone",
        isDraft: draft, updatedAt: base, reviewDecision: decision,
        pendingReviewers: pending, approvals: approvals, unresolvedThreads: unresolved,
        checks: checks, additions: 1, deletions: 1
    )
}

// MARK: - Which window gets a key

check("the board takes a key sent to a diff window while it's showing") {
    expect(KeySource.diff.goesToBoard(isShowing: true), "the diff kept it")
}

check("the board takes a key sent to no window while it's showing") {
    expect(KeySource.nowhere.goesToBoard(isShowing: true), "it was lost")
}

check("the board takes its own keys") {
    expect(KeySource.board.goesToBoard(isShowing: true), "it was lost")
}

check("a diff window keeps its keys while the board is hidden") {
    expect(!KeySource.diff.goesToBoard(isShowing: false), "the board took it")
}

check("another window, like Settings, always keeps its keys") {
    expect(!KeySource.other.goesToBoard(isShowing: true), "the board took it")
}

// MARK: - Status

check("drafts are in progress whatever else is going on") {
    let status = Status(pr(draft: true, decision: .changesRequested, checks: .failing))
    expect(status.slot == .inProgress, "slot \(status.slot)")
    expect(status.label == "Draft", status.label)
}

check("changes requested outranks failing CI") {
    let status = Status(pr(decision: .changesRequested, checks: .failing))
    expect(status.slot == .needsAction && status.label == "Changes requested", status.label)
}

check("failing CI needs action") {
    expect(Status(pr(checks: .failing)).label == "CI failing", "label")
}

check("unresolved comments need action, and say so when approved") {
    expect(Status(pr(unresolved: 1)).label == "1 unresolved comment", Status(pr(unresolved: 1)).label)
    let approved = Status(pr(decision: .approved, approvals: 1, unresolved: 3))
    expect(approved.label == "Approved · 3 unresolved comments", approved.label)
    expect(approved.slot == .needsAction, "slot")
}

check("approved and green is ready to merge") {
    let status = Status(pr(decision: .approved, approvals: 1))
    expect(status.slot == .needsAction && status.label == "Approved · ready to merge", status.label)
}

check("approved with checks still running waits in review") {
    let status = Status(pr(decision: .approved, checks: .running))
    expect(status.slot == .inReview, "slot \(status.slot)")
}

check("no required reviews but an approval counts as approved") {
    let status = Status(pr(decision: nil, approvals: 1))
    expect(status.label == "Approved · ready to merge", status.label)
}

check("waiting labels") {
    expect(Status(pr(pending: 2)).label == "Waiting on 2 reviewers", Status(pr(pending: 2)).label)
    expect(Status(pr(pending: 1)).label == "Waiting on 1 reviewer", "one reviewer")
    expect(Status(pr()).label == "Waiting for review", "nobody requested")
    expect(Status(pr(approvals: 1)).label == "1 approved", "partial approval")
    expect(Status(pr(approvals: 1)).slot == .inReview, "partial approval slot")
}

// MARK: - Age

check("ages") {
    let cases: [(TimeInterval, String)] = [
        (10, "now"), (120, "2m"), (3 * 3_600, "3h"), (2 * 86_400, "2d"),
        (15 * 86_400, "2w"), (65 * 86_400, "2mo"), (400 * 86_400, "1y"), (-50, "now"),
    ]
    for (offset, expected) in cases {
        let got = Age.short(from: base, to: base.addingTimeInterval(offset))
        expect(got == expected, "\(offset)s gave \(got), wanted \(expected)")
    }
}

check("activity window") {
    let old = pr()
    let now = base.addingTimeInterval(45 * 86_400)
    expect(!ActivityWindow.days30.includes(old, now: now), "45 days is outside 30")
    expect(ActivityWindow.days60.includes(old, now: now), "45 days is inside 60")
    expect(ActivityWindow.all.includes(old, now: base.addingTimeInterval(5_000 * 86_400)), "all")
    expect(ActivityWindow.days14.includes(old, now: base.addingTimeInterval(14 * 86_400)), "edge counts")
    expect(ActivityWindow.standard == .days30, "default is 30 days")
}

// MARK: - Filters

let client = Tag(name: "Client", colorSlot: 1, repos: ["northwind/web"])
let side = Tag(name: "Side", colorSlot: 3, repos: ["silasns/pigeonhole", "northwind/web"])

check("owner filter") {
    let mine = pr(owner: "Silas-N-Schlax")
    let org = pr(owner: "northwind", repo: "web")
    expect(BoardFilter(owners: [.personal]).matches(mine, viewer: "silas-n-schlax", tags: []), "personal ignores case")
    expect(!BoardFilter(owners: [.personal]).matches(org, viewer: "Silas-N-Schlax", tags: []), "org isn't personal")
    expect(BoardFilter(owners: [.owner("northwind")]).matches(org, viewer: "x", tags: []), "named owner")
    expect(BoardFilter().matches(org, viewer: "x", tags: []), "all")
}

check("tag filter, including untagged and repos in two tags") {
    let web = pr(owner: "northwind", repo: "web")
    let api = pr(owner: "northwind", repo: "api")
    let tags = [client, side]
    expect(BoardFilter(tags: [.tag(client.id)]).matches(web, viewer: "x", tags: tags), "client")
    expect(BoardFilter(tags: [.tag(side.id)]).matches(web, viewer: "x", tags: tags), "same repo in side")
    expect(!BoardFilter(tags: [.tag(client.id)]).matches(api, viewer: "x", tags: tags), "api isn't client")
    expect(BoardFilter(tags: [.untagged]).matches(api, viewer: "x", tags: tags), "api is untagged")
    expect(!BoardFilter(tags: [.untagged]).matches(web, viewer: "x", tags: tags), "web is tagged")
    expect(!BoardFilter(tags: [.tag(UUID())]).matches(web, viewer: "x", tags: tags), "deleted tag matches nothing")
}

check("both filters at once") {
    let filter = BoardFilter(owners: [.owner("northwind")], tags: [.tag(client.id)])
    expect(filter.matches(pr(owner: "northwind", repo: "web"), viewer: "x", tags: [client]), "both hold")
    expect(!filter.matches(pr(owner: "fieldkit", repo: "web"), viewer: "x", tags: [client]), "wrong owner")
}

check("several owners and several tags") {
    let filter = BoardFilter(owners: [.personal, .owner("northwind")], tags: [.tag(client.id), .tag(side.id)])
    func shows(_ owner: String, _ repo: String) -> Bool {
        filter.matches(pr(owner: owner, repo: repo), viewer: "silasns", tags: [client, side])
    }
    expect(shows("silasns", "pigeonhole") && shows("northwind", "web"), "any owner with any tag")
    expect(!shows("northwind", "api"), "right owner, no tag")
    expect(!shows("fieldkit", "web"), "wrong owner")
    expect(BoardFilter(tags: [.tag(client.id), .untagged]).matches(pr(owner: "northwind", repo: "api"), viewer: "x", tags: [client]), "or untagged")
    var picked = BoardFilter()
    picked.toggle(.owner(.personal))
    picked.toggle(.tag(.untagged))
    picked.toggle(.owner(.personal))
    expect(picked == BoardFilter(tags: [.untagged]), "picking twice unpicks")
}

// MARK: - Decoding

let sample = """
{"data":{"viewer":{"login":"Silas-N-Schlax"},
 "mine":{"nodes":[
  {"id":"PR_1","number":7,"title":"Event Menus","url":"https://github.com/northwind/web/pull/7",
   "isDraft":false,"updatedAt":"2026-10-17T14:00:00Z","headRefName":"event-menus",
   "additions":12,"deletions":3,"author":{"login":"Silas-N-Schlax"},
   "repository":{"name":"web","owner":{"login":"northwind"}},
   "reviewDecision":"APPROVED","reviewRequests":{"totalCount":0},
   "latestOpinionatedReviews":{"nodes":[{"state":"APPROVED"},{"state":"COMMENTED"}]},
   "reviewThreads":{"nodes":[{"isResolved":true},{"isResolved":false}]},
   "commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"SUCCESS"}}}]}},
  null,
  {}
 ]},
 "review":{"nodes":[
  {"id":"PR_2","number":9,"title":"Bulk import","url":"https://github.com/fieldkit/site/pull/9",
   "isDraft":true,"updatedAt":"2026-10-16T09:30:00Z","headRefName":"bulk",
   "additions":1,"deletions":0,"author":null,
   "repository":{"name":"site","owner":{"login":"fieldkit"}},
   "reviewDecision":null,"reviewRequests":{"totalCount":2},
   "latestOpinionatedReviews":{"nodes":[]},"reviewThreads":{"nodes":[]},
   "commits":{"nodes":[{"commit":{"statusCheckRollup":null}}]}}
 ]},
 "closed":{"nodes":[
  {"headRefName":"old-work","repository":{"name":"Web","owner":{"login":"Northwind"}}},
  null
 ]}},
 "errors":[{"message":"Resource protected by organization SAML enforcement."}]}
"""

check("board decodes, skipping nulls and non-PR nodes, keeping data past errors") {
    let data = try GraphQL.decode(BoardData.self, from: Data(sample.utf8))
    let board = data.board
    expect(board.viewer == "Silas-N-Schlax", "viewer")
    expect(board.mine.count == 1, "mine count \(board.mine.count)")
    expect(board.reviews.count == 1, "review count")
    let first = board.mine[0]
    expect(first.fullRepo == "northwind/web", first.fullRepo)
    expect(first.approvals == 1, "approvals \(first.approvals)")
    expect(first.unresolvedThreads == 1, "unresolved")
    expect(first.checks == .passing, "checks")
    expect(first.reviewDecision == .approved, "decision")
    let review = board.reviews[0]
    expect(review.author == "ghost", "null author")
    expect(review.checks == .none, "no checks")
    expect(review.pendingReviewers == 2, "pending")
    expect(review.isDraft, "draft")
    expect(board.closedHeads == ["northwind/web:old-work"], "\(board.closedHeads)")
}

check("errors with no data throw the first message") {
    let body = #"{"data":null,"errors":[{"message":"Bad credentials"}]}"#
    do {
        _ = try GraphQL.decode(BoardData.self, from: Data(body.utf8))
        fail("didn't throw")
    } catch let error as GitHubError {
        expect(error == .graphQL("Bad credentials"), "\(error)")
    }
}

check("repo catalog drops repeats and keeps first-seen order") {
    let catalog = RepoCatalog(repos: ["me/a", "org/x", "me/a", "Org/X"]).adding(["me/c", "org/x", "new/z"])
    expect(catalog.repos == ["me/a", "org/x", "me/c", "new/z"], "\(catalog.repos)")
}

check("repo catalog lists your account first, then owners A to Z") {
    let catalog = RepoCatalog(repos: ["zeta/a", "me/b", "Alpha/c", "me/d"])
    expect(catalog.owners(viewer: "me") == ["me", "Alpha", "zeta"], "\(catalog.owners(viewer: "me"))")
    expect(catalog.owners(viewer: "nobody") == ["Alpha", "me", "zeta"], "\(catalog.owners(viewer: "nobody"))")
}

check("repo search needs every word, in any order") {
    expect(RepoCatalog.matches("RoleModel/sayfa_portal", query: ""), "empty query")
    expect(RepoCatalog.matches("RoleModel/sayfa_portal", query: "portal role"), "reordered words")
    expect(!RepoCatalog.matches("RoleModel/sayfa_portal", query: "portal kombi"), "missing word")
}

check("repo pages decode with their cursor") {
    let body = """
    {"data":{"viewer":{"login":"me",
     "repositories":{"pageInfo":{"hasNextPage":true,"endCursor":"abc"},"nodes":[{"nameWithOwner":"me/a"},null]},
     "organizations":{"nodes":[{"login":"org"}]},
     "repositoriesContributedTo":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[{"nameWithOwner":"other/y"}]}}}}
    """
    let viewer = try GraphQL.decode(ReposData.self, from: Data(body.utf8)).viewer
    expect(viewer.repositories.repos == ["me/a"], "\(viewer.repositories.repos)")
    expect(viewer.repositories.next == "abc", "cursor")
    expect(viewer.organizations.items.map(\.login) == ["org"], "orgs")
    expect(viewer.repositoriesContributedTo.next == nil, "last page")
}

// MARK: - Local branches

check("GitHub remotes in every shape git writes them") {
    let shapes = [
        "https://github.com/northwind/web.git",
        "https://someone@github.com/northwind/web",
        "git@github.com:northwind/web.git",
        "ssh://git@github.com/northwind/web.git",
        "git@github.com-work:northwind/web.git\n",
    ]
    for shape in shapes {
        let parsed = LocalBranches.gitHubRepo(fromRemote: shape)
        expect(parsed?.owner == "northwind" && parsed?.repo == "web", "\(shape) gave \(String(describing: parsed))")
    }
    expect(LocalBranches.gitHubRepo(fromRemote: "git@gitlab.com:northwind/web.git") == nil, "not GitHub")
}

let refs = [
    "refs/heads/main\t1790000000\t<me@x.com>\t\t",
    "refs/heads/menus\t1790000500\t<Me@X.com>\t\t",
    "refs/heads/merged\t1790000600\t<me@x.com>\t\t[gone]",
    "refs/heads/review-kai\t1790000700\t<kai@x.com>\t\t",
    "refs/remotes/origin/HEAD\t1790000000\t<me@x.com>\trefs/remotes/origin/develop\t",
    "refs/remotes/origin/develop\t1790000000\t<me@x.com>\t\t",
    "refs/remotes/origin/menus\t1790000900\t<me@x.com>\t\t",
    "refs/remotes/origin/pushed-only\t1790000800\t<me@x.com>\t\t",
].joined(separator: "\n")
let clone = URL(fileURLWithPath: "/tmp/web")

check("branches: yours, minus the default branch and gone upstreams") {
    let branches = LocalBranches.parse(refs: refs, owner: "northwind", repo: "web", directory: clone, email: "me@x.com")
    expect(branches.map(\.name) == ["menus", "pushed-only", "main"], "\(branches.map(\.name))")
    let menus = branches[0]
    expect(menus.isPushed, "menus is pushed")
    expect(menus.updatedAt == Date(timeIntervalSince1970: 1_790_000_900), "newest of local and pushed")
    expect(branches.contains { $0.name == "main" && !$0.isPushed }, "main isn't the default here")
}

check("branches without an email keep only the local ones") {
    let branches = LocalBranches.parse(refs: refs, owner: "northwind", repo: "web", directory: clone, email: nil)
    expect(Set(branches.map(\.name)) == ["main", "menus", "review-kai"], "\(branches.map(\.name))")
}

check("branch keys ignore the case of the repo but not the branch") {
    expect(Branch.key(owner: "Northwind", repo: "Web", name: "Menus") == "northwind/web:Menus", "key")
    let branch = Branch(owner: "northwind", repo: "web", name: "fix/menus", directory: clone, updatedAt: base, isPushed: true)
    expect(branch.url?.absoluteString == "https://github.com/northwind/web/compare/fix/menus", "\(String(describing: branch.url))")
    let local = Branch(owner: "northwind", repo: "web", name: "x", directory: clone, updatedAt: base, isPushed: false)
    expect(local.url == nil, "nothing to open on GitHub before a push")
    expect(Status(local).label == "Local only" && Status(branch).label == "Pushed · no PR", "labels")
}

check("finding repos stops at each clone and skips dependency folders") {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("pigeonhole-checks-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let make = { (path: String) in
        try? FileManager.default.createDirectory(
            at: root.appendingPathComponent(path), withIntermediateDirectories: true
        )
    }
    make("work/web/.git")
    make("work/web/packages/inner/.git")
    make("work/api/node_modules/dep/.git")
    make("side/a/b/c/too-deep/.git")
    make("solo/.git")
    let found = LocalBranches.repositories(in: [root]).map(\.lastPathComponent).sorted()
    expect(found == ["solo", "web"], "\(found)")
}

// MARK: - Tags on disk

check("tag store round trip, and a missing file is no tags") {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("pigeonhole-checks-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = TagStore(directory: directory)
    expect(store.load().isEmpty, "missing file")
    store.save([client, side])
    expect(store.load() == [client, side], "round trip")
}

// MARK: - Themes and keys

check("themes: two light, four dark, eight tag colors each") {
    expect(Theme.all.filter { !$0.isDark }.count == 2, "light")
    expect(Theme.all.filter(\.isDark).count == 4, "dark")
    expect(Theme.all.allSatisfy { $0.tags.count == Theme.slotNames.count }, "tag slots")
    expect(Set(Theme.all.map(\.id)).count == Theme.all.count, "unique ids")
    expect(Theme.named("nope") == .mailroom, "unknown falls back")
}

check("hot key display order") {
    let key = HotKey(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey | shiftKey | controlKey), key: "K")
    expect(key.display == "⌃⇧⌘K", key.display)
    expect(HotKey.standard.display == "⌥⌘P", HotKey.standard.display)
}

// MARK: - Keyboard

check("cursor starts on the first card of the first filled column") {
    let a = pr("a")
    let none: [PullRequest] = []
    expect(BoardCursor.first(in: [none, [a], none])?.id == a.id, "first")
    expect(BoardCursor.first(in: [none, none]) == nil, "nothing to select")
}

check("cursor moves sideways past empty columns, keeping its row when it can") {
    let left = [pr("l0"), pr("l1"), pr("l2")]
    let right = [pr("r0"), pr("r1")]
    let columns = [left, [], right]
    let start = BoardCursor.on(left[2].id, in: columns)!
    let over = start.moved(.right, in: columns)
    expect(over.id == right[1].id, "clamped to the last card of the next filled column")
    expect(over.moved(.right, in: columns) == over, "stops at the right edge")
    expect(over.moved(.left, in: columns).id == left[1].id, "back keeps the row it landed on")
}

check("cursor stops at the top and bottom of a column") {
    let column = [pr("a"), pr("b")]
    let top = BoardCursor.first(in: [column])!
    expect(top.moved(.up, in: [column]) == top, "top")
    let bottom = top.moved(.down, in: [column])
    expect(bottom.id == column[1].id, "down")
    expect(bottom.moved(.down, in: [column]) == bottom, "bottom")
}

check("cursor follows its PR across columns, and lands nearby when it's gone") {
    let a = pr("a"), b = pr("b"), c = pr("c")
    let cursor = BoardCursor.on(b.id, in: [[a, b], [c]])!
    expect(cursor.resolved(in: [[a], [c, b]])?.id == b.id, "moved column")
    expect(cursor.resolved(in: [[a], [c]])?.id == a.id, "gone: same column, row clamped")
    let none: [PullRequest] = []
    expect(cursor.resolved(in: [none, [c]])?.id == c.id, "gone: nearest filled column")
    expect(cursor.resolved(in: [none, none]) == nil, "board emptied")
}

check("keys map to commands, and ⌘ chords are left alone") {
    expect(BoardCommand(keyCode: kVK_LeftArrow, modifiers: [.numericPad, .function], characters: nil)
        == .move(.left), "arrow")
    expect(BoardCommand(keyCode: kVK_Return, modifiers: [], characters: "\r") == .open, "return")
    expect(BoardCommand(keyCode: kVK_ANSI_C, modifiers: [], characters: "c") == .copy, "c")
    expect(BoardCommand(keyCode: kVK_ANSI_C, modifiers: [.shift], characters: "C") == .copy, "C")
    expect(BoardCommand(keyCode: kVK_ANSI_C, modifiers: [.command], characters: "c") == nil, "⌘C")
    expect(BoardCommand(keyCode: kVK_Tab, modifiers: [], characters: "\t") == .switchTab, "tab")
    expect(BoardCommand(keyCode: kVK_ANSI_2, modifiers: [], characters: "2") == .showTab(.reviews), "2")
    expect(BoardCommand(keyCode: kVK_Escape, modifiers: [], characters: "\u{1b}") == nil, "escape")
    expect(BoardCommand(keyCode: kVK_ANSI_J, modifiers: [], characters: "j") == .move(.down), "j")
    expect(BoardCommand(keyCode: kVK_ANSI_H, modifiers: [], characters: "h") == .move(.left), "h")
    expect(BoardCommand(keyCode: kVK_ANSI_Slash, modifiers: [.shift], characters: "?") == .showShortcuts, "?")
    expect(BoardCommand(keyCode: kVK_ANSI_X, modifiers: [], characters: "x") == .hide, "x")
    expect(BoardCommand(keyCode: kVK_Delete, modifiers: [], characters: "\u{7f}") == .clearFilters, "delete")
    expect(BoardCommand(keyCode: kVK_ANSI_Comma, modifiers: [], characters: ",") == .openSettings, ",")
}

check("palette keys type into the filter, and arrows don't") {
    expect(PaletteKey(keyCode: kVK_ANSI_K, modifiers: [], characters: "k") == .type("k"), "letters type")
    expect(PaletteKey(keyCode: kVK_ANSI_K, modifiers: [.shift], characters: "K") == .type("K"), "shifted")
    expect(PaletteKey(keyCode: kVK_LeftArrow, modifiers: [.function], characters: "\u{F702}") == nil, "left arrow")
    expect(PaletteKey(keyCode: kVK_DownArrow, modifiers: [.function], characters: "\u{F701}") == .down, "down")
    expect(PaletteKey(keyCode: kVK_ANSI_N, modifiers: [.control], characters: "\u{e}") == .down, "⌃N")
    expect(PaletteKey(keyCode: kVK_Escape, modifiers: [], characters: "\u{1b}") == .close, "escape")
    expect(PaletteKey(keyCode: kVK_ANSI_W, modifiers: [.command], characters: "w") == nil, "⌘W passes")
}

check("palette filters by every word and wraps its highlight") {
    var palette = ShortcutPalette()
    expect(palette.matches == Shortcut.all, "everything to start")
    palette.type("filt")
    expect(palette.matches.map(\.title) == ["Choose filters", "Next owner filter", "Next tag filter", "Clear filters"], "\(palette.matches.map(\.title))")
    palette.type(" tag")
    expect(palette.highlighted?.command == .nextTag, "two words")
    palette.erase()
    palette.erase()
    palette.erase()
    palette.erase()
    palette.move(by: -1)
    expect(palette.highlighted?.command == .clearFilters, "up from the top wraps to the bottom")
    palette.type("zzz")
    expect(palette.highlighted == nil, "nothing matches")
    expect(Set(Shortcut.all.map(\.id)).count == Shortcut.all.count, "titles are unique ids")
}

// MARK: - AppState against a fake GitHub

func branch(_ name: String, owner: String = "me", repo: String = "a", pushed: Bool = false) -> Branch {
    Branch(owner: owner, repo: repo, name: name, directory: clone, updatedAt: base, isPushed: pushed)
}

struct FakeGitHub: GitHubClient {
    let board: Board

    func fetchBoard() async throws -> Board { board }
    func fetchRepos() async throws -> RepoCatalog { RepoCatalog(repos: ["me/a"]) }
}

await check("refresh fills the slots, and tags follow their repos") {
    let defaults = UserDefaults(suiteName: "pigeonhole-checks-\(UUID().uuidString)")!
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("pigeonhole-checks-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let fake = FakeGitHub(board: Board(
        viewer: "me",
        mine: [
            pr("draft", owner: "me", repo: "a", draft: true),
            pr("ready", owner: "org", repo: "x", decision: .approved, approvals: 1),
            pr("waiting", owner: "me", repo: "a", pending: 1),
        ],
        reviews: [pr("theirs", owner: "org", repo: "x")]
    ))
    let state = AppState(connect: { fake }, defaults: defaults, tagStore: TagStore(directory: directory))
    await MainActor.run { state.activityWindow = .all }
    await state.refresh()
    await MainActor.run {
        expect(state.visible(in: .inProgress).map(\.title) == ["draft"], "in progress")
        expect(state.visible(in: .needsAction).map(\.title) == ["ready"], "needs action")
        expect(state.needsActionCount == 1, "dot count")
        expect(state.otherOwners == ["org"], "\(state.otherOwners)")

        // The fixtures date from `base`, more than two weeks before any run of
        // these checks, so a 14 day window hides them all, dot included.
        state.activityWindow = .days14
        expect(state.visible(in: .inProgress).isEmpty, "old draft hidden")
        expect(state.needsActionCount == 0, "dot ignores hidden PRs")
        expect(state.reviewCount == 0, "review badge too")
        state.activityWindow = .all

        let id = state.addTag()
        state.renameTag(id, to: "Work")
        state.toggleRepo("org/x", in: id)
        state.filter.tags = [.tag(id)]
        expect(state.visible(in: .needsAction).count == 1, "tagged one shows")
        expect(state.visible(in: .inReview).isEmpty, "untagged one hides")
        expect(state.filterLabel == "Work", state.filterLabel)
        state.filter.owners = [.personal]
        expect(state.filterLabel == "Personal · Work", state.filterLabel)
        state.deleteTag(id)
        expect(state.filter.tags.isEmpty, "deleting the filtered tag clears the filter")
        expect(TagStore(directory: directory).load().isEmpty, "delete saved")
    }
}

await check("keyboard selection walks the visible board and resets on tab and open") {
    let defaults = UserDefaults(suiteName: "pigeonhole-checks-\(UUID().uuidString)")!
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("pigeonhole-checks-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let fake = FakeGitHub(board: Board(
        viewer: "me",
        mine: [
            pr("draft", owner: "me", repo: "a", draft: true),
            pr("ready", owner: "org", repo: "x", decision: .approved, approvals: 1),
        ],
        reviews: [pr("theirs", owner: "org", repo: "x")]
    ))
    let state = AppState(connect: { fake }, defaults: defaults, tagStore: TagStore(directory: directory))
    await MainActor.run { state.activityWindow = .all }
    await state.refresh()
    await MainActor.run {
        expect(state.selectedItem == nil, "nothing selected until a key")
        state.perform(.move(.down))
        expect(state.selectedItem?.title == "draft", "first press picks the first card")
        state.perform(.move(.right))
        expect(state.selectedItem?.title == "ready", "skips the empty In review column")
        state.filter.owners = [.personal]
        expect(state.selectedItem?.title == "draft", "filtered away, lands on the neighbour")
        state.filter.owners = []

        state.perform(.switchTab)
        expect(state.tab == .reviews && state.selectedItem == nil, "tab switch clears")
        state.perform(.move(.down))
        expect(state.selectedItem?.title == "theirs", "review list")
        state.boardDidOpen()
        expect(state.selectedItem == nil, "opening clears")
    }
}

await check("branches without a PR join In progress, and hidden cards leave") {
    let defaults = UserDefaults(suiteName: "pigeonhole-checks-\(UUID().uuidString)")!
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("pigeonhole-checks-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    var open = pr("open", owner: "me", repo: "a", draft: true)
    open = PullRequest(
        id: open.id, number: 2, title: open.title, url: open.url, owner: "Me", repo: "A",
        branch: "has-pr", author: open.author, isDraft: true, updatedAt: base.addingTimeInterval(10),
        reviewDecision: nil, pendingReviewers: 0, approvals: 0, unresolvedThreads: 0,
        checks: .none, additions: 0, deletions: 0
    )
    let ready = pr("ready", owner: "org", repo: "x", decision: .approved, approvals: 1)
    let fake = FakeGitHub(board: Board(
        viewer: "me", mine: [open, ready], reviews: [], closedHeads: ["me/a:merged"]
    ))
    let scanned = [branch("has-pr"), branch("merged"), branch("fresh", pushed: true), branch("side", owner: "org", repo: "x")]
    let state = AppState(
        connect: { fake }, defaults: defaults, tagStore: TagStore(directory: directory),
        scanBranches: { _ in scanned }
    )
    await MainActor.run {
        state.activityWindow = .all
        expect(state.visible(in: .inProgress).isEmpty, "no branches before the board loads")
    }
    await state.refresh()
    await MainActor.run {
        let titles = state.visible(in: .inProgress).map(\.title)
        expect(titles == ["open", "fresh", "side"], "\(titles)")
        state.filter.owners = [.owner("org")]
        expect(state.visible(in: .inProgress).map(\.title) == ["side"], "owner filter applies to branches")
        expect(state.count(.owner(.owner("org"))) == 2, "counts include branches")
        state.filter.owners = []

        state.activityWindow = .days14
        expect(state.visible(in: .inProgress).isEmpty, "branches keep to the activity window")
        state.activityWindow = .all

        state.hide(.branch(branch("fresh", pushed: true)))
        state.hide(.pullRequest(ready))
        state.hide(.pullRequest(ready))
        expect(state.visible(in: .inProgress).map(\.title) == ["open", "side"], "hidden branch")
        expect(state.visible(in: .needsAction).isEmpty, "hidden PR")
        expect(state.needsActionCount == 0, "hidden PRs don't light the dot")
        expect(state.hidden.map(\.label) == ["me/a · fresh", "org/x#1 ready"], "\(state.hidden.map(\.label))")

        let reopened = AppState(connect: { fake }, defaults: defaults, tagStore: TagStore(directory: directory))
        expect(reopened.hidden == state.hidden, "hidden survives a restart")

        state.unhide(branch("fresh").id)
        expect(state.visible(in: .inProgress).map(\.title) == ["open", "fresh", "side"], "unhidden")
    }
}

await check("cursor walks onto branch cards and copies their name") {
    let defaults = UserDefaults(suiteName: "pigeonhole-checks-\(UUID().uuidString)")!
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("pigeonhole-checks-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let fake = FakeGitHub(board: Board(viewer: "me", mine: [], reviews: []))
    let state = AppState(
        connect: { fake }, defaults: defaults, tagStore: TagStore(directory: directory),
        scanBranches: { _ in [branch("solo")] }
    )
    await MainActor.run { state.activityWindow = .all }
    await state.refresh()
    await MainActor.run {
        state.perform(.move(.down))
        expect(state.selectedItem?.branchName == "solo", "branch selected")
        expect(state.copyText(for: state.selectedItem!) == "solo", "off by default")
        state.copiesTicketKey = true
        expect(state.copyText(for: state.selectedItem!) == "solo", "no key, so the branch")
    }
}

check("branch exclusions are case-insensitive globs where * crosses slashes") {
    let patterns = ["backup/*", "*-old"]
    expect(BranchExclusions.matches("backup/feature/x", patterns: patterns), "prefix")
    expect(BranchExclusions.matches("Menus-OLD", patterns: patterns), "suffix, any case")
    expect(!BranchExclusions.matches("old-menus", patterns: patterns), "must match whole name")
    expect(!BranchExclusions.matches("backups", patterns: patterns), "no partial match")
    expect(!BranchExclusions.matches("anything", patterns: []), "no patterns excludes nothing")
}

await check("excluded branches leave the board, but a PR on one stays") {
    let defaults = UserDefaults(suiteName: "pigeonhole-checks-\(UUID().uuidString)")!
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("pigeonhole-checks-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let open = PullRequest(
        id: "open", number: 2, title: "open", url: URL(string: "https://github.com/me/a/pull/2")!,
        owner: "me", repo: "a", branch: "backup/has-pr", author: "me", isDraft: true,
        updatedAt: base.addingTimeInterval(10), reviewDecision: nil, pendingReviewers: 0,
        approvals: 0, unresolvedThreads: 0, checks: .none, additions: 0, deletions: 0
    )
    let fake = FakeGitHub(board: Board(viewer: "me", mine: [open], reviews: [], closedHeads: []))
    let scanned = [branch("backup/has-pr"), branch("backup/old"), branch("fresh")]
    let state = AppState(
        connect: { fake }, defaults: defaults, tagStore: TagStore(directory: directory),
        scanBranches: { _ in scanned }
    )
    await state.refresh()
    await MainActor.run {
        state.activityWindow = .all
        expect(state.visible(in: .inProgress).map(\.title) == ["open", "backup/old", "fresh"], "off by default")
        state.excludedBranchPatterns = ["backup/*"]
        expect(state.visible(in: .inProgress).map(\.title) == ["open", "fresh"], "excluded branch gone, PR kept")
    }
}

/// Answers for branches whose PRs are too old for the board's own query.
final class FakeHistory: GitHubClient, @unchecked Sendable {
    var past: Set<String> = []
    var fails = false
    var asked: [[String]] = []

    func fetchBoard() async throws -> Board { Board(viewer: "me", mine: [], reviews: [], closedHeads: ["me/a:recent"]) }
    func fetchRepos() async throws -> RepoCatalog { .empty }
    func fetchPastHeads(of branches: [Branch], viewer: String) async throws -> Set<String> {
        asked.append(branches.map(\.name))
        if fails { throw GitHubError.http(502) }
        return past
    }
}

@MainActor
func historyState(_ fake: FakeHistory, _ scanned: [Branch]) -> AppState {
    let state = AppState(
        connect: { fake }, defaults: UserDefaults(suiteName: "pigeonhole-checks-\(UUID().uuidString)")!,
        tagStore: TagStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("pigeonhole-checks-\(UUID().uuidString)")),
        scanBranches: { _ in scanned }
    )
    state.activityWindow = .all
    return state
}

await check("a branch whose PR is too old for the board's query stays off it") {
    let fake = FakeHistory()
    fake.past = ["me/a:ancient"]
    let state = await historyState(fake, [branch("ancient", pushed: true), branch("fresh"), branch("recent")])
    await state.refresh()
    await MainActor.run { expect(state.visible(in: .inProgress).map(\.title) == ["fresh"], "ancient hidden") }
}

await check("only branches that might need a PR are asked about, and a yes is kept") {
    let fake = FakeHistory()
    fake.past = ["me/a:ancient"]
    let state = await historyState(fake, [branch("ancient"), branch("fresh"), branch("recent")])
    await state.refresh()
    await state.refresh()
    expect(fake.asked == [["ancient", "fresh"], ["fresh"]], "\(fake.asked)")
    await MainActor.run { expect(state.visible(in: .inProgress).map(\.title) == ["fresh"], "still hidden") }
}

await check("nothing is asked when every branch has a PR") {
    let fake = FakeHistory()
    let state = await historyState(fake, [branch("recent")])
    await state.refresh()
    expect(fake.asked.isEmpty, "\(fake.asked)")
}

await check("a failed look at old PRs still shows the board") {
    let fake = FakeHistory()
    fake.fails = true
    let state = await historyState(fake, [branch("fresh")])
    await state.refresh()
    expect(!fake.asked.isEmpty, "asked")
    await MainActor.run {
        expect(state.visible(in: .inProgress).map(\.title) == ["fresh"], "card kept")
        expect(state.errorMessage == nil, "no error")
    }
}

await check("rescanning folders checks new branches for old PRs too") {
    let fake = FakeHistory()
    let state = await historyState(fake, [branch("ancient")])
    await state.refresh()
    fake.past = ["me/a:ancient"]
    await state.rescanBranches()
    await MainActor.run { expect(state.visible(in: .inProgress).isEmpty, "ancient hidden") }
}

check("old PRs count when they're yours, from the repo or its parent") {
    let body = """
    {"data":{
     "b0":{"pullRequests":{"nodes":[{"headRefName":"mine","author":{"login":"Me"},"repository":{"name":"A","owner":{"login":"Me"}}}]},"parent":null},
     "b1":{"pullRequests":{"nodes":[{"headRefName":"theirs","author":{"login":"sam"},"repository":{"name":"a","owner":{"login":"me"}}}]},"parent":null},
     "b2":{"pullRequests":{"nodes":[]},"parent":{"pullRequests":{"nodes":[
      {"headRefName":"forked","author":{"login":"me"},"isCrossRepository":true,
       "headRepository":{"name":"a","owner":{"login":"me"}},"repository":{"name":"a","owner":{"login":"org"}}}]}}},
     "b3":null},
     "errors":[{"message":"Resource protected by organization SAML enforcement."}]}
    """
    let keys = try GraphQL.decode(PastHeadsData.self, from: Data(body.utf8)).keys(by: "me")
    expect(keys == ["me/a:mine", "me/a:forked", "org/a:forked"], "\(keys.sorted())")
}

check("the old PR query asks about each branch by variable") {
    let query = Queries.pastHeads(count: 2)
    expect(query.contains("$name1: String!") && query.contains("b1: repository(owner: $owner1, name: $repo1)"), query)
    expect(!query.contains("b2:"), "one per branch")
}

check("ticket keys come from the front of the title, then the branch") {
    func key(_ title: String, branch: String) -> String? {
        BoardItem.pullRequest(PullRequest(
            id: "x", number: 1, title: title, url: URL(string: "https://github.com/a/b/pull/1")!,
            owner: "a", repo: "b", branch: branch, author: "me", isDraft: false, updatedAt: base,
            reviewDecision: nil, pendingReviewers: 0, approvals: 0, unresolvedThreads: 0,
            checks: .none, additions: 0, deletions: 0
        )).ticketKey
    }
    expect(key("KATT-1234 Fix menus", branch: "menus") == "KATT-1234", "title prefix")
    expect(key("[ABC-7]: Fix menus", branch: "menus") == "ABC-7", "bracketed, any prefix")
    expect(key("Fix menus", branch: "feature/KATT-88-menus") == "KATT-88", "branch segment")
    expect(key("Fix KATT-9 menus", branch: "menus") == nil, "mid-title doesn't count")
    expect(key("Fix menus", branch: "katt-1234-menus") == "KATT-1234", "lowercase branch")
    expect(key("Fix katt-9 menus", branch: "menus") == nil, "lowercase title isn't a key")
    expect(key("Fix menus", branch: "release-1.1.0") == nil, "versions aren't keys")
    expect(key("Fix menus", branch: "KATT-12") == "KATT-12", "whole branch")
}

/// Its organizations can change, or fail with nil, between refreshes.
final class FakeMember: GitHubClient, @unchecked Sendable {
    let board: Board
    var organizations: [String]?

    init(mine: [PullRequest] = [], organizations: [String]?) {
        board = Board(viewer: "me", mine: mine, reviews: [])
        self.organizations = organizations
    }

    func fetchBoard() async throws -> Board { board }
    func fetchRepos() async throws -> RepoCatalog { .empty }
    func fetchOrganizations() async throws -> [String] {
        guard let organizations else { throw GitHubError.graphQL("needs read:org") }
        return organizations
    }
}

@MainActor func memberState(_ fake: FakeMember) -> AppState {
    let id = "pigeonhole-checks-\(UUID().uuidString)"
    let state = AppState(
        connect: { fake }, defaults: UserDefaults(suiteName: id)!,
        tagStore: TagStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(id))
    )
    state.activityWindow = .all
    return state
}

await check("an organization with no cards is still in the owner filter") {
    let state = memberState(FakeMember(organizations: ["quiet"]))
    await state.refresh()
    await MainActor.run { expect(state.filterOptions.contains(.owner(.owner("quiet"))), "\(state.filterOptions)") }
}

await check("an organization with cards is listed once") {
    let state = memberState(FakeMember(mine: [pr("one", owner: "org", repo: "x")], organizations: ["org"]))
    await state.refresh()
    await MainActor.run { expect(state.otherOwners == ["org"], "\(state.otherOwners)") }
}

await check("the board still loads when organizations don't") {
    let state = memberState(FakeMember(mine: [pr("one", owner: "org", repo: "x")], organizations: nil))
    await state.refresh()
    await MainActor.run { expect(state.board != nil && state.errorMessage == nil, state.errorMessage ?? "no board") }
}

await check("organizations stay listed when a later refresh can't get them") {
    let fake = FakeMember(organizations: ["quiet"])
    let state = memberState(fake)
    await state.refresh()
    fake.organizations = nil
    await state.refresh()
    await MainActor.run { expect(state.otherOwners == ["quiet"], "\(state.otherOwners)") }
}

check("organizations decode, skipping nulls") {
    let body = #"{"data":{"viewer":{"organizations":{"nodes":[{"login":"northwind"},null]}}}}"#
    let data = try GraphQL.decode(OrganizationsData.self, from: Data(body.utf8))
    expect(data.logins == ["northwind"], "\(data.logins)")
}

await check("hide and undo by key, cycle filters, and the palette runs commands") {
    let defaults = UserDefaults(suiteName: "pigeonhole-checks-\(UUID().uuidString)")!
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("pigeonhole-checks-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let fake = FakeGitHub(board: Board(
        viewer: "me",
        mine: [
            pr("draft", owner: "me", repo: "a", draft: true),
            pr("other", owner: "org", repo: "x", draft: true),
        ],
        reviews: []
    ))
    let state = AppState(connect: { fake }, defaults: defaults, tagStore: TagStore(directory: directory))
    await MainActor.run { state.activityWindow = .all }
    await state.refresh()
    await MainActor.run {
        state.perform(.hide)
        expect(state.hidden.isEmpty, "nothing selected, nothing hidden")
        state.perform(.move(.down))
        state.perform(.hide)
        expect(state.visible(in: .inProgress).map(\.title) == ["other"], "hid the selected card")
        expect(state.selectedItem?.title == "other", "cursor lands on the neighbour")
        state.perform(.undoHide)
        expect(state.hidden.isEmpty, "undo brings it back")
        expect(state.selectedItem?.title == "draft", "and selects it")

        state.perform(.nextOwner)
        expect(state.filter.owners == [.personal], "all → personal")
        state.perform(.nextOwner)
        expect(state.filter.owners == [.owner("org")], "personal → org")
        state.perform(.nextOwner)
        expect(state.filter.owners.isEmpty, "wraps")
        let id = state.addTag()
        state.perform(.nextTag)
        expect(state.filter.tags == [.tag(id)], "any → first tag")
        state.perform(.nextTag)
        expect(state.filter.tags == [.untagged], "→ untagged")
        state.perform(.clearFilters)

        state.perform(.showFilters)
        expect(state.filterOptions == [.owner(.personal), .owner(.owner("org")), .tag(.tag(id)), .tag(.untagged)], "\(state.filterOptions)")
        state.handle(.toggle)
        state.handle(FilterKey.down)
        state.handle(.toggle)
        expect(state.filterIndex == 1 && state.filterLabel == "2 owners", "stays open: \(state.filterLabel)")
        expect(state.visible(in: .inProgress).count == 2 && state.showsOwners, "both show")
        state.handle(FilterKey.up)
        state.handle(FilterKey.up)
        state.handle(.toggle)
        expect(state.filterLabel == "2 owners · Untagged", "wraps to the last: \(state.filterLabel)")
        expect(state.count(.owner(.personal)) == 1 && state.count(.tag(.tag(id))) == 0, "each row counts by itself")
        state.perform(.nextOwner)
        expect(state.filter.owners.isEmpty, "stepping from several starts over")
        state.filter.owners = [.owner("gone")]
        expect(state.filterOptions.contains(.owner(.owner("gone"))), "a picked owner with no cards can be unpicked")
        state.handle(FilterKey.close)
        expect(state.filterIndex == nil, "escape closes it")
        expect(FilterKey(keyCode: kVK_ANSI_J, modifiers: [], characters: "j") == .down && FilterKey(keyCode: kVK_ANSI_O, modifiers: [], characters: "o") == nil, "keys")
        state.perform(.clearFilters)
        expect(state.filter == BoardFilter(), "cleared")

        state.perform(.showShortcuts)
        expect(state.palette != nil, "? opens")
        state.handle(.type("?"))
        expect(state.palette == nil, "? closes while the filter is empty")
        state.perform(.showShortcuts)
        state.handle(.type("reviews"))
        state.handle(.run)
        expect(state.palette == nil && state.tab == .reviews, "running closes and performs")
        var opened = false
        state.onOpenSettings = { opened = true }
        state.perform(.showShortcuts)
        state.handle(.type("sett"))
        state.handle(.run)
        expect(opened, "settings through the app delegate")
        state.perform(.showShortcuts)
        state.boardDidOpen()
        expect(state.palette == nil, "reopening the board starts closed")
    }
}

if CommandLine.arguments.count == 1 {
    for group in groups.values { await group() }
}
finish()
