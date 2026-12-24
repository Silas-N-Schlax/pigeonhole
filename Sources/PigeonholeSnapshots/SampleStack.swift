import AppKit
@testable import PigeonholeCore

/// Four made-up PRs on top of each other, and a description worth reading.
enum SampleStack {
    static func stack(isMade: Bool) -> PullRequestStack {
        func layer(_ number: Int, _ title: String, _ branch: String, on base: String, isDraft: Bool = false, unresolved: Int = 0) -> StackLayer {
            StackLayer(
                id: "s\(number)", number: number, title: title, url: URL(string: "https://github.com/northwind/web/pull/\(number)")!, author: "you",
                branch: branch, base: base, headCommit: "c\(number)", isDraft: isDraft, unresolved: unresolved, isStacked: isMade
            )
        }
        return PullRequestStack(number: isMade ? 12 : nil, base: "main", layers: [
            layer(136, "Add a price to menu items", "item-prices", on: "main"),
            layer(138, "Event menus", "event-menus", on: "item-prices"),
            layer(141, "Let guests pick their meal", "meal-picks", on: "event-menus", unresolved: 2),
            layer(144, "Print a kitchen list", "kitchen-list", on: "meal-picks", isDraft: true),
        ])
    }

    static let picture = "https://github.com/user-attachments/assets/sample-menu"

    static let body = """
    Lets organizers add a **menu** to an event and show it on the event page. Follows #136, which added `price_cents`.

    ## What's new

    - [x] Organizers build a menu from the event's settings
    - [x] Guests see it once it's published
    - [ ] A printed copy for the kitchen (next PR)

    | Status | Who sees it | Note |
    | --- | --- | --- |
    | Draft | Organizers | The default |
    | Published | Everyone with the link | Can be taken back until the day of the event |

    > [!NOTE]
    > Run `bin/rails db:migrate` after you pull.

    ### How it's stored

    ```ruby
    class Menu < ApplicationRecord
      belongs_to :event
      has_many :items, -> { order(:position) }
    end
    ```

    <details><summary>Why not keep it on the event?</summary>

    Most events never get one.

    </details>

    <img width="900" alt="The menu on an event page" src="\(picture)">
    """

    /// A drawing standing in for a screenshot.
    @MainActor
    static func drawPicture() {
        let image = NSImage(size: NSSize(width: 560, height: 250), flipped: true) { bounds in
            NSColor(hex: 0xF7F2E9).setFill()
            bounds.fill()
            for (index, width) in [150, 210, 180, 130].enumerated() {
                let y = 36 + CGFloat(index) * 48
                NSColor(hex: index == 0 ? 0x8A5A3C : 0xD9CDBB).setFill()
                NSBezierPath(roundedRect: NSRect(x: 40, y: y, width: CGFloat(width), height: 14), xRadius: 7, yRadius: 7).fill()
                NSColor(hex: 0xE8DFD0).setFill()
                NSBezierPath(roundedRect: NSRect(x: 460, y: y, width: 60, height: 14), xRadius: 7, yRadius: 7).fill()
            }
            return true
        }
        ImageStore.shared.set(image, for: URL(string: picture)!)
    }
}
