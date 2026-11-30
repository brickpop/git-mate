import Foundation
import Testing

@testable import GitMateCore

/// The fixtures Fronty's previews use reach every state of §3 through the real model.
@MainActor
@Suite struct FixtureTests {
    /// The fixtures that never settle: `.loading` never reads its status, `.fetching` never fetches.
    private static let unsettled: [Fixture] = [.loading, .fetching]

    /// The model started on every fixture that settles.
    private func startedModel() async -> AppModel {
        let model = AppModel(ports: Fixture.ports(Fixture.allCases.filter { !Self.unsettled.contains($0) }))
        model.start()
        await model.idle()
        return model
    }

    private func state(_ model: AppModel, _ fixture: Fixture) -> RepoState? {
        model.repos.first { $0.name == fixture.rawValue }?.state
    }

    @Test func everyFixtureReachesItsState() async throws {
        let model = await startedModel()
        #expect(model.gitProblem == nil)
        #expect(model.repos.map(\.name) == Fixture.allCases.filter { !Self.unsettled.contains($0) }.map(\.rawValue))

        #expect(state(model, .missing) == .missing)
        #expect(state(model, .needsApproval) == .needsApproval(["core.sshcommand=ssh -i ~/.ssh/work"]))
        guard case .failed(let problem) = state(model, .failed) else {
            Issue.record("failed fixture: \(String(describing: state(model, .failed)))")
            return
        }
        #expect(problem.summary == "fatal: index file corrupt")

        func status(_ fixture: Fixture) -> RepoStatus? {
            if case .ready(let status) = state(model, fixture) { status } else { nil }
        }
        #expect(status(.clean)?.changes == [])
        #expect(status(.changes)?.changes.map(\.kind) == [.renamed, .modified, .added, .deleted, .untracked])
        #expect(status(.ahead)?.upstream == Upstream(name: "origin/main", ahead: 2, behind: 0, gone: false))
        #expect(status(.behind)?.upstream?.behind == 3)
        #expect(status(.noUpstream)?.upstream == nil)
        #expect(status(.upstreamGone)?.upstream?.gone == true)
        #expect(status(.detached)?.head == .detached(oid: "6b4ee9750d2f0d1a3e8c9b7a5f4e3d2c1b0a9f8e"))
        #expect(status(.unborn)?.head == .unborn("main"))
        #expect(status(.merging)?.operation == .merging)
        #expect(status(.conflicted)?.changes.first?.kind == .conflicted)
        #expect(status(.stashed)?.stashCount == 2)
        #expect(status(.secrets)?.changes.filter(\.looksSecret).map(\.path) == [".env.local", "certs/server.pem"])
    }

    @Test func loadingStaysLoading() async throws {
        let model = AppModel(ports: Fixture.ports([.loading]))
        model.start()
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.repos.first?.state == .loading)
    }
}

/// The step 2 fixtures: the message, a refused commit, a rejected push, no origin.
@MainActor
@Suite struct ActionFixtureTests {
    private func item(_ fixture: Fixture) async throws -> (AppModel, RepoItem) {
        let model = AppModel(ports: Fixture.ports([fixture]))
        model.start()
        await model.idle()
        return (model, try #require(model.repos.first))
    }

    @Test func theDefaultMessageNamesTheLargestChanges() async throws {
        let (model, repo) = try await item(.changes)
        repo.select()
        await model.idle()
        #expect(repo.draft == Draft(text: "Update New.swift, App.swift and 3 more", isDefault: true))
        #expect(repo.commandReturn == .commit)
    }

    @Test func aHookThatRefusesKeepsTheMessage() async throws {
        let (model, repo) = try await item(.hookFails)
        repo.editMessage("Fix the login")
        #expect(await repo.commit() == false)
        await model.idle()
        #expect(repo.problem?.action == .commit)
        #expect(repo.problem?.summary == "husky - pre-commit hook exited with code 1 (error)")
        #expect(repo.draft == Draft(text: "Fix the login", isDefault: false))
    }

    @Test func aRejectedPushSaysSo() async throws {
        let (model, repo) = try await item(.pushRejected)
        #expect(repo.commandReturn == .push)
        repo.push()
        await model.idle()
        #expect(repo.problem?.summary == "! [rejected] main -> main (fetch first)")
        #expect(repo.problem?.details.contains("! [rejected] main -> main (fetch first)") == true)
        #expect(repo.needsAttention)
    }

    @Test func publishingWithoutOriginSaysSo() async throws {
        let (model, repo) = try await item(.noOrigin)
        repo.push()
        await model.idle()
        #expect(
            repo.problem
                == Problem(
                    action: .push, summary: "This repo has no remote named origin.", details: "", offersTerminal: true))
    }
}

