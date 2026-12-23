import Foundation

/// A user-made label for a set of repos. Stores a palette slot rather than a
/// color, so each theme draws it from its own contrast-checked list.
public struct Tag: Identifiable, Codable, Equatable {
    public let id: UUID
    public var name: String
    public var colorSlot: Int
    public var repos: [String]

    public init(id: UUID = UUID(), name: String, colorSlot: Int, repos: [String] = []) {
        self.id = id
        self.name = name
        self.colorSlot = colorSlot
        self.repos = repos
    }

    public func holds(_ fullRepo: String) -> Bool { repos.contains(fullRepo) }
}

/// The tags, in a JSON file of their own.
///
/// Losing tags is a nuisance, not a disaster, so a failed read or write is
/// quiet: the app carries on with whatever it has.
public struct TagStore {
    private let directory: URL
    private let url: URL

    public init(directory: URL) {
        self.directory = directory
        self.url = directory.appendingPathComponent("tags.json")
    }

    public func load() -> [Tag] {
        guard let data = try? Data(contentsOf: url),
              let tags = try? JSONDecoder().decode([Tag].self, from: data) else { return [] }
        return tags
    }

    public func save(_ tags: [Tag]) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(tags) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

public enum OwnerFilter: Hashable {
    case personal
    case owner(String)
}

public enum TagFilter: Hashable {
    case untagged
    case tag(UUID)
}

/// The board's two filters, each any number of picks. A card shows when it
/// has any of the picked owners and any of the picked tags. A filter with
/// nothing picked lets everything through.
public struct BoardFilter: Equatable {
    public var owners: Set<OwnerFilter> = []
    public var tags: Set<TagFilter> = []

    public init(owners: Set<OwnerFilter> = [], tags: Set<TagFilter> = []) {
        self.owners = owners
        self.tags = tags
    }

    public var isEmpty: Bool { owners.isEmpty && tags.isEmpty }

    public func matches(_ pr: some RepoScoped, viewer: String, tags known: [Tag]) -> Bool {
        (owners.isEmpty || owners.contains { Self.matches(pr, owner: $0, viewer: viewer) })
            && (tags.isEmpty || tags.contains { Self.matches(pr, tag: $0, tags: known) })
    }

    public func has(_ option: FilterOption) -> Bool {
        switch option {
        case .owner(let owner): owners.contains(owner)
        case .tag(let tag): tags.contains(tag)
        }
    }

    public mutating func toggle(_ option: FilterOption) {
        switch option {
        case .owner(let owner): owners.formSymmetricDifference([owner])
        case .tag(let tag): tags.formSymmetricDifference([tag])
        }
    }

    private static func matches(_ pr: some RepoScoped, owner: OwnerFilter, viewer: String) -> Bool {
        switch owner {
        case .personal: pr.owner.caseInsensitiveCompare(viewer) == .orderedSame
        case .owner(let name): pr.owner == name
        }
    }

    private static func matches(_ pr: some RepoScoped, tag: TagFilter, tags: [Tag]) -> Bool {
        switch tag {
        case .untagged: !tags.contains { $0.holds(pr.fullRepo) }
        case .tag(let id): tags.first { $0.id == id }?.holds(pr.fullRepo) ?? false
        }
    }
}

/// One row of the filter menu.
public enum FilterOption: Hashable {
    case owner(OwnerFilter)
    case tag(TagFilter)
}
