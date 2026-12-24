import AppKit
import Observation
import SwiftUI

/// Pictures in comments, fetched once each while the app runs.
@MainActor
@Observable
final class ImageStore {
    enum Entry { case loading, failed, ready(NSImage) }

    static let shared = ImageStore()

    private(set) var entries: [String: Entry] = [:]
    /// Keeps nothing on disk, and sends no login along.
    @ObservationIgnored private let session = URLSession(configuration: .ephemeral)

    /// The part after ? is a signature, new each time for the same picture.
    static func key(_ url: URL) -> String { url.absoluteString.components(separatedBy: "?")[0] }

    func load(_ url: URL) {
        let key = Self.key(url)
        switch entries[key] {
        case .loading, .ready: return
        case .failed, nil: entries[key] = .loading
        }
        Task {
            guard let (data, response) = try? await session.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200,
                  data.count <= AppConfig.Diff.maxImageBytes, let image = NSImage(data: data), image.size.width > 0 else {
                entries[key] = .failed
                return
            }
            entries[key] = .ready(image)
        }
    }

    func set(_ image: NSImage, for url: URL) { entries[Self.key(url)] = .ready(image) }
}

struct RemoteImage: View {
    @Environment(\.theme) private var theme
    @Environment(\.typography) private var type
    let alt: String
    /// Nil when it isn't somewhere we'd fetch from.
    let url: URL?
    let link: URL?

    var body: some View {
        Button { if let link, ["http", "https"].contains(link.scheme) { NSWorkspace.shared.open(link) } } label: { content }
            .buttonStyle(.plain)
            .help(alt.isEmpty ? "Open the picture" : alt)
            .accessibilityLabel(alt.isEmpty ? "Picture" : alt)
            .onAppear(perform: load)
            .onChange(of: url) { load() }
    }

    private func load() { if let url { ImageStore.shared.load(url) } }

    @ViewBuilder private var content: some View {
        switch url.flatMap({ ImageStore.shared.entries[ImageStore.key($0)] }) {
        case .ready(let image)?:
            // A badge is part of a line; anything bigger gets a frame.
            let isBadge = image.size.height <= 40
            let shape = RoundedRectangle(cornerRadius: isBadge ? 3 : 10, style: .continuous)
            Image(nsImage: image).resizable().scaledToFit()
                .frame(maxWidth: image.size.width, maxHeight: min(image.size.height, AppConfig.Diff.imageHeight))
                .clipShape(shape)
                .overlay { if !isBadge { shape.strokeBorder(theme.ring) } }
        case .loading?:
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.slot).frame(width: 260, height: 120)
                .overlay { ProgressView().controlSize(.small) }
        case .failed?, nil:
            HStack(spacing: 6) {
                Image(systemName: "photo").font(.system(size: 11, weight: .medium))
                Text(alt.isEmpty ? "See the picture" : alt).lineLimit(1)
            }
            .font(type.ui(12.5, .medium))
            .foregroundStyle(theme.accentSoftText)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.slot))
        }
    }
}
