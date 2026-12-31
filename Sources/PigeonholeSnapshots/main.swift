import AppKit
@testable import PigeonholeCore
import PigeonholeDiff
import SwiftUI

// `swift run PigeonholeSnapshots <dir>` writes the README screenshots there.
// Everything shown is made up; nothing reaches GitHub.

let outputDirectory = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "docs/screenshots")
let viewer = "you"

func sample(
    _ title: String, _ owner: String, _ repo: String, number: Int, branch: String,
    hoursAgo: Double, draft: Bool = false, decision: ReviewDecision? = .reviewRequired,
    pending: Int = 0, approvals: Int = 0, unresolved: Int = 0,
    checks: CheckState = .passing, author: String = viewer,
    additions: Int = 40, deletions: Int = 12
) -> PullRequest {
    PullRequest(
        id: "\(owner)/\(repo)#\(number)", number: number, title: title,
        url: URL(string: "https://github.com/\(owner)/\(repo)/pull/\(number)")!,
        owner: owner, repo: repo, branch: branch, author: author, isDraft: draft,
        updatedAt: Date().addingTimeInterval(-hoursAgo * 3_600), reviewDecision: decision,
        pendingReviewers: pending, approvals: approvals, unresolvedThreads: unresolved,
        checks: checks, additions: additions, deletions: deletions
    )
}

let board = Board(
    viewer: viewer,
    mine: [
        sample("Menu bar scaffold", viewer, "pigeonhole", number: 3, branch: "first-mockup", hoursAgo: 1, draft: true, checks: .none),
        sample("Stop contact button spam", "fieldkit", "site", number: 51, branch: "contact-throttle", hoursAgo: 50, draft: true),
        sample("Appearance presets for the dropdown", viewer, "keystats", number: 11, branch: "menubar-presets", hoursAgo: 96, draft: true, checks: .failing),
        sample("Add export button to reports", "northwind", "web", number: 142, branch: "reports-export", hoursAgo: 48, pending: 2),
        sample("Cache tax rates per county", viewer, "abacus", number: 27, branch: "county-rate-cache", hoursAgo: 5, approvals: 1, checks: .running),
        sample("Copy link from the tab menu", viewer, "switchboard", number: 9, branch: "copy-tab-link", hoursAgo: 26, pending: 1),
        sample("Event menus", "northwind", "web", number: 138, branch: "event-menus", hoursAgo: 72, unresolved: 3),
        sample("Add fundraiser link to navbar", "fieldkit", "site", number: 49, branch: "fundraiser-link", hoursAgo: 24, decision: .approved, approvals: 1),
        sample("Move webhook to an env var", "northwind", "api", number: 88, branch: "webhook-env", hoursAgo: 6, checks: .failing),
    ],
    reviews: [
        sample("Swap to the new color tokens", "fieldkit", "site", number: 53, branch: "tokens", hoursAgo: 0.4, author: "morgan", additions: 240, deletions: 198),
        sample("Bulk import for vendors", "northwind", "api", number: 91, branch: "bulk-import", hoursAgo: 3, author: "reese", additions: 412, deletions: 37),
        sample("Fix timezone on weekly report", "northwind", "web", number: 145, branch: "tz-fix", hoursAgo: 26, author: "kai", additions: 18, deletions: 6),
    ]
)

let branches = [
    Branch(owner: viewer, repo: "abacus", name: "rate-limit-retries", directory: URL(fileURLWithPath: "/tmp"),
           updatedAt: Date().addingTimeInterval(-3 * 3_600), isPushed: false),
    Branch(owner: "northwind", repo: "web", name: "invoice-pdf-footer", directory: URL(fileURLWithPath: "/tmp"),
           updatedAt: Date().addingTimeInterval(-30 * 3_600), isPushed: true),
]

struct SampleGitHub: GitHubClient {
    func fetchBoard() async throws -> Board { board }
    func fetchOrganizations() async throws -> [String] { ["fieldkit", "juniper", "northwind"] }

    func fetchRepos() async throws -> RepoCatalog {
        RepoCatalog(repos: [
            "\(viewer)/pigeonhole", "\(viewer)/abacus", "\(viewer)/keystats", "\(viewer)/switchboard",
            "northwind/web", "northwind/api", "northwind/billing", "northwind/infra", "fieldkit/site",
        ])
    }
}