/// The step 3 fixtures: fetching, a failed fetch, pull and merge.
@MainActor
@Suite struct FetchFixtureTests {
    private func item(_ fixture: Fixture) async throws -> (AppModel, RepoItem) {
        let model = AppModel(ports: Fixture.ports([fixture]))
        model.start()
        await model.idle()
        return (model, try #require(model.repos.first))
    }

    @Test func aFetchInProgressShowsAsTheActivityAndNeedsNothing() async throws {
        let model = AppModel(ports: Fixture.ports([.fetching]))
        model.start()
        let repo = try #require(model.repos.first)
        for _ in 0..<100 where repo.activity == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(repo.activity == .fetch)
        #expect(!repo.needsAttention)
        #expect(repo.availability(.commit) == .hidden && repo.availability(.fetch) == .enabled)
    }

    // Selecting a repo reads its branches ahead without stopping its automatic fetch; opening the
    // branch menu reads them at once.
    @Test func readingBranchesAheadWaitsForTheAutomaticFetch() async throws {
        let model = AppModel(ports: Fixture.ports([.fetching]))
        model.start()
        let repo = try #require(model.repos.first)
        for _ in 0..<100 where repo.activity == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(repo.activity == .fetch)

        repo.loadBranches(now: false)
        try await Task.sleep(for: .milliseconds(100))
        #expect(repo.activity == .fetch)
        #expect(repo.branches == nil)

        repo.loadBranches()
        for _ in 0..<100 where repo.branches == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(repo.branches == ["main", "feature/sidebar", "fix/login"])
        #expect(repo.activity != .fetch)
    }

    @Test func aRepoTheUserNeverFetchedIsntFetched() async throws {
        let (_, repo) = try await item(.notFetched)
        #expect(!repo.fetchedByUser && repo.lastFetch == nil)
        let (_, fetched) = try await item(.clean)
        #expect(fetched.fetchedByUser && fetched.lastFetch != nil)
    }

    @Test func aFailedFetchShowsUntilOffline() async throws {
        let (model, repo) = try await item(.fetchFails)
        #expect(repo.problem?.action == .fetch)
        #expect(repo.problem?.summary == "remote: Invalid username or token.")
        #expect(repo.needsAttention)
        model.networkChanged(online: false)
        #expect(repo.problem == nil && !repo.needsAttention)
    }

    @Test func pullWorksOnBehindAndIsRefusedOverLocalChanges() async throws {
        let (model, behind) = try await item(.behind)
        behind.pull()
        await model.idle()
        #expect(behind.problem == nil && behind.lastFetch != nil)

        let (refusedModel, refused) = try await item(.pullRefused)
        refused.pull()
        await refusedModel.idle()
        #expect(refused.problem?.action == .pull)
        #expect(
            refused.problem?.summary
                == "error: Your local changes to the following files would be overwritten by merge:")
    }

