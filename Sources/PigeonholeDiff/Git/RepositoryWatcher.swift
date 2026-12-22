import CoreServices
import Foundation

/// Calls back when anything in a checkout changes, on disk or in its git
/// folder, so the window follows along while you work.
public final class RepositoryWatcher {
    private var stream: FSEventStreamRef?
    private let onChange: @Sendable () -> Void

    public init?(folders: [URL], latency: TimeInterval = 0.25, onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(self).toOpaque()
        let callback: FSEventStreamCallback = { _, info, count, paths, _, _ in
            guard let info else { return }
            let changed = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            guard count > 0, changed.contains(where: RepositoryWatcher.matters) else { return }
            Unmanaged<RepositoryWatcher>.fromOpaque(info).takeUnretainedValue().onChange()
        }
        let flags = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents
        guard let stream = FSEventStreamCreate(
            nil, callback, &context, folders.map(\.path) as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, FSEventStreamCreateFlags(flags)
        ) else { return nil }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    deinit { stop() }

    public func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    /// Objects and locks churn inside .git without changing what you'd see.
    static func matters(_ path: String) -> Bool {
        guard path.contains("/.git/") else { return true }
        return !path.contains("/objects/") && !path.contains("/logs/") && !path.hasSuffix(".lock")
    }
}
