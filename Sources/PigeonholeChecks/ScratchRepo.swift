import Foundation
@testable import PigeonholeDiff

/// A throwaway repo in the temp folder, with your own git config kept out.
struct ScratchRepo {
    let url: URL
    var repo: Repository { Repository(directory: url) }

    init(clonedFrom origin: ScratchRepo? = nil, bare: Bool = false) throws {
        url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("pigeonhole-checks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        if let origin {
            try sh("clone", "-q", origin.url.path, ".")
        } else {
            try sh(["init", "-q", "-b", "main"] + (bare ? ["--bare"] : []))
        }
        for (key, value) in [
            "user.name": "Sam", "user.email": "sam@example.com", "commit.gpgsign": "false",
            "core.hooksPath": ".git/hooks", "core.autocrlf": "false",
        ] { try sh("config", key, value) }
    }

    @discardableResult
    func sh(_ arguments: String...) throws -> String { try sh(arguments) }

    @discardableResult
    func sh(_ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", url.path] + arguments
        process.environment = GitRunner.environment
        let (out, err) = (Pipe(), Pipe())
        process.standardOutput = out
        process.standardError = err
        try process.run()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let errors = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw GitFailure("git \(arguments.joined(separator: " ")): \(errors)") }
        return text
    }

    func write(_ path: String, _ text: String) throws { try write(path, Data(text.utf8)) }

    func write(_ path: String, _ data: Data) throws {
        let file = url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
    }

    func bytes(_ path: String) -> Data? { try? Data(contentsOf: url.appendingPathComponent(path)) }
    func read(_ path: String) -> String? { bytes(path).map { String(decoding: $0, as: UTF8.self) } }

    func commit(_ message: String) throws {
        try sh("add", "-A")
        try sh("commit", "-q", "-m", message)
    }

    func remove() { try? FileManager.default.removeItem(at: url) }
}

func lines(_ range: ClosedRange<Int>, changing: [Int: String] = [:]) -> String {
    range.map { (changing[$0] ?? "line \($0)") + "\n" }.joined()
}
