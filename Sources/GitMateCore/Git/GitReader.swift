import Foundation

/// Runs the reads the model needs and turns their output into values, off the main actor:
/// only parsed values reach `RepoItem` (§4.1).
struct GitReader: Sendable {
    let runner: ProcessRunner
    let setup: GitSetup

    /// Reads: 15 s (§4.1).
    static let readTimeout: Duration = .seconds(15)

    /// Where a folder's repo is (§8).
    enum Location: Equatable {
        /// The work tree's real path, and its git dir.
        case repo(top: String, gitDir: String)
        case notFound
        /// It is there, but it is a file.
        case notAFolder
        case notARepo
        case bare
        /// git refused it (dubious ownership, a damaged repo), in its words.
        case refused(Problem)
    }

    /// Finds the repo `folder` is in: `git rev-parse --show-toplevel --absolute-git-dir`, run in
    /// the folder's real path as a background read.
    @concurrent
    func locate(_ folder: String) async -> Location {
        guard let real = SecureFile.realPath(folder) else { return .notFound }
        guard isFolder(real) else { return .notAFolder }
        let result = await git(["rev-parse", "--show-toplevel", "--absolute-git-dir"], in: real)
        if result.succeeded {
            let lines = String(decoding: result.stdout, as: UTF8.self).split(separator: "\n").map(String.init)
            guard lines.count == 2, let top = SecureFile.realPath(lines[0]) else {
                return .refused(Problem(action: nil, summary: Strings.Status.unreadable, details: ""))
            }
            return .repo(top: top, gitDir: lines[1])
        }
        // git's messages aren't parsed (§4.2): the cause is found by asking again, or by looking.
        let bare = await git(["rev-parse", "--is-bare-repository"], in: real)
        if bare.succeeded && String(decoding: bare.stdout, as: UTF8.self).hasPrefix("true") { return .bare }
        return hasGitEntry(atOrAbove: real) ? .refused(Problem(action: nil, result: result)) : .notARepo
    }

    /// What a refresh found.
    struct Refreshed {
        let state: RepoState
        /// Where the git dir is; nil when it must be found again.
        let gitDir: String?
        /// The repo's extra config lines, as git has them (§4.4): what `allow()` saves.
        var extraConfig: [String] = []
    }

    /// The repo's state now (§5.1): its config checked first (§4.4), then its status, then the
    /// operation in progress. `gitDir` is where it was last found; nil finds it again.
    @concurrent
    func refresh(_ repo: String, gitDir: String?, allowed: [String]) async -> Refreshed {
        // A path someone wrote by hand in repos.json may be relative: it means nothing here.
        guard repo.hasPrefix("/"), isFolder(repo) else { return Refreshed(state: .missing, gitDir: nil) }
        var gitDir = gitDir
        if gitDir == nil || !FileManager.default.fileExists(atPath: gitDir!) {
            switch await locate(repo) {
            case .repo(let top, let found) where top == repo: gitDir = found
            case .refused(let problem): return Refreshed(state: .failed(problem), gitDir: nil)
            default: return Refreshed(state: .missing, gitDir: nil)
            }
        }
        guard let gitDir else { return Refreshed(state: .missing, gitDir: nil) }

        let config = await git(RepoConfig.listArguments, in: repo)
        guard config.succeeded else { return Refreshed(state: failed(config), gitDir: gitDir) }
        let extras = RepoConfig.extraLines(Array(config.stdout))
        if !extras.isEmpty && extras != allowed {
            return Refreshed(
                state: .needsApproval(extras.map { Visible.text($0) }), gitDir: gitDir, extraConfig: extras)
        }

        // --ignore-submodules=dirty: a status inside each submodule would run commands from the
        // submodule's own config, which the check above doesn't see. A submodule at another
        // commit still shows as changed.
        let status = await git(
            RepoConfig.backgroundOverrides + [
                "status", "--porcelain=v2", "--branch", "--show-stash", "-z", "--untracked-files=all",
                "--ignore-submodules=dirty",
            ], in: repo)
        guard status.succeeded else { return Refreshed(state: failed(status), gitDir: gitDir) }
        do {
            let parsed = try StatusParser.parse(status.stdout, operation: OperationProbe.operation(gitDir: gitDir))
            return Refreshed(state: .ready(parsed), gitDir: gitDir)
        } catch {
            let details = if case .unexpected(let record) = error { Visible.text(record) } else { "" }
            return Refreshed(
                state: .failed(Problem(action: nil, summary: Strings.Status.unreadable, details: details)),
                gitDir: gitDir)
        }
    }

    /// A background read in `directory`.
    private func git(_ arguments: [String], in directory: String) async -> GitResult {
        await runner.run(
            GitRequest(
                executable: setup.git, arguments: arguments, directory: directory,
                environment: setup.environment(background: true), timeout: Self.readTimeout, background: true))
    }

    /// A status read that failed: git's words, or GitMate's when git was stopped.
    private func failed(_ result: GitResult) -> RepoState {
        switch result.ending {
        case .tooMuchOutput:
            .failed(Problem(action: nil, summary: Strings.Status.tooManyChanges, details: ""))
        case .timedOut:
            .failed(
                Problem(
                    action: nil, summary: Strings.Status.timedOut(seconds: Int(Self.readTimeout.components.seconds)),
                    details: ""))
        case .normal, .cancelled:
            .failed(Problem(action: nil, result: result))
        }
    }

    private func isFolder(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// Whether `folder` or a folder above it has a `.git` entry: a repo git refused, not a
    /// folder outside any repo.
    private func hasGitEntry(atOrAbove folder: String) -> Bool {
        var current = URL(fileURLWithPath: folder)
        while true {
            if FileManager.default.fileExists(atPath: current.appendingPathComponent(".git").path) { return true }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { return false }
            current = parent
        }
    }
}

extension Problem {
    /// git's output as a problem: its stderr (or stdout, when stderr is empty), with every URL's
    /// user info hidden and its control and bidi characters made visible (§9, S5). The summary is
    /// the first line that isn't empty.
    init(action: RepoAction?, result: GitResult) {
        let output = result.stderr.isEmpty ? result.stdout : result.stderr
        let text = Self.redacted(String(decoding: output, as: UTF8.self)).trimmingCharacters(
            in: .whitespacesAndNewlines)
        let firstLine = text.split(separator: "\n").first.map(String.init) ?? Strings.Status.noOutput
        self.init(
            action: action, summary: Visible.text(firstLine), details: Visible.text(text, keepingLineBreaks: true))
    }

    /// `https://TOKEN@host` and `https://user:secret@host` become `https://***@host`.
    static func redacted(_ text: String) -> String {
        text.replacing(#/://[^/\s@]+@/#, with: "://***@")
    }
}
