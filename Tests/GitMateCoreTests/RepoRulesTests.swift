import Testing

@testable import GitMateCore

/// What a repo offers, warns about and whether it needs attention (§3.1, §5.11).
@Suite struct RepoRulesTests {
    private let modified = Change(path: "a.swift", kind: .modified)
    private let untracked = Change(path: "new.txt", kind: .untracked)
    private let conflicted = Change(path: "c.swift", kind: .conflicted)

    private func ready(
        head: Head = .branch("main"), ahead: Int? = 0, behind: Int = 0, gone: Bool = false, changes: [Change] = [],
        stash: Int = 0, operation: Operation? = nil
    ) -> RepoState {
        let upstream = ahead.map { Upstream(name: "origin/main", ahead: $0, behind: behind, gone: gone) }
        return .ready(
            RepoStatus(head: head, upstream: upstream, changes: changes, stashCount: stash, operation: operation))
    }

    private func offer(
        _ action: RepoAction, _ state: RepoState, activity: RepoAction? = nil, selected: [Change]? = nil,
        message: String = "Fix it"
    ) -> Availability {
        let changes = if case .ready(let status) = state { status.changes } else { [Change]() }
        return RepoRules.availability(
            action, state: state, activity: activity, selected: selected ?? changes, message: message)
    }

    @Test func withoutAStatusNothingIsOffered() {
        let problem = Problem(action: nil, summary: "x", details: "x")
        for state in [RepoState.loading, .missing, .needsApproval(["a=b"]), .failed(problem)] {
            for action in [RepoAction.commit, .push, .pull, .merge, .stash, .pop, .switchBranch, .fetch] {
                #expect(offer(action, state) == .hidden)
            }
        }
    }

