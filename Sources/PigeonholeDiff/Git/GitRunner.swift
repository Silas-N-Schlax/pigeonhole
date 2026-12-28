import Foundation

/// What git said when it refused, ready to show.
public struct GitFailure: LocalizedError, Equatable, Sendable {
    public let message: String

    public init(_ message: String) { self.message = message }

    public var errorDescription: String? { message }
}

/// Runs git in one folder. Every call is off the main thread, and never
/// waits on a prompt: with no terminal to answer in, one would hang forever.
public struct GitRunner: Sendable {
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    public struct Output: Sendable {
        public let status: Int32
        public let data: Data
        public let errors: String

        public var text: String { String(decoding: data, as: UTF8.self) }
        public var line: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// Throws when git exits non-zero.
    @discardableResult
    public func run(_ arguments: [String], input: Data? = nil) async throws -> Output {
        let output = try await attempt(arguments, input: input)
        guard output.status == 0 else { throw GitFailure(Self.summary(of: output)) }
        return output
    }

    /// For calls where a non-zero exit is an answer rather than a failure.
    public func attempt(_ arguments: [String], input: Data? = nil) async throws -> Output {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try launch(arguments, input: input) })
            }
        }
    }

    private func launch(_ arguments: [String], input: Data?) throws -> Output {
        let process = Process()
        process.executableURL = Self.executable
        process.arguments = ["-C", directory.path, "-c", "core.quotePath=false"] + arguments
        process.environment = Self.environment
        let (out, err) = (Pipe(), Pipe())
        process.standardOutput = out
        process.standardError = err
        let stdin = input.map { _ in Pipe() }
        process.standardInput = stdin ?? FileHandle.nullDevice
        let hasExited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in hasExited.signal() }
        try process.run()

        // All three pipes at once: git blocks when any of them fills up.
        let group = DispatchGroup()
        var errors = Data()
        DispatchQueue.global().async(group: group) {
            errors = err.fileHandleForReading.readDataToEndOfFile()
        }
        if let stdin, let input {
            let handle = stdin.fileHandleForWriting
            // Git exiting early would otherwise kill the app with SIGPIPE.
            _ = fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1)
            DispatchQueue.global().async(group: group) {
                try? handle.write(contentsOf: input)
                try? handle.close()
            }
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        // waitUntilExit can take another 60ms to notice.
        hasExited.wait()
        return Output(status: process.terminationStatus, data: data, errors: String(decoding: errors, as: UTF8.self))
    }

    /// GUI apps don't get your shell's PATH, and /usr/bin/git is there
    /// whenever Swift is. But it only looks up the real one, which takes
    /// longer than most of what git is asked here, so look it up once.
    private static var executable: URL {
        // An Xcode update can take it away while the app is open.
        FileManager.default.isExecutableFile(atPath: found.path) ? found : launcher
    }

    private static let launcher = URL(fileURLWithPath: "/usr/bin/git")

    private static let found: URL = {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["--find", "git"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return launcher }
        let path = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty ? launcher : URL(fileURLWithPath: path)
    }()

    static let environment: [String: String] = {
        var values = ProcessInfo.processInfo.environment
        for key in values.keys where key.hasPrefix("GIT_") { values[key] = nil }
        // Commit hooks and credential helpers live where Homebrew puts them.
        let path = values["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        values["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + path
        values["LANG"] = values["LANG"] ?? "en_US.UTF-8"
        values["GIT_TERMINAL_PROMPT"] = "0"
        values["GIT_EDITOR"] = "true"
        values["GIT_MERGE_AUTOEDIT"] = "no"
        // Reading status must not take the index lock from under a git
        // command you're running in a terminal.
        values["GIT_OPTIONAL_LOCKS"] = "0"
        return values
    }()

    /// Hooks print pages; the last few lines hold the reason.
    static func summary(of output: Output) -> String {
        let said = output.errors.isEmpty ? output.text : output.errors
        // Says that the push failed, which hides the line that says why.
        let lines = said.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("hint:") && !$0.hasPrefix("error: failed to push some refs") }
        let blamed = lines.filter { $0.hasPrefix("fatal:") || $0.hasPrefix("error:") }
        let kept = blamed.isEmpty ? Array(lines.suffix(4)) : Array(blamed.prefix(3))
        let text = kept.map { line in
            for prefix in ["fatal: ", "error: "] where line.hasPrefix(prefix) { return String(line.dropFirst(prefix.count)) }
            return line
        }.joined(separator: "\n")
        return text.isEmpty ? "Git stopped with code \(output.status)." : text
    }
}
