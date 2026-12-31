import CoreGraphics
import Foundation

/// Every tunable number in one place, so nothing gets hardcoded twice.
public enum AppConfig {
    public enum Window {
        public static let boardSize = CGSize(width: 780, height: 560)
        public static let settingsSize = CGSize(width: 460, height: 640)
        public static let cornerRadius = Radius.window
        /// The tag picker's scrolling repo list.
        public static let repoListHeight: CGFloat = 260
        /// Gap between the menu bar and the top of the board.
        public static let dropBelowMenuBar: CGFloat = 6
    }

    public enum Board {
        /// How long the footer shows "Copied …" after pressing c.
        public static let noticeSeconds = 2.0
        /// Gap between the window's edge and the slots or review rows.
        public static let padding: CGFloat = 12
        /// Inset of the cards inside their slot.
        public static let slotInset: CGFloat = 6
        public static let paletteWidth: CGFloat = 420
        public static let paletteListHeight: CGFloat = 336
        public static let paletteInset: CGFloat = 6
        public static let paletteRowHeight: CGFloat = 32
        public static let keyCapHeight: CGFloat = 18
        public static let filterMenuWidth: CGFloat = 236
        public static let filterMenuHeight: CGFloat = 380
        /// Just under the filter button, lined up with its right edge.
        public static let filterMenuTop: CGFloat = 44
        public static let filterMenuTrailing: CGFloat = 54
    }

    /// Corner radii, each built from the shape inside it plus the gap
    /// between the two, so every nested pair of curves stays concentric.
    /// Change an inner one and everything around it follows.
    public enum Radius {
        public static let card: CGFloat = 10
        public static let halo = card + 3
        public static let slot = card + Board.slotInset
        public static let window = slot + Board.padding

        public static let keyCap: CGFloat = 5
        public static let paletteRow = keyCap + (Board.paletteRowHeight - Board.keyCapHeight) / 2
        public static let row: CGFloat = 7
        public static let button: CGFloat = 8
        public static let sheet: CGFloat = 14

        public static let palette = paletteRow + Board.paletteInset

        public static let segment: CGFloat = 6
        public static let segmentTrack = segment + 2

        public static let field: CGFloat = 8
        public static let tagEditorPadding: CGFloat = 12
        public static let tagEditor = field + tagEditorPadding

        public static let themePreview: CGFloat = 6
        public static let themeCardPadding: CGFloat = 8
        public static let themeCard = themePreview + themeCardPadding

        /// Settings cards sit this far in from the window's own corners.
        public static let settingsPadding = window - card
    }

    public enum Motion {
        public static let quick = 0.14
        public static let settle = 0.28
    }

    public enum Diff {
        public static let windowSize = CGSize(width: 1440, height: 900)
        public static let windowMinimum = CGSize(width: 860, height: 520)
        public static let headerHeight: CGFloat = 46
        /// Seconds between asking whether a PR can merge, and how often.
        public static let mergeCheckDelay: Double = 3
        public static let mergeCheckTries = 5
        /// Clears the window's own close, minimise and zoom buttons.
        public static let trafficLights: CGFloat = 80
        public static let sideWidth: CGFloat = 268
        public static let fileRowHeight: CGFloat = 30
        public static let scopeMenuWidth: CGFloat = 400
        public static let scopeButtonHeight: CGFloat = 32
        public static let codeSize: CGFloat = 13.5
        /// How far ⌘- and ⌘+ go.
        public static let codeSizes: ClosedRange<CGFloat> = 9.5...27.5
        public static let codeLineHeight: CGFloat = 22
        public static let gutterWidth: CGFloat = 72
        public static let foldHeight: CGFloat = 30
        public static let fileHeaderHeight: CGFloat = 54
        /// Longer lines get cut off on screen. Nobody reads that far across.
        public static let longestLine = 5_000
        public static let freshSeconds = 2.4
        public static let toastSeconds = 6.0
        public static let errorSeconds = 12.0
        public static let stashSize = CGSize(width: 920, height: 600)
        public static let pullRequestWidth: CGFloat = 880
        /// Code shown above a comment on one line, and above one on many.
        public static let excerptLines = 4
        public static let longestExcerpt = 14
        public static let pullRequestHeight: CGFloat = 800
        public static let stackWidth: CGFloat = 272
        /// Seconds between asking whether a stack has merged, and how often.
        public static let stackMergeDelay: Double = 1.5
        public static let stackMergeTries = 200
        public static let mergeMenuWidth: CGFloat = 340
        /// Past this a line of prose is hard to follow back.
        public static let proseWidth: CGFloat = 640
        public static let imageHeight: CGFloat = 460
        public static let maxImageBytes = 25_000_000
        public static let reviewWidth: CGFloat = 600
        public static let reviewersWidth: CGFloat = 330
        public static let reviewersListHeight: CGFloat = 320
        public static let findWidth: CGFloat = 330
        public static let menuWidth: CGFloat = 500
        public static let menuListHeight: CGFloat = 424
        public static let avatar: CGFloat = 32
        /// Git's usual advice for a commit's first line, and where GitHub
        /// cuts it off.
        public static let subjectAdvice = 50
        public static let subjectCutoff = 72
    }

