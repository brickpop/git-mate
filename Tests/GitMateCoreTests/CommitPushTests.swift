import Foundation
import Testing

@testable import GitMateCore

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

/// Commit a selection (§5.5) and push (§5.6), with the real git in temp repos.
@MainActor
@Suite struct CommitPushTests {
    private let box = GitSandbox()

    /// The model, started, with `repo` added and selected, and every queue done.
    private func open(_ repo: String) async throws -> (AppModel, RepoItem) {
        let model = AppModel(ports: box.ports())
        model.start()
        _ = await model.add([URL(fileURLWithPath: repo)])
        let item = try #require(model.repos.first)
        item.select()
        await model.idle()
        return (model, item)
    }

    private func status(_ item: RepoItem) -> RepoStatus? {
        if case .ready(let status) = item.state { status } else { nil }
    }

    private func lastMessage(_ repo: String) -> String {
        box.git(["log", "-1", "--format=%B"], in: repo).trimmingCharacters(in: .newlines)
    }

    private func filesIn(_ commit: String, _ repo: String) -> [String] {
        box.git(["show", "--name-only", "--no-renames", "--format=", commit], in: repo).split(separator: "\n").map(
            String.init)
    }

    // MARK: Commit

    @Test func onlyTheTickedFilesAreCommittedAndOtherStagedWorkStays() async throws {
        let repo = box.repo("work")
        box.temp.write("work/ticked.txt", "one\n")
        box.temp.write("work/unticked.txt", "two\n")
        box.temp.write("work/staged-before.txt", "three\n")
        box.git(["add", "staged-before.txt"], in: repo)
        let (model, item) = try await open(repo)

        item.toggle("unticked.txt")
        item.toggle("staged-before.txt")
        item.editMessage("Add the ticked file\n\n#123 keeps its line")
        #expect(await item.commit())
        await model.idle()

        #expect(filesIn("HEAD", repo) == ["ticked.txt"])
        #expect(lastMessage(repo) == "Add the ticked file\n\n#123 keeps its line")
        // What was staged before stays staged; the unticked file stays untracked.
        #expect(box.git(["diff", "--cached", "--name-only"], in: repo) == "staged-before.txt\n")
        #expect(status(item)?.changes.map(\.path) == ["staged-before.txt", "unticked.txt"])
        // The message is GitMate's again, for what is left, and every file is ticked again.
        #expect(item.unselected == [])
        #expect(item.draft.isDefault && item.draft.text.hasPrefix("Update "))
        #expect(model.notice?.text == "✓ Committed 1 file")
        #expect(item.problem == nil)
        // The message file is gone.
        #expect((try? FileManager.default.contentsOfDirectory(atPath: box.temp.at("cache"))) ?? [] == [])
    }

    @Test func oddNamesAreCommittedAsThemselvesNeverAsPatterns() async throws {
        let repo = box.repo("odd")
        let names = [":(glob)*", "-n", "with space.txt", "*.txt", "new\nline.txt", "[ab].md"]
        for name in names { box.temp.write("odd/\(name)", "x\n") }
        box.temp.write("odd/a.md", "not ticked\n")
        let (model, item) = try await open(repo)
        item.toggle("a.md")
        item.editMessage("Odd names")
        #expect(await item.commit())
        await model.idle()
        let committed = box.git(["show", "--name-only", "-z", "--format=", "HEAD"], in: repo)
            .split(separator: "\0").map(String.init)
        #expect(committed.sorted() == names.sorted())
        #expect(status(item)?.changes.map(\.path) == ["a.md"])
    }

    @Test func renamesAndDeletionsAreCommittedWhole() async throws {
        let repo = box.repo("moves")
        box.temp.write("moves/gone.txt", "bye\n")
        box.git(["add", "."], in: repo)
        box.git(["commit", "-q", "-m", "More"], in: repo)
        box.git(["mv", "README.md", "README.txt"], in: repo)
        try FileManager.default.removeItem(atPath: repo + "/gone.txt")
        let (model, item) = try await open(repo)
        item.editMessage("Move and delete")
        #expect(await item.commit())
        await model.idle()
        #expect(status(item)?.changes == [])
        #expect(filesIn("HEAD", repo).sorted() == ["README.md", "README.txt", "gone.txt"])
    }

    @Test func theFirstCommitOfANewRepo() async throws {
        let repo = box.repo("new", commit: false)
        box.temp.write("new/README.md", "hello\n")
        let (model, item) = try await open(repo)
        #expect(item.draft.text == "Update README.md")
        #expect(await item.commit())
        await model.idle()
        #expect(lastMessage(repo) == "Update README.md")
        #expect(status(item)?.head == .branch("main"))
    }

