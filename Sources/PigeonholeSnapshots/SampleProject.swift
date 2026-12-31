import AppKit
import Foundation
@testable import PigeonholeCore
@testable import PigeonholeDiff

/// A made-up Rails app in the temp folder, with a remote, a branch with a
/// few commits, work in progress and stashes.
struct SampleProject {
    let root: URL
    var folder: URL { root.appendingPathComponent("web") }
    let people = ["you": "you@example.com", "Priya": "priya@example.com", "Marcus": "marcus@example.com"]

    init() throws {
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("pigeonhole-sample-\(UUID().uuidString)")
        let origin = root.appendingPathComponent("origin.git")
        for url in [folder, origin] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        try git(["init", "-q", "--bare", "-b", "main"], in: origin)
        try git(["init", "-q", "-b", "main"])
        try git(["remote", "add", "origin", origin.path])

        try write("app/models/event.rb", Self.event)
        try write("app/models/menu.rb", Self.menu)
        try write("app/controllers/menu_items_controller.rb", Self.controller)
        try write("app/views/events/show.html.erb", Self.show)
        try write("app/views/menus/_card.html.erb", Self.card)
        try write("app/assets/stylesheets/menu_card.css", Self.css)
        try commit("Fix the timezone on receipts", by: "Marcus", hoursAgo: 144)
        try write("app/helpers/venue_helper.rb", "module VenueHelper\n  def map_zoom = 14\nend\n")
        try commit("Update the venue map", by: "Priya", hoursAgo: 96)
        try git(["push", "-q", "-u", "origin", "main"])
        try git(["remote", "set-head", "origin", "main"])

        try git(["switch", "-q", "-c", "event-menus"])
        try write("app/models/event.rb", Self.event.replacingOccurrences(of: "  has_many :tickets\n", with: "  has_many :tickets\n  has_one :menu, dependent: :destroy\n"))
        try write("db/migrate/20261219_create_menus.rb", Self.migration)
        try commit("Add menus to events", by: "you", hoursAgo: 72)
        try write("app/views/events/show.html.erb", Self.show.replacingOccurrences(
            of: "</article>", with: "  <% if @event.menu&.published? %>\n    <%= render \"menus/card\", menu: @event.menu %>\n  <% end %>\n</article>"))
        try commit("Show the menu on the event page", by: "you", hoursAgo: 25)
        try git(["push", "-q", "-u", "origin", "event-menus"])

        // Someone else's commit, waiting to be pulled.
        try write("app/views/menus/_empty.html.erb", "<p>This event has no menu yet.</p>\n")
        try commit("Fix a typo in the empty menu message", by: "Priya", hoursAgo: 0.3)
        try git(["push", "-q"])
        try git(["reset", "-q", "--keep", "HEAD~1"])
        try write("app/controllers/menu_items_controller.rb", Self.controller.replacingOccurrences(
            of: "    @item.update(item_params)\n", with: "    @item.insert_at(params[:position].to_i)\n    head :no_content\n"))
        try commit("Let editors reorder menu items", by: "you", hoursAgo: 2)

        try write("app/models/menu.rb", Self.menu.replacingOccurrences(of: "  def total_price\n", with: "  def total_price\n    Rails.logger.info(\"Pricing #{name}\")\n"))
        try git(["stash", "push", "-q", "-m", "Log slow price lookups"], hoursAgo: 70)
        try write("app/views/menus/_card.html.erb", Self.card.replacingOccurrences(of: "<ul>", with: "<ul class=\"menu-card__items menu-card__items--two-column\">"))
        try git(["stash", "push", "-q", "-m", "Try a two-column menu"], hoursAgo: 20)

        try write("app/models/menu.rb", Self.menu
            .replacingOccurrences(of: "presence: true\n", with: "presence: true, length: { maximum: 80 }\n  validates :serves, numericality: { greater_than: 0 }\n")
            .replacingOccurrences(of: "menu_items.sum { |item| item.price }", with: "menu_items.sum(&:price) * serves"))
        try write("app/assets/stylesheets/menu_card.css", Self.css.replacingOccurrences(of: ".badge {", with: ".menu-card__serves {\n  color: var(--text-quiet);\n}\n\n.badge {"))
        try git(["add", "app/assets"])
        try write("app/views/menus/_card.html.erb", Self.card.replacingOccurrences(
            of: "  <ul>", with: "  <p class=\"menu-card__serves\">Serves <%= menu.serves %></p>\n  <ul>"))
        try write("spec/models/menu_spec.rb", Self.spec)
    }

    func remove() { try? FileManager.default.removeItem(at: root) }