@MainActor
func makeState(theme: Theme) async -> AppState {
    let scratch = FileManager.default.temporaryDirectory
        .appendingPathComponent("pigeonhole-snapshots-\(UUID().uuidString)")
    let state = AppState(
        connect: { SampleGitHub() },
        defaults: UserDefaults(suiteName: "pigeonhole-snapshots-\(UUID().uuidString)")!,
        tagStore: TagStore(directory: scratch),
        scanBranches: { _ in branches },
        scanCheckouts: { _ in
            func folder(_ owner: String, _ repo: String, _ branch: String, _ files: Int, isDefault: Bool = false) -> Checkout {
                Checkout(directory: URL(fileURLWithPath: "/tmp/\(repo)"), owner: owner, repo: repo, branch: branch,
                         isDefaultBranch: isDefault, changedFiles: files, changedAt: Date().addingTimeInterval(-720))
            }
            return [
                folder("northwind", "web", "event-menus", 4), folder(viewer, "abacus", "rate-limit-retries", 2),
                folder(viewer, "switchboard", "main", 1, isDefault: true),
            ]
        }
    )
    state.themeID = theme.id
    let client = state.addTag()
    state.renameTag(client, to: "Client")
    state.setColor(client, slot: 1)
    state.toggleRepo("northwind/web", in: client)
    state.toggleRepo("northwind/api", in: client)
    let side = state.addTag()
    state.renameTag(side, to: "Side projects")
    state.setColor(side, slot: 3)
    for repo in ["pigeonhole", "abacus", "keystats"] { state.toggleRepo("\(viewer)/\(repo)", in: side) }
    let volunteer = state.addTag()
    state.renameTag(volunteer, to: "Volunteer")
    state.setColor(volunteer, slot: 5)
    state.toggleRepo("fieldkit/site", in: volunteer)
    await state.refresh()
    await state.loadReposIfNeeded()
    return state
}

/// Draws through a real window so native controls (switches, menus, text
/// fields) render as they do in the app, at 2x for Retina.
@MainActor
func snapshot<V: View>(_ view: V, size: CGSize, dark: Bool, padding: CGFloat, to name: String) {
    let backdrop = dark ? NSColor(white: 0.08, alpha: 1) : NSColor(white: 0.9, alpha: 1)
    let framed = view
        .frame(width: size.width, height: size.height)
        .shadow(color: .black.opacity(dark ? 0.5 : 0.18), radius: 18, y: 8)
        .padding(padding)
        .background(Color(nsColor: backdrop))
    let hosting = NSHostingView(rootView: framed)
    let total = NSSize(width: size.width + padding * 2, height: size.height + padding * 2)
    hosting.frame = NSRect(origin: .zero, size: total)
    let window = NSWindow(
        contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false
    )
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = hosting
    window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
    window.orderFrontRegardless()
    RunLoop.main.run(until: Date().addingTimeInterval(0.6))
    hosting.layoutSubtreeIfNeeded()

    let scale: CGFloat = 2
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(total.width * scale), pixelsHigh: Int(total.height * scale),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else { return }
    rep.size = total
    hosting.cacheDisplay(in: hosting.bounds, to: rep)
    window.orderOut(nil)
    let url = outputDirectory.appendingPathComponent(name)
    try? rep.representation(using: .png, properties: [:])?.write(to: url)
    print("wrote \(url.path)")
}