    @Test func aHookThatRefusesKeepsTheMessageAndSaysWhy() async throws {
        let repo = box.repo("hooked")
        box.temp.write("hooked/.git/hooks/pre-commit", "#!/bin/sh\necho 'lint: 2 problems' >&2\nexit 1\n")
        chmod(repo + "/.git/hooks/pre-commit", 0o755)
        box.temp.write("hooked/a.txt", "a\n")
        let (model, item) = try await open(repo)
        item.editMessage("My words")
        #expect(await item.commit() == false)
        await model.idle()
        #expect(item.problem == Problem(action: .commit, summary: "lint: 2 problems", details: "lint: 2 problems"))
        #expect(item.draft == Draft(text: "My words", isDefault: false))
        #expect(lastMessage(repo) == "First")
        // Accepted side effect: the add staged the selection.
        #expect(box.git(["diff", "--cached", "--name-only"], in: repo) == "a.txt\n")
        // Starting another action clears the problem.
        box.git(["config", "core.hooksPath", "/nonexistent"], in: repo)
        #expect(await item.commit())
        #expect(item.problem == nil)
    }

    @Test func hooksSeePlainPathspecsSoTheirGlobsWork() async throws {
        let repo = box.repo("guarded")
        let seen = box.temp.at("hook-env")
        // A pre-commit check that refuses any .env file, with a glob, as husky setups do.
        box.temp.write(
            "guarded/.git/hooks/pre-commit",
            """
            #!/bin/sh
            env > '\(seen)'
            if git diff --cached --name-only -- '*.env' | grep -q .; then echo 'no .env files' >&2; exit 1; fi
            """)
        chmod(repo + "/.git/hooks/pre-commit", 0o755)
        box.temp.write("guarded/prod.env", "SECRET=1\n")
        let (model, item) = try await open(repo)
        item.editMessage("Add config")
        #expect(await item.commit() == false)
        await model.idle()
        #expect(item.problem?.summary == "no .env files")
        let environment = try String(contentsOfFile: seen, encoding: .utf8)
        #expect(!environment.contains("GIT_LITERAL_PATHSPECS"))
    }

    @Test func pressingCommitTwiceCommitsOnce() async throws {
        let repo = box.repo("twice")
        box.temp.write("twice/.git/hooks/pre-commit", "#!/bin/sh\nsleep 0.3\n")
        chmod(repo + "/.git/hooks/pre-commit", 0o755)
        box.temp.write("twice/a.txt", "a\n")
        let (model, item) = try await open(repo)
        item.editMessage("Once")
        async let first = item.commit()
        try await Task.sleep(for: .milliseconds(50))
        #expect(item.availability(.commit) == .disabled(reason: "Committing…"))
        #expect(item.commandReturn == .none(reason: "Committing…"))
        let second = await item.commit()
        #expect(await first && !second)
        await model.idle()
        #expect(box.git(["rev-list", "--count", "HEAD"], in: repo) == "2\n")
    }

    @Test func anEmptySelectionStagesNothing() async throws {
        let repo = box.repo("empty")
        box.temp.write("empty/a.txt", "a\n")
        let (model, _) = try await open(repo)
        let actions = try #require(model.actions)
        let problem = await actions.commit(repo, changes: [], message: "Nothing")
        #expect(problem == Problem(action: .commit, summary: "Select a file first", details: ""))
        // `git add -A` with no pathspecs would have staged a.txt (Scan A2).
        #expect(box.git(["diff", "--cached", "--name-only"], in: repo) == "")
        #expect(box.git(["rev-list", "--count", "HEAD"], in: repo) == "1\n")
    }

    @Test func theMessageFileIsPrivate() async throws {
        let repo = box.repo("private")
        let mode = box.temp.at("mode")
        // The commit-msg hook gets the message file's copy; the original's mode is what matters.
        box.temp.write(
            "private/.git/hooks/pre-commit",
            "#!/bin/sh\nfor f in '\(box.temp.at("cache"))'/*; do stat -c %a \"$f\" > '\(mode)' 2>/dev/null || stat -f %Lp \"$f\" > '\(mode)'; done\n"
        )
        chmod(repo + "/.git/hooks/pre-commit", 0o755)
        box.temp.write("private/a.txt", "a\n")
        let (model, item) = try await open(repo)
        item.editMessage("Private")
        #expect(await item.commit())
        await model.idle()
        #expect(try String(contentsOfFile: mode, encoding: .utf8) == "600\n")
    }

