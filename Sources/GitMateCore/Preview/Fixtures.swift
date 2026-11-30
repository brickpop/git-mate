import Foundation

/// Repos in every state of §3, answered by a `FakeRunner`, for previews and tests.
///
/// `Fixture.ports(_:)` makes a folder for each fixture (a work tree with a `.git` folder, and the
/// file git leaves for an operation in progress) under a new temporary folder, lists them in a
/// `repos.json` there, and answers git from canned output. `.missing` gets no folder, and
/// `.loading` never answers its status. Pull and Merge work on `.behind` and `.diverged` (the
/// status stays as it was), and so do Stash, Pop and switching to any of the three branches. Every
/// repo with a commit shows the same three recent commits, the newest unpushed when ahead or on
/// `.noUpstream`.
/// Offline isn't a fixture: call `model.networkChanged(online: false)`.
///
///     let model = AppModel(ports: Fixture.ports())
///     model.start()
public enum Fixture: String, CaseIterable, Sendable {
    case clean, changes, ahead, behind, diverged, divergedWithChanges, noUpstream, upstreamGone, detached, unborn
    case merging, conflicted, stashed, secrets, needsApproval, failed, missing, loading
    /// Commit fails: a pre-commit hook refuses it.
    case hookFails
    /// Push is rejected: the remote has new commits.
    case pushRejected
    /// No upstream and no remote named origin: Publish says so.
    case noOrigin
    /// A fetch that never ends, until a user action cancels it: the spinner.
    case fetching
    /// Every fetch fails: the credentials were refused.
    case fetchFails
    /// Behind, with a local change that the pull would overwrite: git refuses the pull.
    case pullRefused
    /// Diverged, and the merge would conflict: GitMate aborts it.
    case mergeConflicts
    /// Never fetched by the user: GitMate doesn't contact its remote until ⌘R.
    case notFetched
    /// A stash whose pop conflicts: git keeps it.
    case popConflicts
    /// Changes that a switch would overwrite: git refuses.
    case switchRefused

    /// Ports with a fake git that answers for `fixtures`, which are listed in this order.
    public static func ports(_ fixtures: [Fixture] = allCases) -> AppModel.Ports {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(
            "GitMate Fixtures \(UUID().uuidString)")
        let data = root.appendingPathComponent("data")
        try? FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        let realRoot = SecureFile.realPath(root.path) ?? root.path
        for fixture in fixtures where fixture != .missing {
            let gitDir = realRoot + "/" + fixture.rawValue + "/.git"
            try? FileManager.default.createDirectory(atPath: gitDir, withIntermediateDirectories: true)
            if let marker = fixture.operationMarker {
                _ = FileManager.default.createFile(atPath: gitDir + "/" + marker, contents: Data())
            }
        }
        // Every fixture but `.notFetched` was fetched by the user once, so it fetches by itself.
        let entries = fixtures.map {
            RepoEntry(path: realRoot + "/" + $0.rawValue, fetchedByUser: $0 == .notFetched ? nil : true)
        }
        _ = ReposFile(folder: data).write(entries)
        return AppModel.Ports(
            runner: runner(), dataFolder: data, cacheFolder: root.appendingPathComponent("cache"),
            environment: ["PATH": "/usr/bin:/bin", "HOME": realRoot],
            home: realRoot, loginShell: "/bin/sh")
    }

    /// A fake git that answers for any fixture folder, by the folder's name.
    public static func runner() -> FakeRunner {
        FakeRunner { request in
            // The Command Line Tools are installed.
            if request.executable == GitSetup.xcodeSelect { return GitResult(exit: .code(0)) }
            // The login shell isn't read: the app's own environment is used.
            guard request.executable.hasSuffix("/git") else { return GitResult(exit: .code(1)) }
            if request.arguments == ["--version"] {
                return GitResult(exit: .code(0), stdout: Data("git version 2.47.0\n".utf8))
            }
            guard let fixture = Fixture(rawValue: (request.directory as NSString).lastPathComponent) else {
                return notARepo
            }
            return await fixture.answer(request)
        }
    }

    private static let notARepo = GitResult(
        exit: .code(128), stderr: Data("fatal: not a git repository (or any of the parent directories): .git\n".utf8))

