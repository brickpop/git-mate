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

    /// A fetch the user started (§5.2): by hand, in a pull, or after a rejected push (§5.6).
    /// The problem is reported as `action`'s.
    @concurrent
    func fetch(_ repo: String, for action: RepoAction = .fetch) async -> Problem? {
        let fetch = await git(["fetch", "--quiet", "--no-auto-maintenance"], in: repo, timeout: Self.fetchTimeout)
        return fetch.succeeded ? nil : Problem(action: action, result: fetch)
    }

    /// Pull (§5.3): a fetch, then a fast-forward to the upstream. Not `git pull`, so pull settings
    /// can't change what happens. When local changes would be overwritten, git refuses and nothing
    /// changes.
    @concurrent
    func pull(_ repo: String) async -> Problem? {
        if let problem = await fetch(repo, for: .pull) { return problem }
        let merge = await git(["merge", "--ff-only", "@{upstream}"], in: repo, timeout: Self.hookTimeout)
        return merge.succeeded ? nil : Problem(action: .pull, result: merge)
    }

    /// Merge (§5.4): merges the upstream into a clean tree. A merge that fails and is left in
    /// progress (conflicts, or a hook that refused the merge commit) is aborted at once, so the
    /// repo is as it was. With conflicts, the problem says how many files; otherwise it is git's.
    @concurrent
    func merge(_ repo: String, upstream: String) async -> Problem? {
        let merge = await git(["merge", "--no-edit", "@{upstream}"], in: repo, timeout: Self.hookTimeout)
        if merge.succeeded { return nil }
        let problem = Problem(action: .merge, result: merge)
        let inProgress = await git(
            ["rev-parse", "--quiet", "--verify", "MERGE_HEAD"], in: repo, timeout: GitReader.readTimeout)
        guard inProgress.succeeded else { return problem }
        let conflicts = await conflictedFiles(repo)
        let abort = await git(["merge", "--abort"], in: repo, timeout: Self.hookTimeout)
        guard abort.succeeded else { return Problem(action: .merge, result: abort) }
        guard conflicts > 0 else { return problem }
        return Problem(
            action: .merge, summary: Strings.Merge.conflicts(upstream: upstream, files: conflicts),
            details: problem.details, offersTerminal: true)
    }

    /// Stash (§5.8): every change, untracked files too.
    @concurrent
    func stash(_ repo: String) async -> Problem? {
        let stash = await git(["stash", "push", "--include-untracked"], in: repo, timeout: Self.hookTimeout)
        return stash.succeeded ? nil : Problem(action: .stash, result: stash)
    }

    /// Pop (§5.8): the latest stash. On conflicts git keeps the stash, the repo shows the
    /// conflicted files, and the problem says how many; otherwise a failure is git's.
    @concurrent
    func pop(_ repo: String) async -> Problem? {
        let pop = await git(["stash", "pop"], in: repo, timeout: Self.hookTimeout)
        if pop.succeeded { return nil }
        let problem = Problem(action: .pop, result: pop)
        let conflicts = await conflictedFiles(repo)
        guard conflicts > 0 else { return problem }
        return Problem(
            action: .pop, summary: Strings.Stash.popConflicts(files: conflicts), details: problem.details,
            offersTerminal: true)
    }

    /// How many files are left conflicted, by `git diff --diff-filter=U`; 0 when it can't tell.
    private func conflictedFiles(_ repo: String) async -> Int {
        let unmerged = await git(
            ["diff", "--name-only", "--diff-filter=U", "-z"], in: repo, timeout: GitReader.readTimeout)
        return unmerged.succeeded ? unmerged.stdout.split(separator: 0).count : 0
    }

    /// Switch branch (§5.7). `branch` comes from the repo's own branch list, after
    /// `--end-of-options`. git carries local changes across, or refuses if they would be lost.
    @concurrent
    func switchTo(_ repo: String, branch: String) async -> Problem? {
        let result = await git(["switch", "--end-of-options", branch], in: repo, timeout: Self.hookTimeout)
        return result.succeeded ? nil : Problem(action: .switchBranch, result: result)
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
