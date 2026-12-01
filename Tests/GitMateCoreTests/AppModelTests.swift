import Foundation
import Testing

@testable import GitMateCore

/// The model with the real git, in temporary repos (§3.2, §4, §7, §8).
@MainActor
@Suite struct AppModelTests {
    private let box = GitSandbox()

    private func started(_ runner: ProcessRunner = POSIXProcessRunner()) async -> AppModel {
        let model = AppModel(ports: box.ports(runner: runner))
        model.start()
        await model.idle()
        return model
    }

    private func url(_ path: String) -> URL { URL(fileURLWithPath: path) }

    private func savedPaths() throws -> [String] {
        try ReposFile(folder: url(box.temp.at("data"))).load().get().map(\.path)
    }

    private func status(_ item: RepoItem?) -> RepoStatus? {
        if case .ready(let status) = item?.state { status } else { nil }
    }

    // MARK: Adding

    @Test func addingAFolderInsideARepoAddsTheRepoAndSavesIt() async throws {
        let repo = box.repo("code/heads-up")
        box.temp.folder("code/heads-up/Sources/Deep")
        let model = await started()
        #expect(model.gitProblem == nil)

        let ids = await model.add([url(repo + "/Sources/Deep")])
        await model.idle()
        #expect(ids == [RepoID(path: repo)])
        #expect(model.repos.map(\.name) == ["heads-up"])
        #expect(status(model.repos.first)?.head == .branch("main"))
        #expect(try savedPaths() == [repo])
        #expect(model.notice == nil)
    }

    @Test func aRepoAlreadyThereIsReturnedNotAddedTwice() async throws {
        let repo = box.repo("one")
        let model = await started()
        _ = await model.add([url(repo)])
        let again = await model.add([url(repo), url(repo + "/.")])
        #expect(again == [RepoID(path: repo), RepoID(path: repo)])
        #expect(model.repos.count == 1)
    }