@MainActor
func run() async {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)
    try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

    let light = await makeState(theme: .mailroom)
    let boardView = ThemedRoot { BoardView(openSettings: {}, close: {}) }.environment(light)
    snapshot(boardView, size: AppConfig.Window.boardSize, dark: false, padding: 40, to: "board-mailroom.png")

    let dark = await makeState(theme: .walnut)
    snapshot(
        ThemedRoot { BoardView(openSettings: {}, close: {}) }.environment(dark),
        size: AppConfig.Window.boardSize, dark: true, padding: 40, to: "board-walnut.png"
    )

    light.filter = BoardFilter(owners: [.personal, .owner("northwind")], tags: Set(light.tags.prefix(2).map { .tag($0.id) }))
    light.filterIndex = 1
    snapshot(boardView, size: AppConfig.Window.boardSize, dark: false, padding: 40, to: "filters.png")
    light.filterIndex = nil
    light.filter = BoardFilter()

    light.tab = .reviews
    snapshot(boardView, size: AppConfig.Window.boardSize, dark: false, padding: 40, to: "reviews.png")
    light.tab = .mine

    light.perform(.move(.right))
    light.perform(.move(.right))
    light.perform(.showShortcuts)
    snapshot(boardView, size: AppConfig.Window.boardSize, dark: false, padding: 40, to: "shortcuts.png")
    light.perform(.showShortcuts)

    let settingsSize = AppConfig.Window.settingsSize
    let rounded = { (tab: SettingsTab) in
        ThemedRoot { SettingsView(tab: tab) }
            .environment(light)
            .clipShape(RoundedRectangle(cornerRadius: AppConfig.Window.cornerRadius, style: .continuous))
    }
    snapshot(rounded(.appearance), size: settingsSize, dark: false, padding: 40, to: "settings-appearance.png")
    snapshot(rounded(.tags), size: settingsSize, dark: false, padding: 40, to: "settings-tags.png")
    snapshot(rounded(.general), size: settingsSize, dark: false, padding: 40, to: "settings-general.png")
    snapshot(rounded(.shortcuts), size: settingsSize, dark: false, padding: 40, to: "settings-shortcuts.png")
}

/// A diff window as macOS draws it, title bar buttons and all.
@MainActor
func snapshot(_ session: DiffSession, _ state: AppState, to name: String) async {
    let size = CGSize(width: 1280, height: 800)
    let window = DiffWindow(session: session, state: state)
    let hosting = window.contentView!
    window.setFrame(NSRect(origin: NSPoint(x: -10_000, y: -10_000), size: size), display: false)
    window.orderFrontRegardless()
    for _ in 0..<10 {
        try? await Task.sleep(for: .milliseconds(80))
        hosting.layoutSubtreeIfNeeded()
        window.placeButtons()
    }
    guard let frame = hosting.superview,
          let rep = NSBitmapImageRep(
              bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
              samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
          ) else { return }
    rep.size = size
    frame.cacheDisplay(in: frame.bounds, to: rep)
    window.orderOut(nil)
    let url = outputDirectory.appendingPathComponent(name)
    try? rep.representation(using: .png, properties: [:])?.write(to: url)
    print("wrote \(url.path)")
}

