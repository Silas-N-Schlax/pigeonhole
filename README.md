# Pigeonhole

A pigeonhole cabinet is the wall of wooden slots an old mailroom sorted
letters into. Pigeonhole does the same with your GitHub pull requests, from
the menu bar, and opens each one as a diff you can stage, commit, push and
merge from.

It's free, runs on macOS 14 or later, and uses the GitHub CLI's login, so
there's no token to set up. [Install it](#install).

![The board, sorting PRs into In progress, In review and Needs action](docs/screenshots/board-mailroom.png)

## What it does

- **Three slots.** In progress holds your drafts, plus branches in your local
  clones that have no PR yet, pushed or not. In review holds PRs waiting
  on reviewers. Needs action holds anything waiting on you: changes
  requested, unresolved comments, failing CI, or approved and ready to merge.
- **Reviews tab** for PRs where your review was requested.
- **Every org at once.** Filter by any mix of owners (yourself and your
  orgs, even ones with no cards right now) and your own tags.
- **Tags** for repos you care about, with a name and color, shown on every
  card. Filter by several at once, or by Untagged. The repo picker lists every repo in
  your account and each of your orgs, searchable and filterable by owner.
- **Click a card** to open its diff. Hold ⌘ (or press ⌘Return) to open it on
  GitHub and copy its branch name instead. Settings can swap the two.
  Turn on "Copy the ticket key" in Settings to copy a key like KATT-1234
  instead, from the front of the PR title or else the branch; any
  tracker's prefix works, and cards without one still copy the branch. A pushed branch opens GitHub's compare page, ready for its PR; one that
  isn't pushed yet opens its clone in Finder. **⌥⌘P** (changeable) shows or
  hides the board from anywhere, and hiding it hands focus back to the app
  you were in.
- **Uncommitted work shows.** A card says how many files you've changed but
  not committed. A default branch gets a card while it has some.
- **Right click a card**, or select it and press X, to hide it. Hidden cards
  are listed in Settings, where you can bring them back, and U brings back
  the last one straight from the board.
- **Keyboard driven.** Arrow keys (or H J K L) move between cards, Return
  opens one, C copies its branch (or ticket key), X hides it and U brings it back. Tab (or 1
  and 2) switches tabs, F opens the filters, O and T step through
  owners and tags one at a time, ⌫ clears them, R refreshes, comma opens Settings and Escape closes.
- **Shortcut palette.** Press **?** for every shortcut in one searchable
  list. Type to filter, then Return runs the one that's lit.
- **Activity window.** By default only PRs with activity in the last 30 days,
  and branches with a commit in that time, show. You can pick 14, 60 or 90 days, a year, or everything.
- Six themes, two light and four dark, plus six font pairs and three text
  sizes.

## Diff windows

![A diff window with staged and unstaged files beside the whole file](docs/screenshots/diff.png)

One window per folder, so each clone or worktree keeps to its own branch. It
updates as you save. A PR opens in the folder you're changing it in, even a
worktree that's on the PR's commit without its branch checked out.

- **Stage, undo and commit** by file or by change. Anything you undo can be
  put back with ⌘Z. The message box turns orange when a commit's name passes 50
  characters and red past 72, where GitHub cuts it off. You can still commit.
- **The whole file**, or only the changes, in one column or side by side,
  colored with your VS Code theme when it's installed. ⌘+ and ⌘- change the
  size of the code and nothing else.
- **Find** (⌘F) looks through the code on screen, folded lines too, starting
  with whatever you've highlighted. ↩ and ⇧↩, or ⌘G and ⇧⌘G, step through
  what it finds.
- **Sync** pulls and pushes. It never force pushes or switches branches.
- **Look at anything** from the menu above the files: what isn't committed, the
  entire PR or any one commit. A branch without a PR is compared with the one
  it was cut from, so a new one starts out empty. 2 flips between the entire PR and your
  current changes, 3 opens the menu, and [ and ] step through the commits,
  latest first. You stay on the file you were reading.
- **Stashes** open over the window to look through, apply, pop or delete.
- **Where a PR goes** is at the top, next to its branch. Double-click
  that bar to fill the screen, and again to go back.
- **The PR** opens over it too (⌘I), with its description, tables, pictures,
  emoji and all. Each review keeps its line comments under it, with the code
  they're about. Read, reply, resolve, and merge from the bottom. Once it's
  merged or closed, a button deletes its branch on GitHub or puts it back.