    // MARK: The message and the selection (§3.3, §5.10)

    @Test func theDefaultMessageRanksByRealSizesAndFollowsTheTicks() async throws {
        let repo = box.repo("sizes")
        box.temp.write("sizes/small.txt", "1\n")
        box.temp.write("sizes/big.txt", "1\n")
        box.git(["add", "."], in: repo)
        box.git(["commit", "-q", "-m", "Files"], in: repo)
        box.temp.write("sizes/small.txt", "1\n2\n")  // 1 line added
        box.temp.write("sizes/big.txt", (1...30).map(String.init).joined(separator: "\n") + "\n")
        box.temp.write("sizes/new.txt", (1...10).map(String.init).joined(separator: "\n") + "\n")
        try Data([0, 1, 2]).write(to: URL(fileURLWithPath: repo + "/image.bin"))
        let (_, item) = try await open(repo)
        #expect(item.draft == Draft(text: "Update big.txt, new.txt and 2 more", isDefault: true))

        item.toggle("big.txt")
        #expect(item.draft.text == "Update new.txt, small.txt and 1 more")
        item.toggle("new.txt")
        item.toggle("image.bin")
        #expect(item.draft.text == "Update small.txt")
        item.selectAll(false)
        #expect(item.draft.text == "")
        #expect(item.availability(.commit) == .disabled(reason: "Select a file first"))
        item.selectAll(true)
        #expect(item.draft.text == "Update big.txt, new.txt and 2 more")
    }

    @Test func theSizesFollowEachRefresh() async throws {
        let repo = box.repo("later")
        box.temp.write("later/a.txt", "1\n")
        let (model, item) = try await open(repo)
        #expect(item.draft.text == "Update a.txt")
        // A larger file that appears later is ranked by its size as soon as the repo is read again.
        box.temp.write("later/b.txt", String(repeating: "1\n", count: 20))
        model.windowBecameKey()
        await model.idle()
        #expect(item.draft.text == "Update b.txt and a.txt")
    }

    @Test func onlyTheFirstUntrackedFilesHaveTheirLinesCounted() async throws {
        let repo = box.repo("many")
        for index in 0..<ChangeSizes.untrackedLimit {
            box.temp.write(String(format: "many/a%03d.txt", index), "1\n")
        }
        // Past the limit by path: its 50 lines aren't counted, so it ranks as 0 lines.
        box.temp.write("many/z.txt", String(repeating: "1\n", count: 50))
        let (_, item) = try await open(repo)
        #expect(item.draft.text == "Update a000.txt, a001.txt and 199 more")
    }

    @Test func theUsersMessageIsNeverRewrittenEvenEmpty() async throws {
        let repo = box.repo("words")
        box.temp.write("words/a.txt", "a\n")
        box.temp.write("words/b.txt", "b\n")
        let (model, item) = try await open(repo)
        item.editMessage("")
        item.toggle("a.txt")
        #expect(item.draft == Draft(text: "", isDefault: false))
        #expect(item.commandReturn == .none(reason: "Write a message first"))
        model.windowBecameKey()
        await model.idle()
        #expect(item.draft == Draft(text: "", isDefault: false))
    }

    @Test func secretLookingFilesStartUnticked() async throws {
        let repo = box.repo("keys")
        box.temp.write("keys/.env", "TOKEN=1\n")
        box.temp.write("keys/app.swift", "x\n")
        let (model, item) = try await open(repo)
        #expect(item.unselected == [".env"])
        #expect(item.selectedChanges.map(\.path) == ["app.swift"])
        item.editMessage("App")
        #expect(await item.commit())
        await model.idle()
        #expect(filesIn("HEAD", repo) == ["app.swift"])
        // Still there and still unticked.
        #expect(item.unselected == [".env"])
        #expect(item.commandReturn == .none(reason: "Select a file first"))
    }

    // MARK: Push

    /// A repo cloned from a bare remote, with one commit not pushed yet.
    private func clone() throws -> (remote: String, repo: String) {
        let remote = box.temp.at("remote.git")
        let seed = box.repo("seed")
        box.git(["init", "-q", "--bare", "-b", "main", remote], in: box.temp.path)
        box.git(["push", "-q", remote, "main"], in: seed)
        let repo = box.temp.at("clone")
        box.git(["clone", "-q", remote, repo], in: box.temp.path)
        box.git(["commit", "-q", "--allow-empty", "-m", "Local"], in: repo)
        return (remote, repo)
    }