    @Test func foldersThatCantBeAddedAreNamedInOneNotice() async throws {
        let good = box.repo("good")
        let plain = box.temp.folder("Photos")
        box.git(["init", "-q", "--bare", box.temp.at("server.git")], in: box.temp.path)
        box.temp.write("notes.txt", "a file\n")
        let model = await started()
        let ids = await model.add([
            url(plain), url(box.temp.at("server.git")), url(good), url(box.temp.at("gone")),
            url(box.temp.at("notes.txt")),
        ])
        #expect(ids == [RepoID(path: good)])
        #expect(
            model.notice?.text
                == "“Photos” is not a Git repo. “server.git” is a bare repo, with no files to commit. "
                + "“gone” can't be found. “notes.txt” isn't a folder.")
    }

    @Test func aRepoGitRefusesShowsGitsLine() async throws {
        let broken = box.repo("broken")
        try "not a ref".write(toFile: broken + "/.git/HEAD", atomically: true, encoding: .utf8)
        let model = await started()
        #expect(await model.add([url(broken)]) == [])
        #expect(model.notice?.text.hasPrefix("“broken”: fatal: ") == true)
    }

    @Test func addingAtAnIndexKeepsTheFoldersOrder() async throws {
        let a = box.repo("a")
        let b = box.repo("b")
        let c = box.repo("c")
        let model = await started()
        _ = await model.add([url(a)])
        _ = await model.add([url(b), url(c)], at: 0)
        #expect(model.repos.map(\.name) == ["b", "c", "a"])
        #expect(try savedPaths() == [b, c, a])
    }

    @Test func reposWithTheSameFolderNameShowTheirParent() async throws {
        let work = box.repo("work/app")
        let home = box.repo("home/app")
        let other = box.repo("home/site")
        let model = await started()
        _ = await model.add([url(work), url(home), url(other)])
        #expect(model.repos.map(\.name) == ["work/app", "home/app", "site"])
        model.remove(RepoID(path: home))
        #expect(model.repos.map(\.name) == ["app", "site"])
    }

    // MARK: Moving, removing, relocating

    @Test func movingAndRemovingAreSaved() async throws {
        let paths = ["a", "b", "c", "d"].map { box.repo($0) }
        let model = await started()
        _ = await model.add(paths.map(url))
        model.move(from: IndexSet([0, 2]), to: 4)
        #expect(model.repos.map(\.name) == ["b", "d", "a", "c"])
        model.move(from: IndexSet([3]), to: 0)
        #expect(model.repos.map(\.name) == ["c", "b", "d", "a"])
        model.remove(RepoID(path: paths[1]))
        #expect(try savedPaths() == [paths[2], paths[3], paths[0]])
        // The folder itself is left alone.
        #expect(FileManager.default.fileExists(atPath: paths[1] + "/.git"))
    }

    @Test func aDeletedFolderIsMissingUntilItComesBackOrIsLocated() async throws {
        let repo = box.repo("moved")
        let other = box.repo("first")
        let model = await started()
        _ = await model.add([url(other), url(repo)])
        try FileManager.default.moveItem(atPath: repo, toPath: box.temp.at("new-place"))
        model.windowBecameKey()
        await model.idle()
        #expect(model.repos[1].state == .missing)
        #expect(model.attentionCount == 2)  // `first` has no upstream

        // Locating it somewhere that isn't a repo fails and says why.
        #expect(await model.relocate(RepoID(path: repo), to: url(box.temp.folder("empty"))) == nil)
        #expect(model.notice?.text == "“empty” is not a Git repo.")

        #expect(
            await model.relocate(RepoID(path: repo), to: url(box.temp.at("new-place")))
                == RepoID(path: box.temp.at("new-place")))
        await model.idle()
        #expect(model.repos.map(\.id.path) == [other, box.temp.at("new-place")])
        #expect(status(model.repos[1])?.head == .branch("main"))
        #expect(try savedPaths() == [other, box.temp.at("new-place")])

        // A folder that comes back is read again.
        try FileManager.default.moveItem(atPath: box.temp.at("new-place"), toPath: box.temp.at("away"))
        model.windowBecameKey()
        await model.idle()
        #expect(model.repos[1].state == .missing)
        try FileManager.default.moveItem(atPath: box.temp.at("away"), toPath: box.temp.at("new-place"))
        model.windowBecameKey()
        await model.idle()
        #expect(status(model.repos[1]) != nil)
    }

    @Test func locatingARepoAlreadyInTheListDropsTheMissingOne() async throws {
        let kept = box.repo("kept")
        let lost = box.repo("lost")
        let model = await started()
        _ = await model.add([url(kept), url(lost)])
        try FileManager.default.removeItem(atPath: lost)
        #expect(await model.relocate(RepoID(path: lost), to: url(kept)) == RepoID(path: kept))
        #expect(model.repos.map(\.id.path) == [kept])
    }

    // MARK: Repo config (§4.4)

    @Test func unknownConfigStopsBackgroundWorkUntilAllowed() async throws {
        let repo = box.repo("risky")
        box.git(["config", "core.sshCommand", "ssh -i ~/.ssh/work"], in: repo)
        let runner = RecordingRunner()
        let model = await started(runner)
        _ = await model.add([url(repo)])
        await model.idle()
        let item = try #require(model.repos.first)
        #expect(item.state == .needsApproval(["core.sshcommand=ssh -i ~/.ssh/work"]))
        #expect(item.needsAttention)
        // Not even a status read ran.
        #expect(!runner.requests.contains { $0.subcommand == "status" })

        item.allow()
        await model.idle()
        #expect(status(item) != nil)
        let saved = try ReposFile(folder: url(box.temp.at("data"))).load().get()
        #expect(saved.first?.allowedConfig == ["core.sshcommand=ssh -i ~/.ssh/work"])

        // A changed value asks again.
        box.git(["config", "core.sshCommand", "ssh -i ~/.ssh/other"], in: repo)
        model.windowBecameKey()
        await model.idle()
        #expect(item.state == .needsApproval(["core.sshcommand=ssh -i ~/.ssh/other"]))

        // The allowed lines survive a restart.
        box.git(["config", "core.sshCommand", "ssh -i ~/.ssh/work"], in: repo)
        let restarted = await started()
        #expect(status(restarted.repos.first) != nil)
    }

    @Test func approvalComparesTheRawValuesNotHowTheyLook() async throws {
        let repo = box.repo("lookalike")
        box.git(["config", "alias.x", "!sh -c 'echo a\\nb'"], in: repo)  // a backslash, then n
        let model = await started()
        _ = await model.add([url(repo)])
        await model.idle()
        let item = try #require(model.repos.first)
        // Shown visible, saved as git has it.
        #expect(item.state == .needsApproval(["alias.x=!sh -c 'echo a\\\\nb'"]))
        item.allow()
        await model.idle()
        #expect(status(item) != nil)
        let saved = try ReposFile(folder: url(box.temp.at("data"))).load().get()
        #expect(saved.first?.allowedConfig == ["alias.x=!sh -c 'echo a\\nb'"])

        // The same value with a real newline (a second command) asks again, and looks different.
        box.git(["config", "alias.x", "!sh -c 'echo a\nb'"], in: repo)
        model.windowBecameKey()
        await model.idle()
        #expect(item.state == .needsApproval(["alias.x=!sh -c 'echo a\\nb'"]))
        // Bidi characters in a value are shown visible.
        box.git(["config", "alias.x", "ssh\u{202E} -i k"], in: repo)
        model.windowBecameKey()
        await model.idle()
        #expect(item.state == .needsApproval(["alias.x=ssh\\u{202E} -i k"]))
    }

    @Test func backgroundWorkNeverChangesTheRepo() async throws {
        let repo = box.repo("quiet")
        // An fsmonitor command that would leave a mark if it ran.
        let mark = box.temp.at("fsmonitor-ran")
        box.temp.write("monitor.sh", "#!/bin/sh\ntouch '\(mark)'\n")
        chmod(box.temp.at("monitor.sh"), 0o755)
        box.git(["config", "core.fsmonitor", box.temp.at("monitor.sh")], in: repo)
        box.temp.write("quiet/README.md", "changed\n")
        let index = repo + "/.git/index"
        let indexBefore = try FileManager.default.attributesOfItem(atPath: index)[.modificationDate] as? Date

        let runner = RecordingRunner()
        let model = await started(runner)
        _ = await model.add([url(repo)])
        model.windowBecameKey()
        await model.idle()
        #expect(status(model.repos.first)?.changes == [Change(path: "README.md", kind: .modified)])

        #expect(!FileManager.default.fileExists(atPath: mark))
        #expect(!FileManager.default.fileExists(atPath: repo + "/.git/index.lock"))
        let indexAfter = try FileManager.default.attributesOfItem(atPath: index)[.modificationDate] as? Date
        #expect(indexAfter == indexBefore)

        // Every run was a background read, with no prompt, no editor, no pager and no locks.
        let runs = runner.requests.filter { $0.executable.hasSuffix("/git") }
        #expect(!runs.isEmpty)
        for run in runs {
            #expect(run.background)
            #expect(["rev-parse", "config", "status", "fetch", nil].contains(run.subcommand), "\(run.arguments)")
            #expect(run.environment["GIT_OPTIONAL_LOCKS"] == "0")
            #expect(run.environment["GCM_INTERACTIVE"] == "never" && run.environment["SSH_ASKPASS_REQUIRE"] == "never")
            #expect(run.environment["GIT_TERMINAL_PROMPT"] == "0")
            #expect(run.environment["GIT_EDITOR"] == ":" && run.environment["GIT_PAGER"] == "cat")
            if run.subcommand == "status" || run.subcommand == "fetch" {
                #expect(
                    Array(run.arguments.prefix(RepoConfig.backgroundOverrides.count)) == RepoConfig.backgroundOverrides)
            }
        }
    }

    @Test func aSubmodulesOwnConfigRunsNothingInTheBackground() async throws {
        let sub = box.repo("sub")
        let repo = box.repo("top")
        box.git(["-c", "protocol.file.allow=always", "submodule", "add", "-q", sub, "sub"], in: repo)
        box.git(["commit", "-q", "-m", "Add sub"], in: repo)
        // The submodule's own config, which the superproject's config check doesn't see (Scan S1).
        let mark = box.temp.at("filter-ran")
        box.git(["config", "filter.x.clean", "sh -c 'touch \(mark); cat'"], in: repo + "/sub")
        box.temp.write("top/.git/modules/sub/info/attributes", "* filter=x\n")
        let old = Date(timeIntervalSince1970: 946_684_800)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: repo + "/sub/README.md")

        // A change of the superproject's own, so the selected repo's sizes are read too (Scan A1).
        box.temp.write("top/a.txt", "a\n")
        // Fetched by the user before, so it is fetched automatically too (§5.2).
        box.listFetched([repo])

        let runner = RecordingRunner()
        let model = await started(runner)
        try #require(model.repos.first).select()
        await model.idle()
        #expect(status(model.repos.first)?.changes == [Change(path: "a.txt", kind: .untracked)])
        #expect(runner.requests.contains { $0.subcommand == "diff" })
        #expect(!FileManager.default.fileExists(atPath: mark))

        // A submodule at another commit still shows as changed.
        box.git(["commit", "-q", "--allow-empty", "-m", "Moved"], in: repo + "/sub")
        try? FileManager.default.removeItem(atPath: mark)  // that commit, run here, runs the filter
        model.windowBecameKey()
        await model.idle()
        #expect(
            status(model.repos.first)?.changes
                == [Change(path: "a.txt", kind: .untracked), Change(path: "sub", kind: .submodule)])
        #expect(!FileManager.default.fileExists(atPath: mark))

        // Every background git command keeps out of the submodules: reads of the work tree with
        // `--ignore-submodules=dirty`, the fetch with `--no-recurse-submodules`. Only commands that
        // read refs and objects, never the work tree, may leave the flag out; a new command must
        // be added to one list or the other.
        let flags = [
            "status": "--ignore-submodules=dirty", "diff": "--ignore-submodules=dirty",
            "fetch": "--no-recurse-submodules",
        ]
        let refsOnly = ["rev-parse", "config", "log", "rev-list", "for-each-ref"]
        let runs = runner.requests.filter {
            $0.background && $0.subcommand != nil && !refsOnly.contains($0.subcommand ?? "")
        }
        #expect(Set(runs.compactMap(\.subcommand)) == Set(flags.keys))
        #expect(runner.requests.contains { $0.background && $0.subcommand == "log" })
        for run in runs {
            #expect(run.arguments.contains(flags[run.subcommand ?? ""] ?? "?"), "\(run.arguments)")
        }
    }

    // MARK: repos.json can't be used (§7)

    @Test func aBrokenListIsNeverWrittenUntilItReloads() async throws {
        let repo = box.repo("listed")
        box.temp.write("data/repos.json", "{ broken")
        let model = await started()
        #expect(model.loadError == .unreadable(reason: "it isn't valid JSON"))
        #expect(model.repos.isEmpty)
        #expect(await model.add([url(repo)]) == [])
        model.remove(RepoID(path: repo))
        #expect(try String(contentsOfFile: box.temp.at("data/repos.json"), encoding: .utf8) == "{ broken")

        box.temp.write("data/repos.json", #"{ "version": 1, "repos": [ { "path": "\#(repo)" } ] }"#)
        model.reload()
        await model.idle()
        #expect(model.loadError == nil)
        #expect(status(model.repos.first) != nil)
    }

    // MARK: Git itself (§4.2)

    /// What the fake git below answers; the test changes it, as installing or updating git would.
    final class FakeGitState: @unchecked Sendable {
        private let lock = NSLock()
        private var value: (path: String, version: String?)
        private var gate: Gate?
        init(path: String, version: String?) { value = (path, version) }
        var current: (path: String, version: String?) {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
        /// When set, `--version` answers only once it opens.
        var answer: Gate? {
            get { lock.withLock { gate } }
            set { lock.withLock { gate = newValue } }
        }
    }

    /// A fake git: the login shell prints the state's path as PATH, and `--version` says its
    /// version, or fails when it is nil. `xcode-select -p` says the Command Line Tools are
    /// installed exactly when git has a version: without them, /usr/bin/git is the stub.
    private func fakeGit(_ state: FakeGitState) -> FakeRunner {
        FakeRunner { request in
            let (path, version) = state.current
            if request.executable == GitSetup.xcodeSelect {
                return GitResult(exit: .code(version == nil ? 2 : 0))
            }
            if request.arguments.first == "-l", let script = request.arguments.last,
                let marker = script.split(separator: " ").first(where: { $0.hasSuffix("_BEGIN;") })
            {
                let name = marker.dropLast("_BEGIN;".count)
                return GitResult(exit: .code(0), stdout: Data("\n\(name)_BEGIN\nPATH=\(path)\0\n\(name)_END\n".utf8))
            }
            if request.arguments == ["--version"] {
                await state.answer?.wait()
                guard let version else { return GitResult(exit: .code(1), stderr: Data("xcrun: error\n".utf8)) }
                return GitResult(exit: .code(0), stdout: Data(version.utf8))
            }
            return GitResult(exit: .code(1))
        }
    }

    @Test func withNoGitInstallIsOfferedAndGitIsLookedForAgainOnFocus() async throws {
        let bin = box.temp.folder("tools/bin")
        for path in [box.temp.path, box.temp.at("tools"), bin] { chmod(path, 0o755) }
        let state = FakeGitState(path: bin, version: "git version 2.47.0\n")
        let model = await started(fakeGit(state))
        #expect(
            model.gitProblem
                == GitProblem(message: "GitMate needs Git. Install the Xcode Command Line Tools.", offersInstall: true))
        // The user installed git into a folder already on PATH, then came back to the window.
        box.temp.write("tools/bin/git", "#!/bin/sh\n")
        chmod(bin + "/git", 0o755)
        guard ShellEnvironment.isSafeFolder(bin) else { return }  // the machine's temp folder isn't safe
        model.windowBecameKey()
        await model.idle()
        #expect(model.gitProblem == nil)
    }

    @Test func theStubIsNeverRunWithoutTheCommandLineTools() async throws {
        guard GitSetup.findGit(path: "/usr/bin") == GitSetup.stubPath else { return }  // git is a link here
        let state = FakeGitState(path: "/usr/bin", version: nil)
        let runner = fakeGit(state)
        let model = await started(runner)
        #expect(
            model.gitProblem
                == GitProblem(message: "GitMate needs Git. Install the Xcode Command Line Tools.", offersInstall: true))
        // Closing macOS's install dialog brings the window back: still never the stub.
        model.windowBecameKey()
        await model.idle()
        #expect(runner.requests.filter { $0.executable == GitSetup.xcodeSelect }.map(\.arguments) == [["-p"], ["-p"]])
        #expect(!runner.requests.contains { $0.executable == GitSetup.stubPath })

        // Once the tools are installed, git runs.
        state.current = ("/usr/bin", "git version 2.39.5 (Apple Git-154)\n")
        model.windowBecameKey()
        await model.idle()
        #expect(model.gitProblem == nil)
        #expect(runner.requests.last { $0.executable == GitSetup.stubPath }?.arguments == ["--version"])
    }

    @Test func aRecheckKeepsTheProblemUntilItEndsAndReadsTheShellOnce() async throws {
        let state = FakeGitState(path: "/usr/bin", version: "git version 2.30.1\n")
        let runner = fakeGit(state)
        let model = await started(runner)
        let old = try #require(model.gitProblem)

        state.current = ("/usr/bin", "git version 2.47.0\n")
        let answer = Gate()
        state.answer = answer
        model.windowBecameKey()
        await waitUntil { runner.requests.filter { $0.arguments == ["--version"] }.count == 2 }
        #expect(model.gitProblem == old)  // no flicker while git answers
        answer.open()
        await model.idle()
        #expect(model.gitProblem == nil)
        #expect(runner.requests.filter { $0.arguments.first == "-l" }.count == 1)
    }

    @Test func aTooOldGitSaysToUpdateItWithoutInstall() async throws {
        let git = try #require(GitSetup.findGit(path: "/usr/bin"))
        let state = FakeGitState(path: "/usr/bin", version: "git version 2.30.1\n")
        let model = await started(fakeGit(state))
        #expect(
            model.gitProblem
                == GitProblem(
                    message:
                        "GitMate needs Git 2.35 or newer. The Git at \(git) is 2.30.1. Update it, then come back to this window.",
                    offersInstall: false))
        state.current = ("/usr/bin", "git version 2.47.0\n")
        model.windowBecameKey()
        await model.idle()
        #expect(model.gitProblem == nil)
    }

    @Test func aBrokenGitElsewhereSaysSoWithoutInstall() async throws {
        let bin = box.temp.folder("tools/bin")
        box.temp.write("tools/bin/git", "#!/bin/sh\nexit 1\n")
        for path in [box.temp.path, box.temp.at("tools"), bin] { chmod(path, 0o755) }
        chmod(bin + "/git", 0o755)
        guard ShellEnvironment.isSafeFolder(bin) else { return }  // the machine's temp folder isn't safe
        let model = await started(fakeGit(FakeGitState(path: bin, version: nil)))
        #expect(
            model.gitProblem
                == GitProblem(
                    message: "GitMate couldn't run the Git at \(bin)/git. Fix it, then come back to this window.",
                    offersInstall: false))
    }

    @Test func theVersionCheckRunsTheGitFoundWithTheShellsEnvironment() async throws {
        let runner = fakeGit(FakeGitState(path: "/usr/bin", version: "git version 2.39.5 (Apple Git-154)\n"))
        let model = await started(runner)
        #expect(model.gitProblem == nil)
        let check = try #require(runner.requests.first { $0.arguments == ["--version"] })
        #expect(check.environment["PATH"] == "/usr/bin" && check.directory == box.home)
    }

    @Test func installAsksXcodeSelect() async throws {
        let runner = FakeRunner { _ in GitResult(exit: .code(0)) }
        let model = AppModel(ports: box.ports(runner: runner))
        model.installCommandLineTools()
        await model.installing?.value
        let install = try #require(runner.requests.last)
        #expect(install.executable == "/usr/bin/xcode-select" && install.arguments == ["--install"])
        #expect(!install.background)
    }

    // MARK: Status reads that go wrong

    @Test func aStatusThatGitStopsOrThatIsTooLongIsAFailedState() async throws {
        let repo = box.repo("huge")
        let real = POSIXProcessRunner()
        func model(_ status: GitResult) async -> AppModel {
            let runner = FakeRunner { request in
                request.subcommand == "status" ? status : await real.run(request)
            }
            let model = await started(runner)
            _ = await model.add([url(repo)])
            await model.idle()
            return model
        }
        let tooLong = await model(GitResult(exit: .signal(15), ending: .tooMuchOutput))
        #expect(
            tooLong.repos.first?.state
                == .failed(Problem(action: nil, summary: Strings.Status.tooManyChanges, details: "")))
        let slow = await model(GitResult(exit: .signal(9), ending: .timedOut))
        #expect(
            slow.repos.first?.state
                == .failed(Problem(action: nil, summary: "Git took longer than 15 seconds to answer.", details: "")))
        let refused = await model(
            GitResult(
                exit: .code(128),
                stderr: Data("fatal: unable to access 'https://user:tok3n@example.com/': x\nmore\n".utf8)))
        #expect(
            refused.repos.first?.state
                == .failed(
                    Problem(
                        action: nil, summary: "fatal: unable to access 'https://***@example.com/': x",
                        details: "fatal: unable to access 'https://***@example.com/': x\nmore")))
        #expect(refused.attentionCount == 1)
    }
}

