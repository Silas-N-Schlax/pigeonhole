import AppKit
import Observation
import SwiftUI

/// People's GitHub pictures, fetched once each while the app runs.
@MainActor
@Observable
final class AvatarStore {
    static let shared = AvatarStore()

    private(set) var images: [String: NSImage] = [:]
    @ObservationIgnored private var asked: Set<String> = []

    func load(_ person: Person) {
        guard let url = person.avatar, asked.insert(person.login).inserted else { return }
        Task {
            guard let (data, _) = try? await URLSession.shared.data(from: url), let image = NSImage(data: data) else {
                // Offline just now, maybe. Let the next look try again.
                asked.remove(person.login)
                return
            }
            images[person.login] = image
        }
    }

    func set(_ image: NSImage, for login: String) {
        asked.insert(login)
        images[login] = image
    }
}

struct Avatar: View {
    @Environment(\.theme) private var theme
    let person: Person
    var size: CGFloat = AppConfig.Diff.avatar

    var body: some View {
        Group {
            if let image = AvatarStore.shared.images[person.login] {
                Image(nsImage: image).resizable().interpolation(.high)
            } else {
                Text(person.login.prefix(1).uppercased())
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(theme.accentSoftText)
                    .frame(width: size, height: size)
                    .background(theme.accentSoft)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(theme.ring))
        .onAppear { AvatarStore.shared.load(person) }
        .accessibilityLabel(person.login)
    }
}
