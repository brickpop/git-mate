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

    // MARK: Body (repo view v2)

    @Test func nothingToCommitIsASimpleBlockWithOneMainButton() {
        let ahead = simple(status(upstream: upstream(ahead: 2)))
        #expect(ahead?.description == "2 commits not pushed yet.")
        #expect(ahead?.main?.action == .push && ahead?.main?.title == "Push 2 commits" && ahead?.main?.key == "⌘↩")
        #expect(ahead?.mainIsAccent == true)

        let noUpstream = simple(status(upstream: nil))
        #expect(noUpstream?.description == "main is not on origin yet.")
        #expect(noUpstream?.main?.title == "Push to origin")

        let behind = simple(status(upstream: upstream(behind: 3)))
        #expect(behind?.description == "3 new commits on origin/main.")
        #expect(behind?.main?.action == .pull && behind?.main?.key == "⇧⌘P" && behind?.mainIsAccent == true)

        // Merge is secondary, with no keycap: a stray key must not press it.
        let diverged = simple(status(upstream: upstream(ahead: 2, behind: 3)))
        #expect(diverged?.description == "main and origin/main have diverged: 2 to push, 3 to pull.")
        #expect(diverged?.tone == .warning)
        #expect(diverged?.main?.action == .merge && diverged?.main?.key == nil && diverged?.mainIsAccent == false)
        #expect(diverged?.links.map(\.action) == [.openInTerminal])

        // Clean: Fetch, secondary; never fetched by hand: Fetch, accent.
        let clean = simple(status(upstream: upstream()))
        #expect(clean?.description == "Everything is committed and pushed.")
        #expect(clean?.main?.action == .fetch && clean?.main?.key == "⌘R" && clean?.mainIsAccent == false)
        let notFetched = simple(status(upstream: upstream()), fetchedByUser: false)
        #expect(notFetched?.description == "This repo hasn't been fetched yet." && notFetched?.mainIsAccent == true)

        #expect(simple(status(head: .unborn("main"), upstream: nil))?.description == "No commits yet.")
        // A line that blocks nothing goes first, in warn; the state's text and button follow.
        let detached = simple(status(head: .detached(oid: "a1b2c3d"), upstream: nil))
        #expect(detached?.warning == "Not on a branch: commits made here are easy to lose.")
        #expect(detached?.tone == .normal && detached?.description == "Nothing to commit.")
        let gone = simple(status(upstream: upstream(gone: true)))
        #expect(gone?.warning == "origin/main was deleted on the remote.")
        #expect(gone?.description == "main is not on origin yet." && gone?.main?.title == "Push to origin")
        #expect(simple(status(upstream: upstream(ahead: 1, behind: 1)))?.warning == nil)
    }

    @Test func theSyncControlSaysWhyItHasNoDigits() {
        #expect(RepoPresentation.syncHelp(status(upstream: upstream())) == "Fetch (⌘R)")
        #expect(RepoPresentation.syncHelp(status(upstream: nil)) == "Not pushed yet · Fetch (⌘R)")
        #expect(RepoPresentation.syncHelp(status(upstream: upstream(gone: true))) == "Remote branch gone · Fetch (⌘R)")
    }

    @Test func aStashShowsAsALinkUnderTheMainButton() {
        var stashed = status(upstream: upstream())
        stashed = RepoStatus(head: stashed.head, upstream: stashed.upstream, changes: [], stashCount: 2, operation: nil)
        #expect(simple(stashed)?.links.map(\.title) == ["Pop stash (2)"])
    }

    @Test func blockingStatesAreRedBlocksWithTheirOwnAction() {
        let missing = simple(state: .missing)
        #expect(missing?.tone == .error && missing?.main?.action == .locate && missing?.mainIsAccent == true)
        #expect(missing?.links.map(\.action) == [.removeFromList])

        let approval = simple(state: .needsApproval(["core.sshcommand=x"]))
        #expect(approval?.main?.action == .allow && approval?.mainIsAccent == false)
        #expect(approval?.configKeys == ["core.sshcommand=x"])

        let merging = simple(status(upstream: upstream(), changes: [change("a")], operation: .merging))
        #expect(merging?.description == "A merge is in progress in this repo.")
        #expect(merging?.main?.action == .openInTerminal && merging?.main?.key == "⌘T")

        let failed = simple(state: .failed(problem(nil, "fatal: bad object")))
        #expect(failed?.description == "fatal: bad object")
        #expect(failed?.links.map(\.action) == [.details])
        #expect(body(state: .loading) == .empty)
    }

    @Test func aFailedActionTakesTheDescriptionAndKeepsTheButton() {
        let rejected = simple(status(upstream: upstream(ahead: 1)), problem: problem(.push, "auth failed"))
        #expect(rejected?.description == "Push failed: auth failed" && rejected?.tone == .error)
        #expect(rejected?.main?.action == .push)
        #expect(rejected?.links.map(\.action) == [.details])

        let noOrigin = Problem(
            action: .push, summary: "This repo has no remote named origin.", details: "", offersTerminal: true)
        let block = simple(status(upstream: nil), problem: noOrigin)
        #expect(block?.description == "This repo has no remote named origin.")
        #expect(block?.main?.action == .openInTerminal && block?.links.isEmpty == true)

        // A fetch problem shows on the sync control, not in the body.
        let fetch = simple(status(upstream: upstream()), problem: problem(.fetch, "offline"))
        #expect(fetch?.tone == .normal)
    }

    @Test func changesToCommitAreAFormWithAStatusLineWhenNeeded() {
        let changes = [change("a")]
        #expect(form(status(upstream: upstream(), changes: changes))?.status == nil)

        let behind = form(status(upstream: upstream(behind: 3), changes: changes))?.status
        #expect(behind?.kind == .behind)
        #expect(behind?.text == "3 new commits on origin/main. Pull before you commit to avoid diverging.")
        #expect(behind?.links.map(\.action) == [.pull])

        let diverged = form(status(upstream: upstream(ahead: 2, behind: 3), changes: changes))?.status
        #expect(diverged?.kind == .warning)
        #expect(diverged?.text == "main and origin/main have diverged. Commit or stash your changes, then merge.")
        #expect(diverged?.links.map(\.action) == [.openInTerminal])

        // Only untracked files: Merge is possible now, so the line offers it.
        let untracked = form(status(upstream: upstream(ahead: 2, behind: 3), changes: [change("n", .untracked)]))?
            .status
        #expect(untracked?.kind == .warning)
        #expect(untracked?.text == "main and origin/main have diverged: 2 to push, 3 to pull.")
        #expect(untracked?.links.map(\.action) == [.merge, .openInTerminal])

        let ahead = form(status(upstream: upstream(ahead: 2), changes: changes))?.status
        #expect(ahead?.kind == .ahead && ahead?.text == "2 commits not pushed yet.")
        #expect(ahead?.links.map(\.title) == ["Push"] && ahead?.links.first?.key == "⌘P")
        #expect(form(status(upstream: nil, changes: changes))?.status?.links.map(\.title) == ["Push to origin"])

        let failed = form(status(upstream: upstream(), changes: changes), problem: problem(.commit, "hook refused"))
        #expect(failed?.status?.kind == .failed && failed?.status?.text == "Commit failed: hook refused")
        #expect(form(status(upstream: upstream(), changes: changes))?.footerLinks.map(\.action) == [.stash])
    }

    @Test func openInTerminalShowsItsKeycapAsALinkToo() {
        let terminal = { (links: [RepoPresentation.Control]?) in links?.first { $0.action == .openInTerminal }?.key }
        let changes = [change("a")]
        #expect(terminal(simple(status(upstream: upstream(ahead: 2, behind: 3)))?.links) == "⌘T")
        #expect(terminal(simple(state: .needsApproval(["core.sshcommand=x"]))?.links) == "⌘T")
        #expect(
            terminal(form(status(upstream: upstream(ahead: 2, behind: 3), changes: changes))?.status?.links) == "⌘T")
        let untracked = form(status(upstream: upstream(ahead: 2, behind: 3), changes: [change("n", .untracked)]))
        #expect(terminal(untracked?.status?.links) == "⌘T")
        let noOrigin = Problem(
            action: .push, summary: "This repo has no remote named origin.", details: "", offersTerminal: true)
        #expect(terminal(form(status(upstream: nil, changes: changes), problem: noOrigin)?.status?.links) == "⌘T")
        // Merge keeps no keycap: a stray key must not merge.
        #expect(untracked?.status?.links.first { $0.action == .merge }?.key == nil)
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

    @Test func thePushButtonNamesWhatItPushes() {
        #expect(RepoPresentation.pushTitle(status(upstream: upstream(ahead: 2))) == "Push 2 commits")
        #expect(RepoPresentation.pushTitle(status(upstream: upstream(ahead: 1))) == "Push 1 commit")
        #expect(RepoPresentation.pushTitle(status(upstream: nil)) == "Push to origin")
        #expect(RepoPresentation.pushTitle(status(upstream: upstream(gone: true))) == "Push to origin")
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
        #expect(
            hints(status(upstream: upstream(), changes: changes)) == [
                "⌘↩ commit", "↩ message", "⌘R fetch", "⌘B branch",
            ])
        #expect(
            hints(status(upstream: upstream(behind: 2), changes: changes))
                == ["⌘↩ commit", "↩ message", "⇧⌘P pull", "⌘R fetch"])
        #expect(
            hints(status(upstream: upstream(ahead: 1, behind: 2), changes: changes))
                == ["⌘↩ commit", "↩ message", "⌘R fetch", "⌘B branch"])
        // Nothing ticked: ⌘↩ stays in the bar, and pressing it says why.
        #expect(hints(status(upstream: upstream(), changes: changes), selected: []).first == "⌘↩ commit")
        #expect(hints(status(upstream: upstream(ahead: 2))) == ["⌘↩ push", "⌘R fetch", "⌘B branch"])
        #expect(hints(status(upstream: nil)) == ["⌘↩ push", "⌘R fetch", "⌘B branch"])
        #expect(hints(status(upstream: upstream(behind: 3))) == ["⇧⌘P pull", "⌘R fetch", "⌘B branch"])
        #expect(hints(status(upstream: upstream(ahead: 1, behind: 2))) == ["⌘T terminal", "⌘R fetch", "⌘B branch"])
        #expect(hints(status(upstream: upstream())) == ["⌘R fetch", "⌘B branch", "⌘O add repo"])
        // A merge in progress offers only fetch; the terminal is the way on.
        #expect(
            hints(status(upstream: upstream(), operation: .merging)) == ["⌘T terminal", "⌘R fetch"])
        #expect(hints(state: .missing) == ["⌘T terminal", "⇧⌘R Finder", "⌘O add repo"])
    }

    @Test func theHintBarFollowsFocus() {
        let state = RepoState.ready(status(upstream: upstream(), changes: [change("a")]))
        let keys = { (focus: RepoPresentation.HintFocus) in
            RepoPresentation.hints(
                focus: focus,
                availability: {
                    RepoRules.availability($0, state: state, activity: nil, selected: [], message: "")
                }, commandReturn: .commit
            ).map { "\($0.keys.joined()) \($0.label)" }
        }
        #expect(keys(.message) == ["⌘↩ commit", "esc back", "⇧⇥ files"])
        #expect(keys(.commits) == ["esc back", "↑↓ choose", "⌘C copy hash"])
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

    /// The body for `state`, with the core's own availability rules, every file ticked and a message.
    private func body(state: RepoState, problem: Problem? = nil, fetchedByUser: Bool = true) -> RepoPresentation.Body {
        let ticked: [Change] = if case .ready(let status) = state { status.changes } else { [] }
        return RepoPresentation.body(
            state: state, problem: problem, fetchedByUser: fetchedByUser,
            availability: {
                RepoRules.availability($0, state: state, activity: nil, selected: ticked, message: "Update a")
            })
    }

    private func simple(
        state: RepoState, problem: Problem? = nil, fetchedByUser: Bool = true
    ) -> RepoPresentation.SimpleBlock? {
        guard case .simple(let block) = body(state: state, problem: problem, fetchedByUser: fetchedByUser) else {
            return nil
        }
        return block
    }

    private func simple(
        _ status: RepoStatus, problem: Problem? = nil, fetchedByUser: Bool = true
    ) -> RepoPresentation.SimpleBlock? {
        simple(state: .ready(status), problem: problem, fetchedByUser: fetchedByUser)
    }

    private func form(
        _ status: RepoStatus, problem: Problem? = nil
    ) -> (status: RepoPresentation.StatusLine?, footerLinks: [RepoPresentation.Control])? {
        guard case .form(let line, let links) = body(state: .ready(status), problem: problem) else { return nil }
        return (line, links)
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
