import Testing

import struct Foundation.Date
import typealias Foundation.TimeInterval

@testable import GitMateCore

@Suite struct RepoPresentationTests {
    // MARK: Sidebar row

    @Test func cleanAndInSyncShowsOnlyTheBranch() {
        let row = row(.ready(status(upstream: upstream())))
        #expect(row.subtitle == "main")
        #expect(row.changeCount == 0)
        #expect(row.aheadBehind == nil)
        #expect(row.glyph == nil)
        #expect(row.accessibilityLabel == "git-mate, main")
    }

    @Test func changesAndAheadReadAsTheLayoutSays() {
        let changes = [change("a.swift"), change("b.swift"), change("c.swift"), change("d.swift"), change("e.swift")]
        let row = row(.ready(status(upstream: upstream(ahead: 2), changes: changes)))
        #expect(row.changeCount == 5)
        #expect(row.aheadBehind == "↑2")
        #expect(row.glyph == nil)
        #expect(row.accessibilityLabel == "git-mate, main, 5 changes, 2 to push")
    }

    @Test func divergedShowsTheWarningGlyph() {
        let row = row(.ready(status(upstream: upstream(ahead: 1, behind: 2))))
        #expect(row.aheadBehind == "↑1 ↓2")
        #expect(row.glyph == .warning)
        #expect(row.accessibilityLabel == "git-mate, main, 1 to push, 2 to pull")
    }

    @Test func anOperationInProgressShowsTheWarningGlyph() {
        #expect(row(.ready(status(upstream: upstream(), operation: .merging))).glyph == .warning)
        #expect(row(.ready(status(upstream: upstream(), changes: [change("a", .conflicted)]))).glyph == .warning)
    }

    @Test func aBranchWithNoUpstreamOrAGoneOneIsNotPushedYet() {
        #expect(row(.ready(status(upstream: nil))).subtitle == "main · not pushed yet")
        #expect(row(.ready(status(upstream: upstream(gone: true)))).subtitle == "main · not pushed yet")
        #expect(row(.ready(status(upstream: nil))).accessibilityLabel == "git-mate, main, not pushed yet")
    }

    @Test func aDetachedHeadNamesTheCommit() {
        let row = row(.ready(status(head: .detached(oid: "a1b2c3d4e5f6"), upstream: nil)))
        #expect(row.subtitle == "No branch (a1b2c3d)")
        #expect(row.glyph == nil)
    }

    @Test func errorsSayWhyOnTheSecondLine() {
        #expect(row(.missing).subtitle == "folder missing")
        #expect(row(.missing).glyph == .error)
        #expect(row(.needsApproval(["core.sshcommand=x"])).subtitle == "needs approval")
        #expect(row(.failed(problem(nil, "fatal: bad object"))).subtitle == "fatal: bad object")
        #expect(row(.missing).accessibilityLabel == "git-mate, folder missing")
    }

    @Test func onlyAFetchProblemShowsInTheSidebar() {
        let ready = RepoState.ready(status(upstream: upstream()))
        let fetch = row(ready, problem: problem(.fetch, "Could not resolve host"))
        #expect(fetch.subtitle == "fetch failed")
        #expect(fetch.glyph == .error)
        #expect(fetch.accessibilityLabel == "git-mate, main, fetch failed")
        #expect(row(ready, problem: problem(.push, "rejected")).glyph == nil)
    }

    @Test func anyActivityShowsTheSpinner() {
        #expect(row(.ready(status(upstream: upstream(ahead: 1, behind: 1))), activity: .fetch).glyph == .busy)
    }

    @Test func aLoadingRepoShowsItsNameOnly() {
        let row = row(.loading)
        #expect(row.subtitle == "")
        #expect(row.glyph == nil)
        #expect(row.accessibilityLabel == "git-mate")
    }

