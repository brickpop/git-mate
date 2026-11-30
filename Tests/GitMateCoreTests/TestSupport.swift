import Foundation
import Testing

@testable import GitMateCore

/// A new temporary folder, by its real path, removed at the end of the test.
final class TempFolder {
    let path: String

    init() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("gitmate-test-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        path = SecureFile.realPath(url.path)!
    }

    deinit {
        try? FileManager.default.removeItem(atPath: path)
    }

    /// A path inside it.
    func at(_ relative: String) -> String { path + "/" + relative }

    /// Makes the folder `relative`, with its parents, and returns its path.
    @discardableResult
    func folder(_ relative: String) -> String {
        try! FileManager.default.createDirectory(atPath: at(relative), withIntermediateDirectories: true)
        return at(relative)
    }

    /// Writes `text` to the file `relative`, making its folders.
    func write(_ relative: String, _ text: String) {
        folder((relative as NSString).deletingLastPathComponent)
        try! Data(text.utf8).write(to: URL(fileURLWithPath: at(relative)))
    }
}

/// Runs the real git for setting up test repos, with no global or system config, so the
/// machine's own (signing, hooks) can't change what the tests see.
enum TestGit {
    /// The environment the tests' git runs with, also given to the model.
    static func environment(home: String) -> [String: String] {
        [
            "PATH": "/usr/bin:/bin", "HOME": home, "GIT_CONFIG_GLOBAL": home + "/.gitconfig",
            "GIT_CONFIG_NOSYSTEM": "1", "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.invalid",
            "GIT_COMMITTER_NAME": "Test", "GIT_COMMITTER_EMAIL": "test@example.invalid",
        ]
    }

    /// Runs `git <arguments>` in `directory`; fails the test unless it succeeds. Returns stdout.
    @discardableResult
    static func run(_ arguments: [String], in directory: String, home: String, allowFailure: Bool = false) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: directory)
        process.environment = environment(home: home)
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try! process.run()
        let stdout = out.fileHandleForReading.readDataToEndOfFile()
        let stderr = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if !allowFailure && process.terminationStatus != 0 {
            Issue.record("git \(arguments.joined(separator: " ")) failed: \(String(decoding: stderr, as: UTF8.self))")
        }
        return String(decoding: stdout, as: UTF8.self)
    }
}

/// A sandbox with a home folder and repos made by the real git.
final class GitSandbox {
    let temp = TempFolder()
    var home: String { temp.at("home") }

    init() {
        temp.folder("home")
    }

    /// A new repo at `relative` with one commit on main.
    @discardableResult
    func repo(_ relative: String, commit: Bool = true) -> String {
        let path = temp.folder(relative)
        git(["init", "-q", "-b", "main"], in: path)
        if commit {
            temp.write(relative + "/README.md", "hello\n")
            git(["add", "README.md"], in: path)
            git(["commit", "-q", "-m", "First"], in: path)
        }
        return path
    }

    @discardableResult
    func git(_ arguments: [String], in directory: String, allowFailure: Bool = false) -> String {
        TestGit.run(arguments, in: directory, home: home, allowFailure: allowFailure)
    }

    /// Ports with the real runner, keeping `repos.json` in `data`. The login shell can't be
    /// read (`/bin/false`), so git runs with `TestGit.environment`.
    func ports(
        runner: ProcessRunner = POSIXProcessRunner(), clock: Clock = SystemClock(),
        scheduler: Scheduler = SystemScheduler()
    ) -> AppModel.Ports {
        AppModel.Ports(
            runner: runner, dataFolder: URL(fileURLWithPath: temp.at("data")),
            cacheFolder: URL(fileURLWithPath: temp.at("cache")), environment: TestGit.environment(home: home),
            home: home, loginShell: "/bin/false", clock: clock, scheduler: scheduler)
    }

    /// Lists `repos` in `repos.json`, as fetched by the user once (§5.2), so automatic fetches
    /// run on them: for a model started afterwards.
    func listFetched(_ repos: [String]) {
        _ = ReposFile(folder: URL(fileURLWithPath: temp.at("data"))).write(
            repos.map { RepoEntry(path: $0, fetchedByUser: true) })
    }

    /// A bare remote, `remote.git`, holding main from the repo `upstream`, and `name` cloned from
    /// it. New commits pushed from `upstream` are what a fetch brings.
    func cloned(_ name: String) -> (upstream: String, repo: String) {
        let upstream = repo("upstream")
        git(["init", "-q", "--bare", "-b", "main", temp.at("remote.git")], in: temp.path)
        git(["remote", "add", "origin", temp.at("remote.git")], in: upstream)
        git(["push", "-q", "-u", "origin", "main"], in: upstream)
        git(["clone", "-q", temp.at("remote.git"), name], in: temp.path)
        return (upstream, temp.at(name))
    }

    /// Commits `text` to `file` in `repo`, and pushes it when the repo is `upstream`.
    func commit(_ file: String, _ text: String, in repo: String, push: Bool = false) {
        try! Data(text.utf8).write(to: URL(fileURLWithPath: repo + "/" + file))
        git(["add", file], in: repo)
        git(["commit", "-q", "-m", "Change \(file)"], in: repo)
        if push { git(["push", "-q"], in: repo) }
    }
}

/// A runner that runs every request for real and records it.
final class RecordingRunner: ProcessRunner, @unchecked Sendable {
    private let real = POSIXProcessRunner()
    private let lock = NSLock()
    private var recorded: [GitRequest] = []

    var requests: [GitRequest] { lock.withLock { recorded } }

    func run(_ request: GitRequest) async -> GitResult {
        lock.withLock { recorded.append(request) }
        return await real.run(request)
    }
}
