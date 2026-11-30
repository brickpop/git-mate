/// What a repo offers, what it warns about, and whether it needs attention (§3.1, §5.11): pure
/// functions of its state, so the UI never decides on its own. `RepoItem` exposes them.
public enum RepoRules {
    /// Whether `action` is offered, and if not, why.
    ///
    /// Without a status (loading, missing, needing approval, failed) nothing is offered. Then, in
    /// order: while a mutating action runs, every mutating action is disabled with its name;
    /// while an operation or a conflict blocks the repo, only fetch is offered; then the table
    /// of §3.1.
    public static func availability(
        _ action: RepoAction, state: RepoState, activity: RepoAction?, selected: [Change], message: String
    ) -> Availability {
        guard case .ready(let status) = state else { return .hidden }
        if let activity, activity.isMutating, action.isMutating {
            return .disabled(reason: Strings.Activity.running(activity))
        }
        if isBlocked(status) && action != .fetch { return .hidden }

        let upstream = status.upstream.flatMap { $0.gone ? nil : $0 }
        let ahead = upstream?.ahead ?? 0
        let behind = upstream?.behind ?? 0
        switch action {
        case .commit:
            if status.changes.isEmpty { return .hidden }
            if selected.isEmpty { return .disabled(reason: Strings.Reason.selectAFile) }
            if message.allSatisfy(\.isWhitespace) { return .disabled(reason: Strings.Reason.writeAMessage) }
            return .enabled
        case .push:
            guard case .branch = status.head else { return .hidden }
            // No upstream, or a gone one: Push publishes the branch (§5.6).
            guard upstream != nil else { return .enabled }
            if behind > 0 { return .disabled(reason: ahead > 0 ? Strings.Reason.mergeFirst : Strings.Reason.pullFirst) }
            return ahead > 0 ? .enabled : .hidden
        case .pull:
            return behind > 0 && ahead == 0 ? .enabled : .hidden
        case .merge:
            guard behind > 0 && ahead > 0 else { return .hidden }
            // Untracked files are fine: git refuses to overwrite them.
            let tracked = status.changes.contains { $0.kind != .untracked }
            return tracked ? .disabled(reason: Strings.Reason.commitOrStashToMerge) : .enabled
        case .stash:
            return status.changes.isEmpty ? .hidden : .enabled
        case .pop:
            return status.stashCount > 0 ? .enabled : .hidden
        case .switchBranch, .fetch:
            return .enabled
        }
    }

    /// What ⌘↩ does (§3.1). With changes, it commits, or does nothing with commit's reason: it
    /// never pushes while there are changes. Without, it pushes when push is enabled. It never
    /// pulls (CEO): when only a pull would help, the reason says to pull with ⇧⌘P (layout §(c)).
    /// Otherwise it does nothing, with push's reason.
    public static func commandReturn(
        state: RepoState, activity: RepoAction?, selected: [Change], message: String
    ) -> CommandReturn {
        func offer(_ action: RepoAction) -> Availability {
            availability(action, state: state, activity: activity, selected: selected, message: message)
        }
        guard case .ready(let status) = state else { return .none(reason: Strings.Reason.nothingToCommitOrPush) }
        // A merge in progress or a conflict: the warning line says why nothing is offered.
        if isBlocked(status), let blocked = warning(state: state) { return .none(reason: blocked) }
        if !status.changes.isEmpty {
            switch offer(.commit) {
            case .enabled: return .commit
            case .disabled(let reason): return .none(reason: reason)
            case .hidden: return .none(reason: Strings.Reason.nothingToCommitOrPush)
            }
        }
        if offer(.pull) == .enabled { return .none(reason: Strings.Reason.nothingToCommitPullWith) }
        switch offer(.push) {
        case .enabled: return .push
        case .disabled(let reason): return .none(reason: reason)
        case .hidden: return .none(reason: Strings.Reason.nothingToCommitOrPush)
        }
    }

    /// The line under the repo's header (§3.1), or nil. Blocking lines come first.
    public static func warning(state: RepoState) -> String? {
        guard case .ready(let status) = state else { return nil }
        if let operation = status.operation { return Strings.Warning.inProgress(operation) }
        if status.changes.contains(where: { $0.kind == .conflicted }) { return Strings.Warning.conflicts }
        if case .detached = status.head { return Strings.Warning.detached }
        if let upstream = status.upstream, upstream.gone {
            return Strings.Warning.upstreamGone(Visible.text(upstream.name))
        }
        return nil
    }

    /// Whether the repo needs the user (§5.11): the sidebar and the Dock badge both use this.
    public static func needsAttention(state: RepoState, problem: Problem?) -> Bool {
        if problem?.action == .fetch { return true }
        switch state {
        case .loading: return false
        case .missing, .needsApproval, .failed: return true
        case .ready(let status):
            if !status.changes.isEmpty || isBlocked(status) { return true }
            // A detached HEAD, or a branch with no commit yet, has nothing to push: alone, they
            // don't count.
            guard case .branch = status.head else { return false }
            guard let upstream = status.upstream else { return true }
            return upstream.gone || upstream.ahead > 0 || upstream.behind > 0
        }
    }

    /// An operation in progress or a conflicted file: only fetch is offered.
    static func isBlocked(_ status: RepoStatus) -> Bool {
        status.operation != nil || status.changes.contains { $0.kind == .conflicted }
    }
}