- **Stacks** are PRs that build on each other. When yours do, one button makes
  them a [GitHub stack](https://docs.github.com/en/pull-requests/get-started/about-stacked-prs).
  The stack runs down the side of the PR: click one, or press [ and ], to move
  through it, then merge the whole stack or only up to the one you pick.
  GitHub merges all of what you picked or none of it.
- **Review** (⌘R) opens a box to write in, then comment, request changes or
  approve. Only an approval can go without words, and on your own PR you can
  only comment.
- **Add reviewers** (⇧⌘R) asks people or a whole team to review an open PR. Your
  picks are kept per repo and start out empty. A draft PR also gets a button
  that makes it ready for review.
- **⌘K** goes to another branch or PR, a file or a command. It stays in the
  same window; ⌃-click, or ⌃↩, opens a new one. A card on the board always
  gets its own. PRs, branches and worktrees with the same card number, like
  KATT-1234, are grouped at the top, whatever repo they're in.
- **Windows stay open** when you click away, unlike the board. ⌘Tab comes back
  to them, and ⌘` and ⇧⌘` step through the ones you have open.
- **?** lists every shortcut, and Settings can change them. **⌥⌘G** shows or
  hides the windows from any app.

A PR with no local copy opens read-only, straight from GitHub.

![Finding a word in the open file](docs/screenshots/diff-find.png)

![Two versions side by side](docs/screenshots/diff-side-by-side.png)

![Picking what to look at](docs/screenshots/diff-scope.png)

![One commit from a PR](docs/screenshots/diff-commit.png)

![Writing a review](docs/screenshots/diff-review.png)

![Picking reviewers for a draft PR](docs/screenshots/diff-reviewers.png)

![A PR's description](docs/screenshots/diff-pull-request.png)

![Comments on a PR](docs/screenshots/diff-comments.png)

![A stack, picking how much of it to merge](docs/screenshots/diff-stack-menu.png)

![PRs that could be a stack](docs/screenshots/diff-stack-offer.png)

![Merging a PR, in the Mailroom theme](docs/screenshots/diff-merge.png)

![A merged PR, with a button to delete its branch](docs/screenshots/diff-delete-branch.png)

![Stashes](docs/screenshots/diff-stashes.png)

## More of the board

![The Walnut theme](docs/screenshots/board-walnut.png)

![Reviews waiting on you](docs/screenshots/reviews.png)

![The shortcut palette over the board](docs/screenshots/shortcuts.png)

<p>
  <img src="docs/screenshots/settings-appearance.png" width="49%" alt="Appearance settings with six themes and font presets">
  <img src="docs/screenshots/settings-tags.png" width="49%" alt="Tag editor with color swatches and a repo picker">
</p>

Branches come from the folders picked in Settings (by default `~/code`,
`~/Developer`, `~/Projects`, `~/src` or `~/dev`, whichever exist, plus any
other folder in your home that holds a clone), searched
three folders deep for clones with a GitHub `origin`. A branch counts as
yours when its newest commit's author matches the repo's `user.email`.
Pigeonhole skips the default branch unless it has uncommitted work, branches whose upstream is gone, and
any branch that has had a PR of yours, open, closed or merged. Settings can
also exclude branches by name with globs like `backup/*` or `*-old`, for
branches that have no PR. The board
never fetches, so pushes from other machines show up once your clone has
fetched them. An open diff window does fetch its own clone.

The board only reads. A diff window changes your files, your clone or GitHub
only when you press something that says so. Pigeonhole borrows the GitHub CLI's login, so there's no token to
create, nothing goes in the Keychain, and one login covers every org you've
authorized `gh` for. It talks to `api.github.com`, to GitHub
for profile pictures, and to your remotes through your own `git`.

## Requirements

- macOS 14 or later
- A Swift toolchain. The Command Line Tools are enough:
  `xcode-select --install`
- The [GitHub CLI](https://cli.github.com), signed in:
  `brew install gh && gh auth login`

## Install

```sh
git clone https://github.com/Silas-N-Schlax/pigeonhole.git
cd pigeonhole
Scripts/create-signing-cert.sh   # optional, once per machine, asks for your password
Scripts/build-app.sh             # builds, installs to /Applications, opens it
```

Look for the cubbies in your menu bar. Left click opens the board; right
click has Refresh, Settings and Quit. To update later, `git pull` and run
`Scripts/build-app.sh` again.

The signing certificate gives every build the same signature, which keeps
"Open at login" pointing at the right app across rebuilds. Without it the
build falls back to ad-hoc signing and still works.

## Missing PRs from an org?

That org probably restricts OAuth apps or uses SAML single sign-on. Run
`gh auth refresh`, or authorize the GitHub CLI for that org on github.com.
The rest of the board keeps working either way.

## Development

```sh
swift build                                       # debug build
swift run PigeonholeChecks                        # logic checks
swift run PigeonholeSnapshots docs/screenshots    # regenerate these screenshots
```

The screenshots are rendered from made-up sample data, never real PRs.

The app's icon is drawn in `Mark.swift`. After changing it, save it again:

```sh
swift run PigeonholeSnapshots dist icon
iconutil -c icns dist/AppIcon.iconset -o Resources/AppIcon.icns
```

## License

[MIT](LICENSE), for the code in this repo. JetBrains Mono comes with its own
license, in `Resources/Fonts/JetBrainsMono/OFL.txt`.