    @Test func commit() {
        #expect(offer(.commit, ready()) == .hidden)
        #expect(offer(.commit, ready(changes: [modified])) == .enabled)
        #expect(offer(.commit, ready(changes: [modified]), selected: []) == .disabled(reason: "Select a file first"))
        #expect(
            offer(.commit, ready(changes: [modified]), message: " \n") == .disabled(reason: "Write a message first"))
        // On a detached HEAD, commit stays offered.
        #expect(offer(.commit, ready(head: .detached(oid: "abc"), ahead: nil, changes: [modified])) == .enabled)
    }

    @Test func push() {
        #expect(offer(.push, ready(ahead: 2)) == .enabled)
        #expect(offer(.push, ready(ahead: 0)) == .hidden)
        #expect(offer(.push, ready(ahead: 0, behind: 1)) == .disabled(reason: "Pull first"))
        #expect(offer(.push, ready(ahead: 1, behind: 1)) == .disabled(reason: "Merge first"))
        // No upstream, or a gone one: Push publishes.
        #expect(offer(.push, ready(ahead: nil)) == .enabled)
        #expect(offer(.push, ready(ahead: 0, gone: true)) == .enabled)
        #expect(offer(.push, ready(head: .detached(oid: "abc"), ahead: nil)) == .hidden)
        #expect(offer(.push, ready(head: .unborn("main"), ahead: nil)) == .hidden)
    }

    @Test func pullAndMerge() {
        #expect(offer(.pull, ready(ahead: 0, behind: 2)) == .enabled)
        #expect(offer(.pull, ready(ahead: 1, behind: 2)) == .hidden)
        #expect(offer(.pull, ready(ahead: 0, behind: 0)) == .hidden)
        #expect(offer(.pull, ready(ahead: 0, behind: 0, gone: true)) == .hidden)
        #expect(offer(.merge, ready(ahead: 1, behind: 2)) == .enabled)
        // Untracked files are fine; tracked changes aren't.
        #expect(offer(.merge, ready(ahead: 1, behind: 2, changes: [untracked])) == .enabled)
        #expect(
            offer(.merge, ready(ahead: 1, behind: 2, changes: [modified, untracked]))
                == .disabled(reason: "Commit or stash your changes to merge"))
        #expect(offer(.merge, ready(ahead: 0, behind: 2)) == .hidden)
    }

    @Test func stashPopSwitchFetch() {
        #expect(offer(.stash, ready()) == .hidden)
        #expect(offer(.stash, ready(changes: [untracked])) == .enabled)
        #expect(offer(.pop, ready()) == .hidden)
        #expect(offer(.pop, ready(stash: 1)) == .enabled)
        #expect(offer(.switchBranch, ready()) == .enabled)
        #expect(offer(.fetch, ready(ahead: nil)) == .enabled)
    }

    @Test func aRunningMutatingActionDisablesEveryMutatingAction() {
        let state = ready(ahead: 1, changes: [modified], stash: 1)
        for action in [RepoAction.commit, .push, .stash, .pop, .switchBranch] {
            #expect(offer(action, state, activity: .commit) == .disabled(reason: "Committing…"))
        }
        #expect(offer(.fetch, state, activity: .commit) == .enabled)
        // A fetch running doesn't block the others.
        #expect(offer(.push, state, activity: .fetch) == .enabled)
    }

    @Test func anOperationOrAConflictLeavesOnlyFetch() {
        for state in [
            ready(ahead: 1, changes: [modified], stash: 1, operation: .merging), ready(changes: [conflicted]),
        ] {
            for action in [RepoAction.commit, .push, .pull, .merge, .stash, .pop, .switchBranch] {
                #expect(offer(action, state) == .hidden)
            }
            #expect(offer(.fetch, state) == .enabled)
        }
    }

    @Test func warnings() {
        #expect(RepoRules.warning(state: ready()) == nil)
        #expect(RepoRules.warning(state: .missing) == nil)
        #expect(RepoRules.warning(state: ready(operation: .rebasing)) == "A rebase is in progress in this repo.")
        #expect(
            RepoRules.warning(state: ready(operation: .cherryPicking)) == "A cherry-pick is in progress in this repo.")
        #expect(RepoRules.warning(state: ready(changes: [conflicted])) == "Some files have conflicts.")
        #expect(
            RepoRules.warning(state: ready(head: .detached(oid: "a"), ahead: nil))
                == "Not on a branch: commits made here are easy to lose.")
        #expect(RepoRules.warning(state: ready(gone: true)) == "origin/main was deleted on the remote.")
        // The blocking line wins.
        #expect(
            RepoRules.warning(state: ready(head: .detached(oid: "a"), ahead: nil, operation: .bisecting))
                == "A bisect is in progress in this repo.")
    }

    @Test func needsAttention() {
        func attention(_ state: RepoState, _ problem: Problem? = nil) -> Bool {
            RepoRules.needsAttention(state: state, problem: problem)
        }
        #expect(!attention(ready()))
        #expect(!attention(.loading))
        #expect(attention(ready(changes: [untracked])))
        #expect(attention(ready(ahead: 1)))
        #expect(attention(ready(behind: 1)))
        #expect(attention(ready(ahead: nil)))
        #expect(attention(ready(gone: true)))
        #expect(attention(ready(operation: .merging)))
        #expect(attention(ready(changes: [conflicted])))
        #expect(attention(.missing) && attention(.needsApproval(["a=b"])))
        #expect(attention(.failed(Problem(action: nil, summary: "", details: ""))))
        // A detached HEAD alone doesn't count; only a fetch problem does.
        #expect(!attention(ready(head: .detached(oid: "a"), ahead: nil)))
        // A new repo with no commit and no upstream offers nothing to do.
        #expect(!attention(ready(head: .unborn("main"), ahead: nil)))
        #expect(attention(ready(head: .unborn("main"), ahead: nil, changes: [untracked])))
        #expect(attention(ready(), Problem(action: .fetch, summary: "x", details: "x")))
        #expect(!attention(ready(), Problem(action: .push, summary: "x", details: "x")))
    }
}