    private func write(_ path: String, _ text: String) throws {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func commit(_ message: String, by name: String, hoursAgo: Double) throws {
        try git(["add", "-A"])
        try git(["commit", "-q", "-m", message], as: name, hoursAgo: hoursAgo)
    }

    private func git(_ arguments: [String], in directory: URL? = nil, as name: String = "you", hoursAgo: Double = 0) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", (directory ?? folder).path, "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null"] + arguments
        let date = "@\(Int(Date().timeIntervalSince1970 - hoursAgo * 3_600)) +0000"
        process.environment = GitRunner.environment.merging([
            "GIT_AUTHOR_NAME": name, "GIT_COMMITTER_NAME": name, "GIT_AUTHOR_EMAIL": people[name]!, "GIT_COMMITTER_EMAIL": people[name]!,
            "GIT_AUTHOR_DATE": date, "GIT_COMMITTER_DATE": date,
        ]) { $1 }
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw GitFailure("git \(arguments.joined(separator: " "))") }
    }

    // MARK: - The files

    static let event = """
    class Event < ApplicationRecord
      belongs_to :organizer
      belongs_to :venue
      has_many :tickets

      validates :name, presence: true
      validate :ends_after_it_starts

      scope :upcoming, -> { where(starts_at: Time.current..).order(:starts_at) }

      def sold_out?
        tickets.count >= venue.capacity
      end

      private

      def ends_after_it_starts
        return if ends_at.nil? || ends_at > starts_at
        errors.add(:ends_at, "must be after the start")
      end
    end

    """

    static let menu = """
    # What an event is serving, and what it costs.
    class Menu < ApplicationRecord
      belongs_to :event
      has_many :menu_items, -> { order(:position) }, dependent: :destroy

      accepts_nested_attributes_for :menu_items, allow_destroy: true

      validates :name, presence: true

      scope :published, -> { where(published: true) }
      scope :recent, -> { order(created_at: :desc) }

      def published?
        published
      end

      def publish!
        update!(published: true, published_at: Time.current)
        event.touch
      end

      # Prices are stored per person, in cents.
      def total_price
        menu_items.sum { |item| item.price }
      end

      def dietary_labels
        menu_items.flat_map(&:labels).uniq.sort
      end

      def to_s
        "#{name} for #{event.name}"
      end
    end

    """

    static let controller = """
    class MenuItemsController < ApplicationController
      before_action :require_editor
      before_action :set_item

      def update
        @item.update(item_params)
      end

      private

      def set_item
        @item = MenuItem.find(params[:id])
      end
    end

    """

    static let show = """
    <article class="event">
      <h1><%= @event.name %></h1>
      <p><%= l @event.starts_at, format: :long %></p>
    </article>

    """

    static let card = """
    <section class="menu-card">
      <h2><%= menu.name %></h2>
      <ul>
        <% menu.menu_items.each do |item| %>
          <li><%= item.name %> <span><%= number_to_currency(item.price / 100.0) %></span></li>
        <% end %>
      </ul>
    </section>

    """

    static let css = """
    .menu-card {
      padding: 24px;
      border-radius: 12px;
      background: var(--surface);
    }

    .menu-card__items {
      margin: 0;
      padding: 0;
      list-style: none;
    }

    .badge {
      width: fit-content;
      padding: 2px 8px;
      border-radius: 999px;
    }

    """

    static let migration = """
    class CreateMenus < ActiveRecord::Migration[8.0]
      def change
        create_table :menus do |t|
          t.references :event, null: false, foreign_key: true
          t.string :name, null: false
          t.integer :serves, null: false, default: 1
          t.boolean :published, null: false, default: false
          t.timestamps
        end
      end
    end

    """

    static let spec = """
    require "rails_helper"

    RSpec.describe Menu do
      it "multiplies the price by how many it serves" do
        menu = build(:menu, serves: 4, menu_items: [build(:menu_item, price: 1200)])

        expect(menu.total_price).to eq(4800)
      end
    end

    """
}

/// The pull request that goes with it.
struct SampleReview: GitHubClient {
    var isReady = false
    var isDraft = false
    var isMerged = false
    var isBranchDeleted = false
    var author = "you"
    var stack: PullRequestStack?

    func fetchStack(owner: String, repo: String, number: Int) async throws -> PullRequestStack? { stack }

    func fetchReviewers(owner: String, repo: String) async throws -> [ReviewerChoice] {
        [ReviewerChoice(id: "web", name: "Web team", detail: "Team", isTeam: true), ReviewerChoice(id: "design", name: "Design", detail: "Team", isTeam: true)]
            + ["Priya", "Marcus"].map { ReviewerChoice(id: $0, name: $0) }
    }

    func fetchBoard() async throws -> Board { board }
    func fetchRepos() async throws -> RepoCatalog { .empty }