    public enum Dock {
        /// Long enough for the app behind to finish coming forward. Sooner,
        /// and it can take the focus back.
        public static let arrivalDelay = 0.1
        /// How long to wait for another app to come forward at all.
        public static let arrivalPatience = 0.3
    }

    public enum Refresh {
        public static let minuteOptions = [2, 5, 10]
        public static let defaultMinutes = 5
        /// Opening the board only refreshes when the last fetch is older
        /// than this, so flicking it open and shut costs no rate limit.
        public static let staleAfter: TimeInterval = 60
    }

    public enum Search {
        public static let pageSize = 100
        /// Pages of 100 people and teams to pick reviewers from.
        public static let maxReviewerPages = 10
        public static let mine = "is:pr is:open author:@me archived:false sort:updated-desc"
        public static let reviews = "is:pr is:open review-requested:@me archived:false sort:updated-desc"
        /// Closed and merged PRs, so a branch that already had its PR
        /// doesn't come back as one that still needs one. Only the newest
        /// `pageSize`; branches not among them are looked up by name.
        public static let closed = "is:pr is:closed author:@me archived:false sort:updated-desc"
        /// Branches looked up in one request.
        public static let pastBranchesPerPage = 25
        /// Newest PRs read per branch name, to find one of yours among forks.
        public static let pastPullsPerBranch = 20
        /// Pages of 100 per repo list in the tag picker, so a huge org can't
        /// stall Settings.
        public static let maxRepoPages = 10
        /// Pages of 100 open PRs looked through for ones that build on yours.
        public static let maxStackPages = 3
        /// Whole files asked for at once, to go with a PR's changes.
        public static let filesPerPage = 25
        /// Pages of 100 conversations on one PR.
        public static let maxThreadPages = 10
    }

    public enum Branches {
        /// Folders under your home searched for repos on first run, listed
        /// first. Any other home folder holding a clone joins them.
        public static let defaultFolders = ["code", "Developer", "Projects", "src", "dev"]
        /// How many folders below each chosen folder to look for repos.
        public static let searchDepth = 3
        public static let rescanDelay = 0.6
        /// Clones looked at side by side.
        public static let parallelScans = 6
        public static let skippedFolders: Set<String> = ["node_modules", "vendor", "Pods", "build", "dist"]
        /// Home folders never probed for clones on first run. Desktop,
        /// Documents and Downloads would each raise a macOS privacy prompt.
        public static let skippedHomeFolders: Set<String> = [
            "Applications", "Desktop", "Documents", "Downloads", "Library",
            "Movies", "Music", "Pictures", "Public",
        ]
    }

    public enum Defaults {
        public static let themeID = "themeID"
        public static let fontPresetID = "fontPresetID"
        public static let textSize = "textSize"
        public static let refreshMinutes = "refreshMinutes"
        public static let showActionDot = "showActionDot"
        public static let activityWindow = "activityWindow"
        public static let hotKey = "hotKey"
        public static let branchFolders = "branchFolders"
        public static let hidden = "hidden"
        public static let copiesTicketKey = "copiesTicketKey"
        public static let excludedBranchPatterns = "excludedBranchPatterns"
    }

    public static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Pigeonhole", isDirectory: true)
    }
}