    private func answer(_ request: GitRequest) async -> GitResult {
        switch request.subcommand {
        case "rev-parse":
            if request.arguments.contains("--is-bare-repository") {
                return GitResult(exit: .code(0), stdout: Data("false\n".utf8))
            }
            return ok("\(request.directory)\n\(request.directory)/.git\n")
        case "config":
            var config = Fixture.standardConfig
            if self == .needsApproval { config += ["local", "core.sshcommand\nssh -i ~/.ssh/work"] }
            return ok(config.joined(separator: "\0") + "\0")
        case "add":
            return ok("")
        case "fetch":
            switch self {
            case .fetching:
                try? await Task.sleep(for: .seconds(3600))
                return GitResult(exit: .signal(15), ending: .cancelled)
            case .fetchFails:
                return GitResult(
                    exit: .code(128),
                    stderr: Data(
                        ("remote: Invalid username or token.\n"
                            + "fatal: Authentication failed for 'https://github.com/brickpop/git-mate.git/'\n").utf8))
            default:
                return ok("")
            }
        case "merge":
            if self == .pullRefused && request.arguments.contains("--ff-only") {
                return GitResult(
                    exit: .code(1),
                    stderr: Data(
                        ("error: Your local changes to the following files would be overwritten by merge:\n"
                            + "\tSources/App.swift\nPlease commit your changes or stash them before you merge.\n"
                            + "Aborting\n").utf8))
            }
            if self == .mergeConflicts && request.arguments.contains("--no-edit") {
                return GitResult(
                    exit: .code(1),
                    stdout: Data(
                        ("Auto-merging Sources/App.swift\nCONFLICT (content): Merge conflict in Sources/App.swift\n"
                            + "Automatic merge failed; fix conflicts and then commit the result.\n").utf8))
            }
            return ok("")
        case "commit":
            guard self != .hookFails else {
                return GitResult(
                    exit: .code(1),
                    stderr: Data("husky - pre-commit hook exited with code 1 (error)\nlint: 3 problems\n".utf8))
            }
            return ok("[main 6b4ee97] Update App.swift\n")
        case "push":
            guard self != .pushRejected else {
                return GitResult(
                    exit: .code(1),
                    stderr: Data(
                        ("To https://github.com/brickpop/git-mate.git\n ! [rejected] main -> main (fetch first)\n"
                            + "error: failed to push some refs to 'https://github.com/brickpop/git-mate.git'\n").utf8))
            }
            return ok("")
        case "stash":
            guard self == .popConflicts && request.arguments.contains("pop") else { return ok("") }
            return GitResult(
                exit: .code(1),
                stdout: Data(
                    ("Auto-merging Sources/App.swift\nCONFLICT (content): Merge conflict in Sources/App.swift\n"
                        + "The stash entry is kept in case you need it again.\n").utf8))
        case "for-each-ref":
            return ok("main\nfeature/sidebar\nfix/login\n")
        case "switch":
            guard self == .switchRefused else { return ok("") }
            return GitResult(
                exit: .code(1),
                stderr: Data(
                    ("error: Your local changes to the following files would be overwritten by checkout:\n"
                        + "\tSources/App.swift\nPlease commit your changes or stash them before you switch branches.\n"
                        + "Aborting\n").utf8))
        case "log":
            let now = Int(Date().timeIntervalSince1970)
            return ok(
                Fixture.commits.map { "\($0.hash)\0\($0.hash.prefix(7))\0Ada\0\(now - $0.age)\0\($0.subject)\0\n" }
                    .joined())
        case "rev-list":
            // With no upstream, the commits on no remote: `.noUpstream` has one of its own.
            let count = request.arguments.contains("--remotes") ? (self == .noUpstream ? 1 : 0) : ahead
            return ok(Fixture.commits.prefix(count).map { $0.hash + "\n" }.joined())
        case "remote":
            return ok(self == .noOrigin ? "upstream\n" : "origin\n")
        case "diff":
            // The files a merge left conflicted.
            if request.arguments.contains("--diff-filter=U") {
                switch self {
                case .mergeConflicts: return ok("Sources/App.swift\0README.md\0")
                case .popConflicts: return ok("Sources/App.swift\0")
                default: return ok("")
                }
            }
            // The tracked changes of `.changes`, as `git diff --numstat -z HEAD` prints them.
            guard self == .changes else { return ok("") }
            let records = [
                "12\t3\tSources/App.swift", "40\t0\tSources/New.swift", "0\t7\tdocs/Old.md", "0\t0\t", "readme.txt",
                "README.md",
            ]
            return ok(records.joined(separator: "\0") + "\0")
        case "status":
            switch self {
            case .loading:
                try? await Task.sleep(for: .seconds(3600))
                return GitResult(exit: .signal(15), ending: .cancelled)
            case .failed:
                return GitResult(exit: .code(128), stderr: Data("fatal: index file corrupt\n".utf8))
            default:
                return ok(statusRecords.joined(separator: "\0") + "\0")
            }
        default:
            return GitResult(exit: .code(1), stderr: Data("error: the fixtures don't answer this\n".utf8))
        }
    }