@MainActor
func runDiffs() async throws {
    let project = try SampleProject()
    defer { project.remove() }
    drawFaces()
    SampleStack.drawPicture()
    CodeStyle.editorFamilies = await SyntaxHighlighter.shared.fontFamilies
    let pr = board.mine.first { $0.branch == "event-menus" }!

    func open(_ theme: Theme, ready: Bool = false, draft: Bool = false, merged: Bool = false, branchDeleted: Bool = false, author: String = "you", stack: PullRequestStack? = nil) async -> (DiffSession, AppState) {
        let state = AppState(
            connect: { SampleReview(isReady: ready, isDraft: draft, isMerged: merged, isBranchDeleted: branchDeleted, author: author, stack: stack) },
            defaults: UserDefaults(suiteName: "pigeonhole-snapshots-\(UUID().uuidString)")!,
            tagStore: TagStore(directory: project.root), scanBranches: { _ in branches },
            scanCheckouts: { _ in [Checkout(directory: project.folder, owner: "northwind", repo: "web", branch: "event-menus", changedFiles: 4)] }
        )
        state.themeID = theme.id
        await state.refresh()
        let session = state.diffSession(for: state.target(for: .pullRequest(pr)))
        await session.checkForUpdates(quietly: true)
        await session.settle()
        return (session, state)
    }

    let (dark, darkState) = await open(.walnut)
    dark.selectedFile = "work|app/models/menu.rb"
    await dark.settle()
    await snapshot(dark, darkState, to: "diff.png")
    dark.message = "Show the menu for each event on its own page, with prices"
    await snapshot(dark, darkState, to: "diff-long-message.png")
    dark.message = "Show the menu for each event on its own page, with prices and what each guest picked"
    await snapshot(dark, darkState, to: "diff-longer-message.png")
    dark.message = ""
    dark.perform(.sideBySide)
    await snapshot(dark, darkState, to: "diff-side-by-side.png")
    dark.perform(.sideBySide)
    dark.perform(.find)
    dark.search(for: "menu_items")
    await dark.settle()
    dark.perform(.nextMatch)
    await snapshot(dark, darkState, to: "diff-find.png")
    dark.closeFind()
    dark.perform(.sync)
    await snapshot(dark, darkState, to: "diff-sync.png")
    dark.perform(.sync)
    dark.perform(.history)
    await dark.settle()
    dark.perform(.scopes)
    await snapshot(dark, darkState, to: "diff-scope.png")
    dark.perform(.scopes)
    for _ in 0..<3 { dark.perform(.olderCommit) }
    await dark.settle()
    await snapshot(dark, darkState, to: "diff-commit.png")
    dark.perform(.history)
    await dark.settle()
    dark.perform(.pullRequest)
    await snapshot(dark, darkState, to: "diff-pull-request.png")
    dark.overlay = nil
    dark.openThread("t1")
    await snapshot(dark, darkState, to: "diff-comments.png")
    dark.perform(.stashes)
    await snapshot(dark, darkState, to: "diff-stashes.png")
    dark.perform(.goTo)
    await snapshot(dark, darkState, to: "diff-go-to.png")

    let (draft, draftState) = await open(.walnut, draft: true)
    draft.selectedFile = "work|app/models/menu.rb"
    await draft.settle()
    await snapshot(draft, draftState, to: "diff-draft.png")
    draft.perform(.reviewers)
    await draft.loadReviewers()
    for choice in draft.reviewerRows where ["web", "Priya"].contains(choice.id) { draft.toggle(choice) }
    await snapshot(draft, draftState, to: "diff-reviewers.png")

    let (review, reviewState) = await open(.walnut, author: "Marcus")
    review.selectedFile = "work|app/models/menu.rb"
    await review.settle()
    review.perform(.review)
    review.reviewText = "Works well on my phone now. Could the prices line up on the right?"
    await snapshot(review, reviewState, to: "diff-review.png")

    let (light, lightState) = await open(.mailroom, ready: true)
    light.selectedFile = "work|app/models/menu.rb"
    light.perform(.pullRequest)
    await light.settle()
    await snapshot(light, lightState, to: "diff-merge.png")
    light.perform(.pullRequest)
    await snapshot(light, lightState, to: "diff-mailroom.png")

    for (isDeleted, name) in [(false, "delete"), (true, "restore")] {
        let (merged, state) = await open(.walnut, ready: true, merged: true, branchDeleted: isDeleted)
        merged.perform(.pullRequest)
        await merged.settle()
        await snapshot(merged, state, to: "diff-\(name)-branch.png")
    }

    for (theme, name) in [(Theme.walnut, "stack"), (.mailroom, "stack-light")] {
        let (stacked, state) = await open(theme, ready: true, stack: SampleStack.stack(isMade: true))
        stacked.perform(.pullRequest)
        await stacked.settle()
        await snapshot(stacked, state, to: "diff-\(name).png")
        stacked.isMergeMenuOpen = true
        await snapshot(stacked, state, to: "diff-\(name)-menu.png")
        stacked.startStackMerge(upTo: 141)
        await snapshot(stacked, state, to: "diff-\(name)-merge.png")
    }
    let (chain, chainState) = await open(.walnut, ready: true, stack: SampleStack.stack(isMade: false))
    chain.perform(.pullRequest)
    await chain.settle()
    await snapshot(chain, chainState, to: "diff-stack-offer.png")
}

/// Every size macOS asks for, ready for `iconutil`.
@MainActor
func writeIcon() throws {
    let folder = outputDirectory.appendingPathComponent("AppIcon.iconset")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for points in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let pixels = points * scale
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ) else { continue }
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            MarkImage.appIcon().draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
            let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
            try rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name))
        }
    }
}

if CommandLine.arguments.dropFirst(2).first == "icon" {
    try writeIcon()
    exit(0)
}
if CommandLine.arguments.dropFirst(2).first != "diffs" { await run() }
try await runDiffs()