    @Test func mergeWorksOnDivergedAndConflictsAreAborted() async throws {
        let (model, diverged) = try await item(.diverged)
        diverged.merge()
        await model.idle()
        #expect(diverged.problem == nil)

        let (conflictModel, conflicts) = try await item(.mergeConflicts)
        conflicts.merge()
        await conflictModel.idle()
        #expect(
            conflicts.problem?.summary == "Merging origin/main would cause conflicts in 2 files. Nothing was changed.")
        #expect(conflicts.problem?.offersTerminal == true)
        #expect(conflicts.problem?.details.contains("CONFLICT (content)") == true)
    }
}

/// The step 4 fixtures: recent commits, branches, stash and pop.
@MainActor
@Suite struct StashBranchFixtureTests {
    /// The model on `fixture`, selected, with every queue done.
    private func selected(_ fixture: Fixture) async throws -> (AppModel, RepoItem, FakeRunner) {
        let ports = Fixture.ports([fixture])
        let model = AppModel(ports: ports)
        model.start()
        await model.idle()
        let item = try #require(model.repos.first)
        item.select()
        await model.idle()
        return (model, item, try #require(ports.runner as? FakeRunner))
    }

    @Test func recentCommitsMarkTheUnpushedOnes() async throws {
        let (_, ahead, _) = try await selected(.ahead)
        #expect(ahead.commits?.map(\.subject) == ["Add sidebar", "Repo status model", "First window"])
        #expect(ahead.commits?.map(\.isPushed) == [false, false, true])
        #expect(ahead.commits?.first?.shortHash == "a1b2c3d")
        #expect(ahead.commits?.first?.hash == "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678")
        let (_, clean, _) = try await selected(.clean)
        #expect(clean.commits?.map(\.isPushed) == [true, true, true])
        let (_, noUpstream, _) = try await selected(.noUpstream)
        #expect(noUpstream.commits?.map(\.isPushed) == [false, true, true])
        let (_, detached, _) = try await selected(.detached)
        #expect(detached.commits?.map(\.isPushed) == [true, true, true])
        let (_, unborn, _) = try await selected(.unborn)
        #expect(unborn.commits == [])
    }

    @Test func branchesLoadAndOnlyListedNamesSwitch() async throws {
        let (model, item, runner) = try await selected(.clean)
        #expect(item.branches == nil)
        item.loadBranches()
        await model.idle()
        #expect(item.branches == ["main", "feature/sidebar", "fix/login"])
        item.switchTo(branch: "--orphan")
        await model.idle()
        #expect(!runner.requests.contains { $0.subcommand == "switch" })
        item.switchTo(branch: "fix/login")
        await model.idle()
        #expect(item.problem == nil)
        #expect(
            runner.requests.last { $0.subcommand == "switch" }?.arguments == [
                "switch", "--end-of-options", "fix/login",
            ])

        let (refusedModel, refused, _) = try await selected(.switchRefused)
        refused.loadBranches()
        await refusedModel.idle()
        refused.switchTo(branch: "main")
        await refusedModel.idle()
        #expect(refused.problem?.action == .switchBranch)
        #expect(
            refused.problem?.summary
                == "error: Your local changes to the following files would be overwritten by checkout:")
    }

    @Test func stashAndPop() async throws {
        let (model, changes, _) = try await selected(.changes)
        #expect(changes.availability(.stash) == .enabled && changes.availability(.pop) == .hidden)
        changes.stash()
        await model.idle()
        #expect(changes.problem == nil)

        let (stashedModel, stashed, _) = try await selected(.stashed)
        #expect(stashed.availability(.pop) == .enabled && stashed.availability(.stash) == .hidden)
        stashed.pop()
        await stashedModel.idle()
        #expect(stashed.problem == nil)

        let (conflictModel, conflicts, _) = try await selected(.popConflicts)
        conflicts.pop()
        await conflictModel.idle()
        #expect(conflicts.problem?.action == .pop && conflicts.problem?.offersTerminal == true)
        #expect(conflicts.problem?.summary == "Popping the stash caused conflicts in 1 file. The stash was kept.")
        #expect(conflicts.problem?.details.contains("The stash entry is kept") == true)
    }
}
