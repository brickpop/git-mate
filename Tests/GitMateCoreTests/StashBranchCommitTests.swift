import Foundation
import Testing

@testable import GitMateCore

/// Stash and pop (§5.8), branches (§5.7) and recent commits (§5.9), with the real git.
@MainActor
@Suite struct StashBranchCommitTests {
    private let box = GitSandbox()
    private let runner = RecordingRunner()

    /// The model with `repo` added and selected, and every queue done.
    private func open(_ repo: String) async throws -> (AppModel, RepoItem) {
        let model = AppModel(ports: box.ports(runner: runner))
        model.start()
        let id = try #require(await model.add([URL(fileURLWithPath: repo)]).first)
        let item = try #require(model.repos.first { $0.id == id })
        item.select()
        await model.idle()
        return (model, item)
    }

    private func status(_ item: RepoItem) -> RepoStatus? {
        if case .ready(let status) = item.state { status } else { nil }
    }

    // MARK: Stash and pop (§5.8)

    @Test func stashPutsEveryChangeAwayAndPopBringsItBack() async throws {
        let repo = box.repo("work")
        box.temp.write("work/README.md", "changed\n")
        box.temp.write("work/new.txt", "new\n")
        let (model, item) = try await open(repo)
        #expect(item.availability(.stash) == .enabled && item.availability(.pop) == .hidden)

        item.stash()
        await model.idle()
        #expect(item.problem == nil)
        #expect(status(item)?.changes == [] && status(item)?.stashCount == 1)
        #expect(item.availability(.stash) == .hidden && item.availability(.pop) == .enabled)

        item.pop()
        await model.idle()
        #expect(item.problem == nil)
        #expect(
            status(item)?.changes == [
                Change(path: "README.md", kind: .modified), Change(path: "new.txt", kind: .untracked),
            ])
        #expect(status(item)?.stashCount == 0)
    }

    @Test func aPopThatConflictsKeepsTheStashAndBlocksTheRepo() async throws {
        let repo = box.repo("clash")
        box.temp.write("clash/README.md", "stashed\n")
        let (model, item) = try await open(repo)
        item.stash()
        await model.idle()
        box.commit("README.md", "committed\n", in: repo)
        model.windowBecameKey()
        await model.idle()

        item.pop()
        await model.idle()
        #expect(
            item.problem
                == Problem(
                    action: .pop, summary: "Popping the stash caused conflicts in 1 file. The stash was kept.",
                    details: try #require(item.problem?.details), offersTerminal: true))
        #expect(item.problem?.details.contains("CONFLICT") == true)
        #expect(status(item)?.stashCount == 1)
        #expect(status(item)?.changes == [Change(path: "README.md", kind: .conflicted)])
        #expect(item.warning == "Some files have conflicts.")
        #expect(item.availability(.commit) == .hidden && item.availability(.pop) == .hidden)
        #expect(item.availability(.fetch) == .enabled)
    }

    // MARK: Branches (§5.7)

    @Test func branchesAreTheLocalOnesByTheirFullName() async throws {
        let repo = box.repo("names")
        box.git(["branch", "feature/sidebar"], in: repo)
        box.git(["branch", "release"], in: repo)
        box.git(["tag", "release"], in: repo)  // `refname:short` would say "heads/release"
        // A name that isn't UTF-8 can't be passed back as an argument: it is left out.
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "git update-ref \"refs/heads/caf$(printf '\\351')\" HEAD"]
        shell.currentDirectoryURL = URL(fileURLWithPath: repo)
        shell.environment = TestGit.environment(home: box.home)
        try shell.run()
        shell.waitUntilExit()

        let (model, item) = try await open(repo)
        item.loadBranches()
        await model.idle()
        #expect(item.branches == ["feature/sidebar", "main", "release"])
    }

    @Test func switchingCarriesChangesAcrossAndOnlyToAListedBranch() async throws {
        let repo = box.repo("switch")
        box.git(["branch", "feature"], in: repo)
        box.temp.write("switch/new.txt", "new\n")
        let (model, item) = try await open(repo)

        item.switchTo(branch: "feature")  // not loaded yet: nothing runs
        await model.idle()
        #expect(!runner.requests.contains { $0.subcommand == "switch" })

        item.loadBranches()
        await model.idle()
        item.switchTo(branch: "feature")
        await model.idle()
        #expect(item.problem == nil)
        #expect(status(item)?.head == .branch("feature"))
        #expect(status(item)?.changes == [Change(path: "new.txt", kind: .untracked)])
        let request = try #require(runner.requests.last { $0.subcommand == "switch" })
        #expect(request.arguments == ["switch", "--end-of-options", "feature"] && !request.background)
    }

    @Test func aSwitchThatWouldLoseChangesIsRefused() async throws {
        let repo = box.repo("refused")
        box.git(["switch", "-q", "-c", "other"], in: repo)
        box.commit("README.md", "other\n", in: repo)
        box.git(["switch", "-q", "main"], in: repo)
        box.temp.write("refused/README.md", "mine\n")
        let (model, item) = try await open(repo)
        item.loadBranches()
        await model.idle()
        item.switchTo(branch: "other")
        await model.idle()
        #expect(item.problem?.action == .switchBranch)
        #expect(item.problem?.details.contains("README.md") == true)
        #expect(status(item)?.head == .branch("main"))
        #expect(try String(contentsOfFile: repo + "/README.md", encoding: .utf8) == "mine\n")
    }

    // MARK: Recent commits (§5.9)

    @Test func recentCommitsMarkWhatIsntPushedYet() async throws {
        let (_, repo) = box.cloned("clone")
        box.commit("a.txt", "a\n", in: repo)
        box.commit("b.txt", "b\n", in: repo)
        let (model, item) = try await open(repo)
        #expect(item.commits?.map(\.subject) == ["Change b.txt", "Change a.txt", "First"])
        #expect(item.commits?.map(\.isPushed) == [false, false, true])
        #expect(item.commits?.first?.author == "Test")
        #expect(
            item.commits?.first?.shortHash == String(box.git(["rev-parse", "--short", "HEAD"], in: repo).dropLast()))
        // The full hash, for Copy Hash: each commit's own, as git has it.
        #expect(
            item.commits?.map(\.hash)
                == box.git(["log", "--format=%H"], in: repo).split(separator: "\n").map(String.init))

        item.push()
        await model.idle()
        #expect(item.commits?.map(\.isPushed) == [true, true, true])

        // An action that adds a commit shows it at once.
        box.temp.write("clone/c.txt", "c\n")
        model.windowBecameKey()
        await model.idle()
        item.editMessage("Add c")
        #expect(await item.commit())
        await model.idle()
        #expect(item.commits?.first?.subject == "Add c" && item.commits?.first?.isPushed == false)
    }

    @Test func withNoUpstreamOnlyCommitsOnNoRemoteAreUnpushed() async throws {
        let (_, repo) = box.cloned("clone")
        box.commit("a.txt", "a\n", in: repo)
        box.git(["push", "-q"], in: repo)

        // A new local branch: only its own commits are unpushed.
        box.git(["switch", "-q", "-c", "feature"], in: repo)
        box.commit("b.txt", "b\n", in: repo)
        let (model, item) = try await open(repo)
        #expect(status(item)?.upstream == nil)
        #expect(item.commits?.map(\.isPushed) == [false, true, true])

        // A detached HEAD on a pushed commit: nothing to push.
        box.git(["switch", "-q", "--detach", "main"], in: repo)
        model.windowBecameKey()
        await model.idle()
        #expect(
            status(item)?.head
                == .detached(oid: box.git(["rev-parse", "HEAD"], in: repo).trimmingCharacters(in: .newlines)))
        #expect(item.commits?.map(\.isPushed) == [true, true])
        let check = try #require(runner.requests.last { $0.subcommand == "rev-list" })
        #expect(Array(check.arguments.suffix(6)) == ["rev-list", "-n", "10", "HEAD", "--not", "--remotes"])
    }

    @Test func withNoRemoteEveryCommitIsUnpushedAndAnUnbornBranchHasNone() async throws {
        let repo = box.repo("local")
        let (_, item) = try await open(repo)
        #expect(item.commits?.map(\.isPushed) == [false])

        let unbornRepo = box.repo("empty", commit: false)
        let (_, unborn) = try await open(unbornRepo)
        #expect(unborn.commits == [])
        #expect(!runner.requests.contains { $0.subcommand == "log" && $0.directory == unbornRepo })
    }

    @Test func commitTextIsShownVisibleAndOnlyTenAreRead() async throws {
        let repo = box.repo("many")
        for index in 1...11 { box.git(["commit", "-q", "--allow-empty", "-m", "Commit \(index)"], in: repo) }
        box.git(["commit", "-q", "--allow-empty", "-m", "Odd \u{202E}txt.exe"], in: repo)
        let (_, item) = try await open(repo)
        #expect(item.commits?.count == 10)
        #expect(item.commits?.first?.subject == "Odd \\u{202E}txt.exe")
        let log = try #require(runner.requests.first { $0.subcommand == "log" })
        #expect(log.background && log.arguments.contains("--no-show-signature"))
    }

    @Test func logOutputThatIsntFiveFieldsPerCommitIsRefused() {
        let good = "abc123\0abc\0Ada\0100\0Hi\0\n"
        #expect(CommitLog.parse(Data(good.utf8)) { _ in true }?.map(\.subject) == ["Hi"])
        // The hash is read without the newline that starts each record after the first.
        let two = good + "def456\0def\0Bo\0200\0Yo\0\n"
        #expect(CommitLog.parse(Data(two.utf8)) { _ in true }?.map(\.hash) == ["abc123", "def456"])
        #expect(CommitLog.parse(Data()) { _ in true } == [])
        for bad in ["abc123\0abc\0Ada\0100\0", "gpg: Signature\0abc\0Ada\0100\0Hi\0", "abc\0abc\0Ada\0soon\0Hi\0"] {
            #expect(CommitLog.parse(Data(bad.utf8)) { _ in true } == nil, "\(bad)")
        }
    }
}
