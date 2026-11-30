import Foundation

/// What the user starts: commit and push, run with the repo's full config, hooks and signing, as
/// in a terminal (§4.4). Off the main actor; each returns the problem, or nil when it worked.
struct GitActions: Sendable {
    let runner: ProcessRunner
    let setup: GitSetup
    /// Where commit message files go, each for one commit (§7).
    let cacheFolder: URL

    /// Commands that may run hooks or filters: 10 min (a pre-commit hook may run tests, a clean
    /// filter such as LFS may be slow). A fetch: 120 s. A quick local read: as a background read.
    static let hookTimeout: Duration = .seconds(600)
    static let fetchTimeout: Duration = .seconds(120)

    /// Commits exactly `changes` with `message` (§5.5): the paths go on stdin as `:(literal)`
    /// pathspecs from their bytes, the message through a 0600 file.
    @concurrent
    func commit(_ repo: String, changes: [Change], message: String) async -> Problem? {
        // With no pathspecs, `git add -A` would stage every change (Scan A2).
        guard !changes.isEmpty else {
            return Problem(action: .commit, summary: Strings.Reason.selectAFile, details: "")
        }
        // The add names each file where it is now: the old path of a rename staged with `git mv`
        // is in neither the index nor the work tree, and git would refuse it. The commit names
        // both, so the rename is recorded whole.
        let addPathspecs = Self.pathspecs(changes, withOldPaths: false)
        let pathspecs = Self.pathspecs(changes, withOldPaths: true)
        let file = cacheFolder.appendingPathComponent("commit-message-\(UUID().uuidString).txt")
        do throws(SecureFile.FileError) {
            try SecureFile.write(Data(message.utf8), to: file)
        } catch {
            return Problem(action: .commit, summary: Strings.Commit.messageNotWritten(error.plainWords), details: "")
        }
        defer { try? FileManager.default.removeItem(at: file) }

        let add = await git(
            ["add", "-A", "--pathspec-from-file=-", "--pathspec-file-nul"], in: repo, stdin: addPathspecs,
            timeout: Self.hookTimeout)
        guard add.succeeded else { return Problem(action: .commit, result: add) }
        let commit = await git(
            [
                "commit", "--only", "--cleanup=whitespace", "-F", file.path, "--pathspec-from-file=-",
                "--pathspec-file-nul",
            ], in: repo, stdin: pathspecs, timeout: Self.hookTimeout)
        return commit.succeeded ? nil : Problem(action: .commit, result: commit)
    }

    /// Pushes the branch (§5.6). `publish` pushes it to `origin` and sets its upstream, whatever
    /// the user's `push.default`; without a remote named origin, nothing runs.
    @concurrent
    func push(_ repo: String, publish: Bool) async -> Problem? {
        if publish {
            let remotes = await git(["remote"], in: repo, timeout: GitReader.readTimeout)
            guard remotes.succeeded else { return Problem(action: .push, result: remotes) }
            let names = String(decoding: remotes.stdout, as: UTF8.self).split(separator: "\n")
            guard names.contains("origin") else {
                return Problem(action: .push, summary: Strings.Push.noOrigin, details: "", offersTerminal: true)
            }
        }
        let arguments = publish ? ["push", "-u", "--end-of-options", "origin", "HEAD"] : ["push"]
        let push = await git(arguments, in: repo, timeout: Self.hookTimeout)
        return push.succeeded ? nil : Problem(action: .push, result: push)
    }

    /// After a rejected push: fetch at once, so the repo shows behind or diverged (§5.6).
    @concurrent
    func fetch(_ repo: String) async {
        _ = await git(["fetch", "--quiet", "--no-auto-maintenance"], in: repo, timeout: Self.fetchTimeout)
    }

    /// Each path as `:(literal)<bytes>`, NUL-separated; with `withOldPaths`, a rename's old path too.
    static func pathspecs(_ changes: [Change], withOldPaths: Bool) -> Data {
        var data = Data()
        for change in changes {
            for path in [withOldPaths ? change.origPath : nil, change.path].compactMap({ $0 }) {
                data.append(contentsOf: Array(":(literal)".utf8))
                data.append(GitPath.bytes(path))
                data.append(0)
            }
        }
        return data
    }

    private func git(_ arguments: [String], in repo: String, stdin: Data? = nil, timeout: Duration) async -> GitResult {
        await runner.run(
            GitRequest(
                executable: setup.git, arguments: arguments, directory: repo,
                environment: setup.environment(background: false), stdin: stdin, timeout: timeout, background: false))
    }
}