    // The row shows that a repo needs a look exactly when the core's rule says so (§5.11), so
    // the sidebar and the Dock badge always agree. A spinner doesn't change it.
    @Test func theRowShowsAttentionExactlyWhenTheRepoNeedsIt() {
        let statuses = [
            status(upstream: upstream()),
            status(upstream: upstream(), changes: [change("a")]),
            status(upstream: upstream(ahead: 1)),
            status(upstream: upstream(behind: 1)),
            status(upstream: upstream(ahead: 1, behind: 1)),
            status(upstream: nil),
            status(upstream: upstream(gone: true)),
            status(head: .detached(oid: "a1b2c3d"), upstream: nil),
            status(head: .detached(oid: "a1b2c3d"), upstream: nil, changes: [change("a")]),
            status(head: .unborn("main"), upstream: nil),
            status(upstream: upstream(), operation: .merging),
            status(upstream: upstream(), changes: [change("a", .conflicted)]),
        ]
        let states =
            statuses.map(RepoState.ready)
            + [.loading, .missing, .needsApproval(["core.sshcommand=x"]), .failed(problem(nil, "fatal"))]
        for state in states {
            for problem in [nil, problem(.fetch, "offline"), problem(.push, "rejected")] {
                for activity in [nil, RepoAction.fetch] {
                    let row = row(state, activity: activity, problem: problem)
                    #expect(
                        row.showsAttention == RepoRules.needsAttention(state: state, problem: problem),
                        "\(state), \(String(describing: problem)), \(String(describing: activity))")
                }
            }
        }
    }

    // MARK: Repo view

    @Test func theNoChangesLineFollowsTheBranch() {
        #expect(RepoPresentation.noChangesLine(status(upstream: upstream())) == "Everything is committed and pushed.")
        #expect(
            RepoPresentation.noChangesLine(status(upstream: upstream(ahead: 2)))
                == "No changes. 2 commits not pushed yet.")
        #expect(
            RepoPresentation.noChangesLine(status(upstream: upstream(ahead: 1)))
                == "No changes. 1 commit not pushed yet.")
        #expect(RepoPresentation.noChangesLine(status(upstream: upstream(behind: 3))) == "No changes on this Mac.")
        #expect(
            RepoPresentation.noChangesLine(status(upstream: nil)) == "No changes. This branch is not on origin yet.")
        #expect(RepoPresentation.noChangesLine(status(head: .unborn("main"), upstream: nil)) == "No commits yet.")
        #expect(RepoPresentation.noChangesLine(status(head: .detached(oid: "a1b2c3d"), upstream: nil)) == "No changes.")
    }

    @Test func behindOffersPullAndWarnsOnlyWithChanges() {
        let clean = RepoPresentation.syncNotice(status(upstream: upstream(behind: 3)))
        #expect(clean?.isDiverged == false)
        #expect(clean?.text == "3 new commits on origin/main.")
        #expect(clean?.detail == nil)
        let changed = RepoPresentation.syncNotice(status(upstream: upstream(behind: 1), changes: [change("a")]))
        #expect(changed?.text == "1 new commit on origin/main.")
        #expect(changed?.detail == "Pull before you commit to avoid diverging.")
    }

    @Test func divergedNamesBothSides() {
        let notice = RepoPresentation.syncNotice(status(upstream: upstream(ahead: 2, behind: 3)))
        #expect(notice?.isDiverged == true)
        #expect(notice?.text == "main and origin/main have diverged (2 ↑, 3 ↓).")
    }

    @Test func noNoticeWhenNotBehindOrNotOnABranch() {
        #expect(RepoPresentation.syncNotice(status(upstream: upstream(ahead: 2))) == nil)
        #expect(RepoPresentation.syncNotice(status(upstream: nil)) == nil)
        #expect(
            RepoPresentation.syncNotice(status(head: .detached(oid: "a1b2c3d"), upstream: upstream(behind: 2))) == nil)
    }

    @Test func aFailedActionNamesTheActionBeforeGitsLine() {
        #expect(RepoPresentation.problemLine(problem(.fetch, "auth failed")) == "Couldn't fetch: auth failed")
        #expect(RepoPresentation.problemLine(problem(.commit, "hook refused")) == "Commit failed: hook refused")
        #expect(RepoPresentation.problemLine(problem(nil, "fatal: bad object")) == "fatal: bad object")
        let noOrigin = Problem(
            action: .push, summary: "This repo has no remote named origin.", details: "", offersTerminal: true)
        #expect(RepoPresentation.problemLine(noOrigin) == "This repo has no remote named origin.")
    }

    @Test func availabilityGivesItsReasonOnlyWhenDisabled() {
        #expect(Availability.disabled(reason: "Pull first").reason == "Pull first")
        #expect(Availability.enabled.reason == nil)
        #expect(Availability.hidden.reason == nil)
    }

    // MARK: Commit and push

    @Test func theCommitButtonCountsTheTickedFiles() {
        #expect(RepoPresentation.commitTitle(selected: 5, of: 5) == "Commit 5 files")
        #expect(RepoPresentation.commitTitle(selected: 1, of: 1) == "Commit 1 file")
        #expect(RepoPresentation.commitTitle(selected: 3, of: 5) == "Commit 3 of 5 files")
        #expect(RepoPresentation.commitTitle(selected: 0, of: 5) == "Commit")
    }

    @Test func aConflictedFileIsNotCountedAmongTheFilesToTick() {
        let changes = [change("a"), change("b"), change("c", .conflicted)]
        let ticks = RepoPresentation.ticks(selected: [changes[0]], changes: changes)
        #expect(ticks.ticked == 1)
        #expect(ticks.of == 2)
    }

    @Test func thePushButtonNamesWhatItPushesOrWhyItCant() {
        #expect(RepoPresentation.pushTitle(status(upstream: upstream(ahead: 2)), .enabled) == "Push 2 commits")
        #expect(RepoPresentation.pushTitle(status(upstream: upstream(ahead: 1)), .enabled) == "Push 1 commit")
        #expect(RepoPresentation.pushTitle(status(upstream: nil), .enabled) == "Push to origin")
        #expect(RepoPresentation.pushTitle(status(upstream: upstream(gone: true)), .enabled) == "Push to origin")
        let behind = status(upstream: upstream(behind: 2))
        #expect(RepoPresentation.pushTitle(behind, .disabled(reason: "Pull first")) == "Pull first")
    }

    @Test func thePushMenuItemSaysWhenItPublishes() {
        #expect(RepoPresentation.pushMenuTitle(.ready(status(upstream: upstream(ahead: 1)))) == "Push")
        #expect(RepoPresentation.pushMenuTitle(.ready(status(upstream: nil))) == "Push to origin")
        #expect(RepoPresentation.pushMenuTitle(.ready(status(upstream: upstream(gone: true)))) == "Push to origin")
        #expect(
            RepoPresentation.pushMenuTitle(.ready(status(head: .detached(oid: "a1b2c3d"), upstream: nil))) == "Push")
        #expect(RepoPresentation.pushMenuTitle(.loading) == "Push")
    }

    // The hint bar per state, as the layout's table (§(c)) lists it, from the core's own rules.
    @Test func theHintBarFollowsTheLayoutTable() {
        let changes = [change("a")]
        #expect(hints(status(upstream: upstream(), changes: changes)) == ["⌘↩ commit", "⌘R fetch", "⌘B branch"])
        #expect(
            hints(status(upstream: upstream(behind: 2), changes: changes))
                == ["⌘↩ commit", "⇧⌘P pull", "⌘R fetch", "⌘B branch"])
        // Nothing ticked: ⌘↩ stays in the bar, and pressing it says why.
        #expect(hints(status(upstream: upstream(), changes: changes), selected: []).first == "⌘↩ commit")
        #expect(hints(status(upstream: upstream(ahead: 2))) == ["⌘↩ push", "⌘R fetch", "⌘B branch"])
        #expect(hints(status(upstream: nil)) == ["⌘↩ push", "⌘R fetch", "⌘B branch"])
        #expect(hints(status(upstream: upstream(behind: 3))) == ["⇧⌘P pull", "⌘R fetch", "⌘B branch"])
        #expect(hints(status(upstream: upstream(ahead: 1, behind: 2))) == ["⌘T terminal", "⌘R fetch", "⌘B branch"])
        #expect(hints(status(upstream: upstream())) == ["⌘R fetch", "⌘B branch", "⌘O add repo"])
        // A merge in progress offers only fetch.
        #expect(hints(status(upstream: upstream(), operation: .merging)) == ["⌘R fetch", "⌘O add repo"])
        #expect(hints(state: .missing) == ["⌘T terminal", "⇧⌘R Finder", "⌘O add repo"])
    }

    @Test func popStashCountsOnlyWhenThereAreSeveral() {
        #expect(RepoPresentation.popTitle(stashCount: 1) == "Pop stash")
        #expect(RepoPresentation.popTitle(stashCount: 3) == "Pop stash (3)")
        #expect(RepoPresentation.popMenuTitle(stashCount: 1) == "Pop Stash")
        #expect(RepoPresentation.popMenuTitle(stashCount: 2) == "Pop Stash (2)")
    }

    @Test func theFetchedLineRoundsDown() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
        let line = { (seconds: TimeInterval) in
            RepoPresentation.fetchedLine(lastFetch: now.addingTimeInterval(-seconds), fetchedByUser: true, now: now)
        }
        #expect(RepoPresentation.fetchedLine(lastFetch: nil, fetchedByUser: true, now: now) == nil)
        // Until the user fetches, pulls or pushes by hand, even after a fetch (§5.2).
        #expect(RepoPresentation.fetchedLine(lastFetch: nil, fetchedByUser: false, now: now) == "Not fetched yet")
        #expect(RepoPresentation.fetchedLine(lastFetch: now, fetchedByUser: false, now: now) == "Not fetched yet")
        #expect(line(59) == "Fetched just now")
        #expect(line(-5) == "Fetched just now")
        #expect(line(125) == "Fetched 2 min ago")
        #expect(line(3 * 3600 + 59 * 60) == "Fetched 3 h ago")
        #expect(line(24 * 3600) == "Fetched 1 day ago")
        #expect(line(3 * 24 * 3600) == "Fetched 3 days ago")
    }

    // MARK: Helpers

    private func row(_ state: RepoState, activity: RepoAction? = nil, problem: Problem? = nil) -> RepoPresentation.Row {
        RepoPresentation.row(name: "git-mate", state: state, activity: activity, problem: problem)
    }

    /// The hint bar of a repo in `state`, as "keys label"; all its changes ticked unless `selected`
    /// says otherwise, with a message.
    private func hints(state: RepoState, selected: [Change]? = nil) -> [String] {
        let ticked = selected ?? { if case .ready(let status) = state { status.changes } else { [] } }()
        let hints = RepoPresentation.hints(
            availability: {
                RepoRules.availability($0, state: state, activity: nil, selected: ticked, message: "Update a")
            },
            commandReturn: RepoRules.commandReturn(state: state, activity: nil, selected: ticked, message: "Update a"))
        return hints.map { "\($0.keys.joined()) \($0.label)" }
    }

    private func hints(_ status: RepoStatus, selected: [Change]? = nil) -> [String] {
        hints(state: .ready(status), selected: selected)
    }

    private func status(
        head: Head = .branch("main"), upstream: Upstream?, changes: [Change] = [], operation: Operation? = nil
    ) -> RepoStatus {
        RepoStatus(head: head, upstream: upstream, changes: changes, stashCount: 0, operation: operation)
    }

    private func upstream(ahead: Int = 0, behind: Int = 0, gone: Bool = false) -> Upstream {
        Upstream(name: "origin/main", ahead: ahead, behind: behind, gone: gone)
    }

    private func change(_ path: String, _ kind: ChangeKind = .modified) -> Change {
        Change(path: path, origPath: nil, kind: kind, looksSecret: false)
    }

    private func problem(_ action: RepoAction?, _ summary: String) -> Problem {
        Problem(action: action, summary: summary, details: summary)
    }
}