    @Test func pushSendsTheCommitsAndSaysSo() async throws {
        let (remote, repo) = try clone()
        let (model, item) = try await open(repo)
        #expect(item.commandReturn == .push)
        item.push()
        await model.idle()
        #expect(item.problem == nil)
        #expect(box.git(["log", "-1", "--format=%s", "main"], in: remote) == "Local\n")
        #expect(status(item)?.upstream == Upstream(name: "origin/main", ahead: 0, behind: 0, gone: false))
        #expect(model.notice?.text == "✓ Pushed 1 commit to origin/main")
    }

    @Test func aBranchWithNoUpstreamIsPublishedToOriginWhateverPushDefaultSays() async throws {
        let (remote, repo) = try clone()
        // The user's own setting (in the repo's config it would need approval first, §4.4).
        box.git(["config", "--global", "push.default", "nothing"], in: repo)
        box.git(["switch", "-q", "-c", "feature"], in: repo)
        let (model, item) = try await open(repo)
        #expect(status(item)?.upstream == nil)
        item.push()
        await model.idle()
        #expect(item.problem == nil)
        #expect(box.git(["branch", "--list", "feature"], in: remote).contains("feature"))
        #expect(status(item)?.upstream?.name == "origin/feature")
        #expect(model.notice?.text == "✓ Published feature to origin")
    }

    @Test func publishingRunsWithEndOfOptionsAsTheUser() async throws {
        let (_, repo) = try clone()
        box.git(["switch", "-q", "-c", "feature"], in: repo)
        let runner = RecordingRunner()
        let model = AppModel(ports: box.ports(runner: runner))
        model.start()
        _ = await model.add([URL(fileURLWithPath: repo)])
        await model.idle()
        try #require(model.repos.first).push()
        await model.idle()
        let push = try #require(runner.requests.first { $0.subcommand == "push" })
        #expect(push.arguments == ["push", "-u", "--end-of-options", "origin", "HEAD"])
        // A user action: the repo's own hooks and config apply, and it may take locks.
        #expect(!push.background && push.environment["GIT_OPTIONAL_LOCKS"] == nil)
        // It may ask for credentials, as in a terminal: none of the background's refusals (§4.2).
        #expect(push.environment["GCM_INTERACTIVE"] == nil && push.environment["SSH_ASKPASS_REQUIRE"] == nil)
        #expect(!push.arguments.contains("core.askPass=") && !push.arguments.contains("credential.interactive=false"))
    }

    @Test func withoutOriginNothingRuns() async throws {
        let repo = box.repo("lonely")
        box.git(["remote", "add", "upstream", box.temp.at("nowhere.git")], in: repo)
        let runner = RecordingRunner()
        let model = AppModel(ports: box.ports(runner: runner))
        model.start()
        _ = await model.add([URL(fileURLWithPath: repo)])
        await model.idle()
        let item = try #require(model.repos.first)
        item.push()
        await model.idle()
        #expect(
            item.problem
                == Problem(
                    action: .push, summary: "This repo has no remote named origin.", details: "", offersTerminal: true))
        #expect(!runner.requests.contains { $0.subcommand == "push" })
    }

    @Test func aRejectedPushFetchesAtOnceSoTheRepoShowsDiverged() async throws {
        let (remote, repo) = try clone()
        let (model, item) = try await open(repo)
        // Someone else pushed since GitMate last fetched.
        let other = box.temp.at("other")
        box.git(["clone", "-q", remote, other], in: box.temp.path)
        box.git(["commit", "-q", "--allow-empty", "-m", "Theirs"], in: other)
        box.git(["push", "-q"], in: other)
        #expect(status(item)?.upstream?.behind == 0)
        item.push()
        await model.idle()
        #expect(item.problem?.action == .push)
        #expect(item.problem?.details.contains("rejected") == true)
        #expect(status(item)?.upstream == Upstream(name: "origin/main", ahead: 1, behind: 1, gone: false))
        #expect(item.availability(.merge) == .enabled)
    }

    @Test func aTokenInTheRemoteURLNeverShows() async throws {
        let repo = box.repo("secret-remote")
        box.git(["remote", "add", "origin", "https://user:s3cr3t@127.0.0.1:9/repo.git"], in: repo)
        let (model, item) = try await open(repo)
        item.push()
        await model.idle()
        let problem = try #require(item.problem)
        #expect(!problem.summary.contains("s3cr3t") && !problem.details.contains("s3cr3t"))
    }
}