/// Lists edited by hand.
@MainActor
@Suite struct AppModelStartTests {
    private let box = GitSandbox()

    @Test func aRelativePathInTheListIsMissing() async throws {
        let repo = box.repo("real")
        box.temp.write(
            "data/repos.json",
            #"{ "version": 1, "repos": [ { "path": "real" }, { "path": "\#(repo)" }, { "path": "\#(repo)" } ] }"#)
        let model = AppModel(ports: box.ports())
        model.start()
        await model.idle()
        // Duplicates are dropped, and the relative one can be removed.
        #expect(model.repos.map(\.state.isReady) == [false, true])
        #expect(model.repos.first?.state == .missing)
        model.remove(RepoID(path: "real"))
        #expect(try ReposFile(folder: URL(fileURLWithPath: box.temp.at("data"))).load().get().map(\.path) == [repo])
    }
}

extension RepoState {
    fileprivate var isReady: Bool { if case .ready = self { true } else { false } }
}

/// What the footer and the sidebar show for folders with odd names.
@MainActor
@Suite struct AppModelNoticeTests {
    private let box = GitSandbox()

    @Test func theSameNoticeTwiceIsTwoNotices() async throws {
        let model = AppModel(ports: box.ports())
        model.start()
        let photos = URL(fileURLWithPath: box.temp.folder("Photos"))
        _ = await model.add([photos])
        let first = try #require(model.notice)
        _ = await model.add([photos])
        let second = try #require(model.notice)
        #expect(first.text == second.text && first.id != second.id)
        // A successful add leaves the last notice as it is.
        _ = await model.add([URL(fileURLWithPath: box.repo("fine"))])
        #expect(model.notice == second)
    }

    @Test func folderNamesAreShownVisible() async throws {
        let repo = box.repo("report\u{202E}fdp")
        let model = AppModel(ports: box.ports())
        model.start()
        _ = await model.add([URL(fileURLWithPath: repo), URL(fileURLWithPath: box.temp.folder("odd\u{202E}dir"))])
        #expect(model.repos.map(\.name) == ["report\\u{202E}fdp"])
        #expect(model.repos.first?.id.path == repo)  // the path itself stays as it is
        #expect(model.notice?.text == "“odd\\u{202E}dir” is not a Git repo.")
    }
}