    private func ok(_ stdout: String) -> GitResult {
        GitResult(exit: .code(0), stdout: Data(stdout.utf8))
    }

    /// What `git init` writes, plus a remote: allowed config only (§4.4).
    private static let standardConfig = [
        "local", "core.repositoryformatversion\n0", "local", "core.filemode\ntrue", "local", "core.bare\nfalse",
        "local", "remote.origin.url\nhttps://github.com/brickpop/git-mate.git",
        "local", "remote.origin.fetch\n+refs/heads/*:refs/remotes/origin/*",
    ]

    /// The recent commits every fixture shows, newest first: hash, age in seconds, subject.
    private static let commits: [(hash: String, age: Int, subject: String)] = [
        ("a1b2c3d4e5f60718293a4b5c6d7e8f9012345678", 2 * 3600, "Add sidebar"),
        ("9f8e7d6c5b4a39281706f5e4d3c2b1a098765432", 3 * 3600, "Repo status model"),
        ("1234567890abcdef1234567890abcdef12345678", 26 * 3600, "First window"),
    ]

    /// How many commits the fixture's branch is ahead of its upstream.
    private var ahead: Int {
        let line = statusRecords.first { $0.hasPrefix("# branch.ab +") }
        return line.flatMap { Int($0.dropFirst("# branch.ab +".count).prefix { $0.isNumber }) } ?? 0
    }

    /// The file git leaves in the git dir while the operation runs.
    private var operationMarker: String? {
        self == .merging ? "MERGE_HEAD" : nil
    }

    private static let oid = "6b4ee9750d2f0d1a3e8c9b7a5f4e3d2c1b0a9f8e"

    /// The porcelain v2 records `git status` prints for the fixture, without their NULs.
    private var statusRecords: [String] {
        let branch = ["# branch.oid \(Fixture.oid)", "# branch.head main"]
        func tracking(ahead: Int, behind: Int) -> [String] {
            branch + ["# branch.upstream origin/main", "# branch.ab +\(ahead) -\(behind)"]
        }
        let modified = "1 .M N... 100644 100644 100644 \(Fixture.oid) \(Fixture.oid) Sources/App.swift"
        let added =
            "1 A. N... 000000 100644 100644 0000000000000000000000000000000000000000 \(Fixture.oid) Sources/New.swift"
        let deleted =
            "1 D. N... 100644 000000 000000 \(Fixture.oid) 0000000000000000000000000000000000000000 docs/Old.md"
        let renamed = ["2 R. N... 100644 100644 100644 \(Fixture.oid) \(Fixture.oid) R100 README.md", "readme.txt"]
        let untracked = "? notes/todo with spaces.txt"
        switch self {
        case .clean, .loading, .failed, .missing, .needsApproval: return tracking(ahead: 0, behind: 0)
        case .hookFails: return tracking(ahead: 0, behind: 0) + [modified, added]
        case .pushRejected: return tracking(ahead: 1, behind: 0)
        case .noOrigin: return branch
        case .fetching, .fetchFails, .notFetched: return tracking(ahead: 0, behind: 0)
        case .popConflicts: return tracking(ahead: 0, behind: 0) + ["# stash 1"]
        case .switchRefused: return tracking(ahead: 0, behind: 0) + [modified]
        case .pullRefused: return tracking(ahead: 0, behind: 3) + [modified]
        case .mergeConflicts: return tracking(ahead: 1, behind: 2)
        case .changes: return tracking(ahead: 0, behind: 0) + [modified, added, deleted] + renamed + [untracked]
        case .ahead: return tracking(ahead: 2, behind: 0)
        case .behind: return tracking(ahead: 0, behind: 3)
        case .diverged: return tracking(ahead: 1, behind: 2) + [untracked]
        case .divergedWithChanges: return tracking(ahead: 1, behind: 2) + [modified]
        case .noUpstream: return branch + [modified]
        case .upstreamGone: return branch + ["# branch.upstream origin/feature"]
        case .detached: return ["# branch.oid \(Fixture.oid)", "# branch.head (detached)", modified]
        case .unborn: return ["# branch.oid (initial)", "# branch.head main", "? README.md"]
        case .merging: return tracking(ahead: 1, behind: 1) + [modified]
        case .conflicted:
            return tracking(ahead: 0, behind: 0) + [
                "u UU N... 100644 100644 100644 100644 \(Fixture.oid) \(Fixture.oid) \(Fixture.oid) Sources/App.swift"
            ]
        case .stashed: return tracking(ahead: 0, behind: 0) + ["# stash 2"]
        case .secrets: return tracking(ahead: 0, behind: 0) + [modified, "? .env.local", "? certs/server.pem"]
        }
    }
}