    func fetchDetails(owner: String, repo: String, number: Int) async throws -> PullRequestDetails {
        func hours(_ count: Double) -> Date { Date().addingTimeInterval(-count * 3_600) }
        let (you, priya, marcus) = (Person(login: "you"), Person(login: "Priya"), Person(login: "Marcus"))
        var threads = [
            CommentThread(id: "r1", comments: [
                Comment(id: "r1", author: priya, body: "This is so close :tada: Two things before it goes out.", date: hours(25)),
            ]),
            CommentThread(id: "t1", path: "app/views/events/show.html.erb", line: 4, snippet: "<% if @event.menu&.published? %>", canReply: true, canResolve: true, comments: [
                Comment(id: "1", author: priya, body: "Could we show a short note when the menu **isn’t published yet**? Right now the space is just empty, so organizers think it broke.", date: hours(26)),
            ]),
            CommentThread(id: "t2", path: "app/models/event.rb", line: 5, snippet: "has_one :menu, dependent: :destroy", canReply: true, canResolve: true, comments: [
                Comment(id: "2", author: priya, body: "Should this be `has_many`? A wedding could have lunch and dinner.", date: hours(25)),
                Comment(id: "3", author: you, body: "Only one per event for now. I can add a card for more.", date: hours(22)),
            ]),
            CommentThread(id: "t3", comments: [
                Comment(id: "4", author: marcus, body: "Tried this on my phone and the cards run off the right edge:\n\n- iPhone 15, Safari\n- Only with long item names", date: hours(20)),
            ]),
        ]
        let hunks = [
            "t1": "@@ -1,3 +1,5 @@\n <h1><%= @event.name %></h1>\n <p><%= @event.venue.name %></p>\n+\n+<% if @event.menu&.published? %>",
            "t2": "@@ -2,3 +2,4 @@ class Event < ApplicationRecord\n   belongs_to :organizer\n   belongs_to :venue\n   has_many :tickets\n+  has_one :menu, dependent: :destroy",
        ]
        for (index, thread) in threads.enumerated() where hunks[thread.id] != nil {
            threads[index].review = "r1"
            threads[index].excerpt = ExcerptLine.excerpt(of: hunks[thread.id]!)
        }
        var details = PullRequestDetails(
            id: "pr", number: number, title: "Event menus", body: SampleStack.body,
            url: URL(string: "https://github.com/northwind/web/pull/138")!, isDraft: isDraft, createdAt: hours(72), author: Person(login: author), base: stack == nil ? "main" : "item-prices", head: "event-menus", headCommit: "a",
            mergeState: isReady ? "CLEAN" : "BLOCKED", reviewDecision: isReady ? .approved : .changesRequested,
            reviewers: isDraft ? [] : isReady ? [Reviewer(person: priya, verdict: .approved), Reviewer(person: marcus, verdict: .approved)]
                : [Reviewer(person: priya, verdict: .changesRequested), Reviewer(person: marcus, verdict: .waiting)],
            threads: isDraft ? [] : isReady ? threads.map { var done = $0; done.isResolved = true; return done } : threads, commitCount: 3, additions: 214, deletions: 12
        )
        if !isDraft { details.reviews = [PullRequestReview(id: "r1", author: priya, date: hours(25), verdict: isReady ? .approved : .changesRequested)] }
        if isMerged {
            details.state = .merged
            details.headBranch = HeadBranch(repository: "web", name: "event-menus", commit: "a", tip: isBranchDeleted ? nil : "a", canChange: true)
        }
        return details
    }
}

/// Simple drawn faces, so no real person's picture is in a screenshot.
@MainActor
func drawFaces() {
    for (name, back, skin, hair) in [("you", 0x5B7FA6, 0xF1C9A5, 0x4A3426), ("Priya", 0xD98C4A, 0x9C6240, 0x1F1512), ("Marcus", 0x6B9E78, 0x6E4630, 0x17110E)] as [(String, UInt32, UInt32, UInt32)] {
        let image = NSImage(size: NSSize(width: 80, height: 80), flipped: false) { bounds in
            NSColor(hex: back).setFill()
            bounds.fill()
            NSColor(hex: hair).setFill()
            NSBezierPath(ovalIn: NSRect(x: 20, y: 28, width: 40, height: 42)).fill()
            if name == "Priya" { NSBezierPath(roundedRect: NSRect(x: 20, y: 14, width: 40, height: 36), xRadius: 12, yRadius: 12).fill() }
            NSColor(hex: back).blended(withFraction: 0.55, of: .black)?.setFill()
            NSBezierPath(ovalIn: NSRect(x: 12, y: -30, width: 56, height: 50)).fill()
            NSColor(hex: skin).setFill()
            NSBezierPath(rect: NSRect(x: 34, y: 14, width: 12, height: 14)).fill()
            NSBezierPath(ovalIn: NSRect(x: 25, y: 22, width: 30, height: 36)).fill()
            return true
        }
        AvatarStore.shared.set(image, for: name)
    }
}
