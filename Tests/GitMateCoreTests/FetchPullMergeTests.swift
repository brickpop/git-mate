import Foundation
import Testing

@testable import GitMateCore

/// Smart fetch (§5.2), pull (§5.3) and merge (§5.4), with the real git and a bare remote.
@MainActor
@Suite struct FetchPullMergeTests {
    private let box = GitSandbox()
    private let clock = ManualClock()
    private let scheduler: ManualScheduler
    private let runner = RecordingRunner()

    init() {
        scheduler = ManualScheduler(clock: clock)
    }

    /// The model started on `repo`, which the user fetched once before (§5.2), so the start
    /// fetches it; every queue done.
    private func open(_ repo: String, offline: Bool = false) async throws -> (AppModel, RepoItem) {
        box.listFetched([repo])
        let model = AppModel(ports: box.ports(runner: runner, clock: clock, scheduler: scheduler))
        if offline { model.networkChanged(online: false) }
        model.start()
        await model.idle()
        return (model, try #require(model.repos.first))
    }

    private func status(_ item: RepoItem) -> RepoStatus? {
        if case .ready(let status) = item.state { status } else { nil }
    }

    private var fetches: [GitRequest] { runner.requests.filter { $0.subcommand == "fetch" } }

    /// Moves the time on by whole 5-minute rounds, letting each one finish.
    private func rounds(_ count: Int, _ model: AppModel) async {
        for _ in 0..<count {
            scheduler.advance(by: AppModel.fetchInterval)
            await model.idle()
        }
    }

    // MARK: Smart fetch (§5.2)

    @Test func anAutomaticFetchOnlyMovesRemoteTrackingRefs() async throws {
        let (upstream, repo) = box.cloned("clone")
        box.commit("new.txt", "new\n", in: upstream, push: true)
        box.git(["tag", "v1"], in: upstream)
        box.git(["push", "-q", "origin", "v1"], in: upstream)
        // A tag only here, and the user's global config prunes tags on fetch (Scan B1).
        box.git(["tag", "mine"], in: repo)
        box.git(["config", "--global", "fetch.prune", "true"], in: repo)
        box.git(["config", "--global", "fetch.pruneTags", "true"], in: repo)
        let head = box.git(["rev-parse", "HEAD"], in: repo)

        let (_, item) = try await open(repo)
        #expect(status(item)?.upstream?.behind == 1)
        #expect(item.lastFetch == clock.now)
        #expect(item.problem == nil && item.activity == nil)
        // Nothing local moved, and nothing beyond remote-tracking refs was written (§4.4).
        #expect(box.git(["rev-parse", "HEAD"], in: repo) == head)
        #expect(!FileManager.default.fileExists(atPath: repo + "/.git/FETCH_HEAD"))
        #expect(box.git(["tag"], in: repo) == "mine\n")

        let fetch = try #require(fetches.first)
        #expect(fetch.background && fetch.environment["GIT_OPTIONAL_LOCKS"] == "0")
        // No credential window: it fails instead, like any failed fetch (lead, §4.2).
        #expect(fetch.environment["GCM_INTERACTIVE"] == "never" && fetch.environment["SSH_ASKPASS_REQUIRE"] == "never")
        #expect(fetch.environment["SSH_ASKPASS"] == "")
        #expect(
            Array(fetch.arguments.prefix(8)) == [
                "-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false", "-c", "core.askPass=", "-c",
                "credential.interactive=false",
            ])
        #expect(
            Array(fetch.arguments.dropFirst(8)) == [
                "fetch", "--quiet", "--no-auto-maintenance", "--no-tags", "--no-prune", "--no-prune-tags",
                "--no-recurse-submodules",
                "--no-write-fetch-head",
            ])
    }

    @Test func anAutomaticFetchNeverAsksForCredentialsAndCommandRDoes() async throws {
        // A remote that asks for credentials: its helper asks git for them, as https does, and
        // the user's global askPass script would show a window. It leaves a mark instead.
        let marker = box.temp.at("asked")
        box.temp.write("askpass.sh", "#!/bin/sh\ntouch '\(marker)'\necho secret\n")
        chmod(box.temp.at("askpass.sh"), 0o755)
        box.git(["config", "--global", "core.askPass", box.temp.at("askpass.sh")], in: box.temp.path)
        box.temp.write(
            "bin/git-remote-asks",
            "#!/bin/sh\nprintf 'protocol=https\\nhost=example.invalid\\n\\n' | git credential fill >/dev/null\nexit 1\n"
        )
        chmod(box.temp.at("bin/git-remote-asks"), 0o755)
        let repo = box.repo("asks")
        box.git(["remote", "add", "origin", "asks::server"], in: repo)
        box.listFetched([repo])

        var environment = TestGit.environment(home: box.home)
        environment["PATH"] = box.temp.at("bin") + ":/usr/bin:/bin"
        let model = AppModel(
            ports: AppModel.Ports(
                runner: runner, dataFolder: URL(fileURLWithPath: box.temp.at("data")),
                cacheFolder: URL(fileURLWithPath: box.temp.at("cache")), environment: environment, home: box.home,
                loginShell: "/bin/false", clock: clock, scheduler: scheduler))
        model.start()
        await model.idle()
        let item = try #require(model.repos.first)
        #expect(fetches.map(\.background) == [true])
        #expect(item.problem?.action == .fetch)  // a normal failed fetch, paused
        #expect(!FileManager.default.fileExists(atPath: marker))

        item.fetch()
        await model.idle()
        #expect(fetches.map(\.background) == [true, false])
        #expect(FileManager.default.fileExists(atPath: marker))
    }

    @Test func aRepoHasOneAutomaticFetchAtATime() async throws {
        // Each automatic fetch takes a moment; focus and a round come while it runs (Revy 1).
        let fixture = Fixture.runner()
        let runner = FakeRunner { request in
            if request.subcommand == "fetch" {
                try? await Task.sleep(for: .milliseconds(300))
                return GitResult(exit: .code(0))
            }
            return await fixture.run(request)
        }
        let base = Fixture.ports([.clean])
        let model = AppModel(
            ports: AppModel.Ports(
                runner: runner, dataFolder: base.dataFolder, cacheFolder: base.cacheFolder,
                environment: base.environment, home: base.home, loginShell: base.loginShell, clock: clock,
                scheduler: scheduler))
        model.start()
        let item = try #require(model.repos.first)
        for _ in 0..<100 where item.activity == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(item.activity == .fetch)
        model.windowBecameKey()
        scheduler.advance(by: AppModel.fetchInterval)
        model.networkChanged(online: true)
        await model.idle()
        #expect(runner.requests.filter { $0.subcommand == "fetch" }.count == 1)
    }

    // MARK: Only repos the user fetched (§5.2, Scan B2)

    @Test func anAddedReposRemoteIsNeverContactedUntilTheUserFetches() async throws {
        let (upstream, repo) = box.cloned("planted")
        box.commit("new.txt", "new\n", in: upstream, push: true)
        let model = AppModel(ports: box.ports(runner: runner, clock: clock, scheduler: scheduler))
        model.start()
        _ = await model.add([URL(fileURLWithPath: repo)])
        await model.idle()
        let item = try #require(model.repos.first)
        #expect(!item.fetchedByUser)

        // Focus after a minute, rounds, and the network coming back: nothing reaches the remote.
        clock.advance(by: 61)
        model.windowBecameKey()
        await rounds(2, model)
        model.networkChanged(online: false)
        model.networkChanged(online: true)
        await model.idle()
        #expect(fetches.isEmpty)
        #expect(status(item)?.upstream?.behind == 0)

        // ⌘R: the user's fetch, then automatic ones.
        item.fetch()
        await model.idle()
        #expect(item.fetchedByUser)
        #expect(status(item)?.upstream?.behind == 1)
        await rounds(1, model)
        #expect(fetches.map(\.background) == [false, true])

        // Saved: the next launch fetches it by itself.
        let json = try String(contentsOfFile: box.temp.at("data/repos.json"), encoding: .utf8)
        #expect(json.contains("\"fetchedByUser\" : true"))
        let next = AppModel(ports: box.ports(runner: runner, clock: clock, scheduler: scheduler))
        next.start()
        await next.idle()
        #expect(next.repos.first?.fetchedByUser == true)
        #expect(fetches.map(\.background) == [false, true, true])
    }

    @Test func pullAndPushCountAsTheUsersOwnFetch() async throws {
        let (upstream, rejected) = box.cloned("rejected")
        box.git(["clone", "-q", box.temp.at("remote.git"), "pulls"], in: box.temp.path)
        box.commit("new.txt", "new\n", in: upstream, push: true)
        box.git(["clone", "-q", box.temp.at("remote.git"), "pushes"], in: box.temp.path)
        let pulls = box.temp.at("pulls")
        let pushes = box.temp.at("pushes")
        box.git(["fetch", "-q"], in: pulls)  // in the terminal: GitMate sees it behind
        box.commit("mine.txt", "mine\n", in: rejected)
        box.commit("mine.txt", "mine\n", in: pushes)

        let model = AppModel(ports: box.ports(runner: runner, clock: clock, scheduler: scheduler))
        model.start()
        _ = await model.add([rejected, pulls, pushes].map { URL(fileURLWithPath: $0) })
        await model.idle()
        let items = model.repos
        #expect(items.count == 3 && items.allSatisfy { !$0.fetchedByUser })

        items[0].push()  // rejected; the fetch that follows is the user's too
        items[1].pull()
        items[2].push()
        await model.idle()
        #expect(items[0].problem?.action == .push && items[1].problem == nil && items[2].problem == nil)
        #expect(items.map(\.fetchedByUser) == [true, true, true])
    }

    @Test func aRelocatedRepoStartsNotFetched() async throws {
        let (upstream, repo) = box.cloned("clone")
        let (model, item) = try await open(repo)
        #expect(fetches.count == 1 && item.fetchedByUser)
        try FileManager.default.moveItem(atPath: repo, toPath: box.temp.at("moved"))
        model.windowBecameKey()
        await model.idle()
        #expect(item.state == .missing)

        box.commit("new.txt", "new\n", in: upstream, push: true)
        let moved = try #require(await model.relocate(item.id, to: URL(fileURLWithPath: box.temp.at("moved"))))
        await rounds(1, model)
        let relocated = try #require(model.repos.first { $0.id == moved })
        #expect(!relocated.fetchedByUser)
        #expect(fetches.count == 1)
    }

    @Test func focusFetchesOnlyAfterAMinuteAndARoundRunsEveryFiveMinutes() async throws {
        let (_, repo) = box.cloned("clone")
        let (model, _) = try await open(repo)
        #expect(fetches.count == 1)

        clock.advance(by: 30)
        model.windowBecameKey()
        await model.idle()
        #expect(fetches.count == 1)

        clock.advance(by: 31)
        model.windowBecameKey()
        await model.idle()
        #expect(fetches.count == 2)

        await rounds(1, model)
        #expect(fetches.count == 3)
    }

    @Test func aFailedAutomaticFetchPausesThatRepoForThirtyMinutes() async throws {
        let (_, repo) = box.cloned("clone")
        box.git(["remote", "set-url", "origin", box.temp.at("gone.git")], in: repo)
        let (model, item) = try await open(repo)
        #expect(fetches.count == 1)
        #expect(item.problem?.action == .fetch)
        #expect(item.needsAttention)

        await rounds(5, model)  // 25 minutes
        #expect(fetches.count == 1)
        await rounds(1, model)  // 30 minutes
        #expect(fetches.count == 2)
    }

    @Test func aManualFetchEndsThePause() async throws {
        let (_, repo) = box.cloned("clone")
        box.git(["remote", "set-url", "origin", box.temp.at("gone.git")], in: repo)
        let (model, item) = try await open(repo)
        item.fetch()
        await model.idle()
        // ⌘R runs as the user, with the repo's full config (§4.4), and may ask for credentials.
        #expect(fetches.count == 2 && fetches.last?.background == false)
        #expect(fetches.last?.environment["GCM_INTERACTIVE"] == nil)
        #expect(fetches.last?.arguments.first == "fetch")
        #expect(item.problem?.action == .fetch)

        await rounds(1, model)
        #expect(fetches.count == 3 && fetches.last?.background == true)
    }

    @Test func offlineNothingIsFetchedByItselfAndNoFetchProblemShows() async throws {
        let (_, repo) = box.cloned("clone")
        box.git(["remote", "set-url", "origin", box.temp.at("gone.git")], in: repo)
        let (model, item) = try await open(repo, offline: true)
        #expect(model.isOffline)
        await rounds(1, model)
        #expect(fetches.isEmpty)

        item.fetch()
        await model.idle()
        #expect(fetches.count == 1)
        #expect(item.problem == nil && !item.needsAttention)

        model.networkChanged(online: true)
        await model.idle()
        #expect(fetches.count == 2)
        #expect(item.problem?.action == .fetch)
        model.networkChanged(online: false)
        #expect(item.problem == nil)
    }

    @Test func aRepoThatNeedsApprovalIsNeverFetched() async throws {
        let (_, repo) = box.cloned("clone")
        box.git(["config", "core.sshCommand", "touch \(box.temp.at("ran")); ssh"], in: repo)
        let (model, item) = try await open(repo)
        await rounds(1, model)
        #expect(item.state == .needsApproval(["core.sshcommand=touch \(box.temp.at("ran")); ssh"]))
        #expect(fetches.isEmpty)
        #expect(item.availability(.fetch) == .hidden)
    }

    @Test func aUserActionCancelsARunningAutomaticFetch() async throws {
        // The fixture's background fetch never ends; the user's own fetch answers at once.
        let fixture = Fixture.runner()
        let runner = FakeRunner { request in
            if request.subcommand == "fetch" && !request.background { return GitResult(exit: .code(0)) }
            return await fixture.run(request)
        }
        let base = Fixture.ports([.fetching])
        let model = AppModel(
            ports: AppModel.Ports(
                runner: runner, dataFolder: base.dataFolder, cacheFolder: base.cacheFolder,
                environment: base.environment, home: base.home, loginShell: base.loginShell, clock: clock,
                scheduler: scheduler))
        model.start()
        let item = try #require(model.repos.first)
        for _ in 0..<100 where item.activity == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(item.activity == .fetch)

        item.fetch()
        await model.idle()
        #expect(runner.requests.filter { $0.subcommand == "fetch" }.map(\.background) == [true, false])
        // The cancelled fetch is no failure: no problem, and the next round tries again.
        #expect(item.problem == nil && item.activity == nil && item.lastFetch == clock.now)
    }

    @Test func aFetchDoesntHideAMutatingAction() async throws {
        let (_, repo) = box.cloned("clone")
        box.temp.write("clone/.git/hooks/pre-commit", "#!/bin/sh\nsleep 0.3\n")
        chmod(repo + "/.git/hooks/pre-commit", 0o755)
        box.temp.write("clone/a.txt", "a\n")
        let (model, item) = try await open(repo)
        item.editMessage("Add a")
        async let committed = item.commit()
        try await Task.sleep(for: .milliseconds(50))
        item.fetch()
        #expect(item.activity == .commit)
        #expect(item.availability(.commit) == .disabled(reason: "Committing…"))
        #expect(await committed)
        await model.idle()
        #expect(item.activity == nil && item.lastFetch == clock.now)
    }

    // MARK: Pull (§5.3)

    @Test func pullFastForwards() async throws {
        let (upstream, repo) = box.cloned("clone")
        box.commit("new.txt", "new\n", in: upstream, push: true)
        let (model, item) = try await open(repo)
        #expect(item.availability(.pull) == .enabled)
        item.pull()
        await model.idle()
        #expect(item.problem == nil)
        #expect(status(item)?.upstream?.behind == 0 && status(item)?.upstream?.ahead == 0)
        #expect(box.git(["rev-parse", "HEAD"], in: repo) == box.git(["rev-parse", "HEAD"], in: upstream))
        // Two steps, never `git pull`, as the user: credentials may be asked for (§4.2).
        let commands = runner.requests.filter { !$0.background }
        #expect(
            commands.map(\.arguments) == [
                ["fetch", "--quiet", "--no-auto-maintenance"], ["merge", "--ff-only", "@{upstream}"],
            ])
        for command in commands {
            #expect(command.environment["GCM_INTERACTIVE"] == nil && command.environment["SSH_ASKPASS_REQUIRE"] == nil)
            #expect(command.environment["SSH_ASKPASS"] == nil)
        }
    }

    @Test func aPullThatWouldOverwriteLocalChangesChangesNothing() async throws {
        let (upstream, repo) = box.cloned("clone")
        box.commit("README.md", "theirs\n", in: upstream, push: true)
        box.temp.write("clone/README.md", "mine\n")
        let head = box.git(["rev-parse", "HEAD"], in: repo)
        let (model, item) = try await open(repo)
        item.pull()
        await model.idle()
        #expect(item.problem?.action == .pull)
        #expect(item.problem?.summary.contains("README.md") == false)  // git's first line
        #expect(item.problem?.details.contains("README.md") == true)
        #expect(box.git(["rev-parse", "HEAD"], in: repo) == head)
        #expect(try String(contentsOfFile: repo + "/README.md", encoding: .utf8) == "mine\n")
    }

    // MARK: Merge (§5.4)

    @Test func mergeJoinsDivergedBranches() async throws {
        let (upstream, repo) = box.cloned("clone")
        box.commit("theirs.txt", "theirs\n", in: upstream, push: true)
        box.commit("mine.txt", "mine\n", in: repo)
        let (model, item) = try await open(repo)
        #expect(item.availability(.merge) == .enabled)
        item.merge()
        await model.idle()
        #expect(item.problem == nil)
        #expect(status(item)?.upstream?.ahead == 2 && status(item)?.upstream?.behind == 0)
        #expect(item.availability(.push) == .enabled)
    }

    @Test func aMergeRefusedByAHookIsAbortedAndShowsTheHook() async throws {
        let (upstream, repo) = box.cloned("clone")
        box.commit("theirs.txt", "theirs\n", in: upstream, push: true)
        box.commit("mine.txt", "mine\n", in: repo)
        box.temp.write("clone/.git/hooks/pre-merge-commit", "#!/bin/sh\necho 'No merge commits here.' >&2\nexit 1\n")
        chmod(repo + "/.git/hooks/pre-merge-commit", 0o755)
        let head = box.git(["rev-parse", "HEAD"], in: repo)
        let (model, item) = try await open(repo)
        item.merge()
        await model.idle()
        // Git's own output, and the merge isn't left in progress (Scan B3).
        #expect(item.problem?.action == .merge && item.problem?.offersTerminal == false)
        #expect(item.problem?.details.contains("No merge commits here.") == true)
        #expect(!FileManager.default.fileExists(atPath: repo + "/.git/MERGE_HEAD"))
        #expect(box.git(["rev-parse", "HEAD"], in: repo) == head)
        #expect(status(item)?.operation == nil && status(item)?.changes == [])
    }

    @Test func aMergeWithConflictsIsAbortedAndSaysSo() async throws {
        let (upstream, repo) = box.cloned("clone")
        box.commit("README.md", "theirs\n", in: upstream, push: true)
        box.commit("README.md", "mine\n", in: repo)
        let head = box.git(["rev-parse", "HEAD"], in: repo)
        let (model, item) = try await open(repo)
        item.merge()
        await model.idle()
        #expect(
            item.problem?.summary == "Merging origin/main would cause conflicts in 1 file. Nothing was changed.")
        #expect(item.problem?.action == .merge && item.problem?.offersTerminal == true)
        #expect(item.problem?.details.contains("CONFLICT") == true)
        // Nothing was changed.
        #expect(box.git(["rev-parse", "HEAD"], in: repo) == head)
        #expect(!FileManager.default.fileExists(atPath: repo + "/.git/MERGE_HEAD"))
        #expect(status(item)?.changes == [] && status(item)?.operation == nil)
        #expect(try String(contentsOfFile: repo + "/README.md", encoding: .utf8) == "mine\n")
    }
}
