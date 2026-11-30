import struct Foundation.Date
import typealias Foundation.TimeInterval

/// What the window shows for a repo, worked out from its state: the sidebar row, the lines and
/// button titles of the repo view, and the hint bar. Pure functions, so the views hold no rules
/// of their own and every case is tested on Linux.
public enum RepoPresentation {
    /// The sidebar row of a repo (layout › Repo list), apart from its name.
    public struct Row: Equatable, Sendable {
        /// The second line: the branch, or why the repo needs a look ("folder missing").
        public let subtitle: String
        /// The native count badge; 0 hides it.
        public let changeCount: Int
        /// "↑2", "↓3" or "↑1 ↓2" under the badge; nil when in sync.
        public let aheadBehind: String?
        /// At most one status glyph on the right.
        public let glyph: Glyph?
        /// What VoiceOver reads for the whole row: "git-mate, main, 5 changes, 2 to push".
        public let accessibilityLabel: String
        /// The row shows that the repo needs a look: a badge, ahead/behind, "not pushed yet", or a
        /// ⚠ or ⓧ (also while a spinner covers it). Tests check it equals `RepoItem.needsAttention`.
        let showsAttention: Bool
    }

    /// The row's status glyph.
    public enum Glyph: Equatable, Sendable {
        /// A spinner: git runs for this repo now.
        case busy
        /// Amber ⚠: diverged, or a merge or rebase in progress.
        case warning
        /// Red ⓧ: the folder is missing, the status can't be read, it needs approval, or a fetch failed.
        case error
    }

    public static func row(
        name: String, state: RepoState, activity: RepoAction?, problem: Problem?
    ) -> Row {
        var subtitle = ""
        var changeCount = 0
        var aheadBehind: String?
        var glyph: Glyph?
        var notPushed = false
        var spoken = [name]

        switch state {
        case .loading:
            break
        case .missing:
            subtitle = Strings.Sidebar.folderMissing
            glyph = .error
        case .needsApproval:
            subtitle = Strings.Sidebar.needsApproval
            glyph = .error
        case .failed(let problem):
            subtitle = problem.summary
            glyph = .error
        case .ready(let status):
            subtitle = branchName(status.head)
            spoken.append(subtitle)
            changeCount = status.changes.count
            if changeCount > 0 { spoken.append(Strings.Sidebar.changes(changeCount)) }
            // A branch with no commit yet has nothing to push.
            if case .branch = status.head, status.upstream == nil || status.upstream?.gone == true {
                notPushed = true
                subtitle += Strings.Sidebar.notPushedSuffix
                spoken.append(Strings.Sidebar.notPushed)
            }
            if let upstream = status.upstream {
                aheadBehind = aheadBehindText(ahead: upstream.ahead, behind: upstream.behind)
                if upstream.ahead > 0 { spoken.append(Strings.Sidebar.toPush(upstream.ahead)) }
                if upstream.behind > 0 { spoken.append(Strings.Sidebar.toPull(upstream.behind)) }
                if upstream.ahead > 0 && upstream.behind > 0 { glyph = .warning }
            }
            if status.operation != nil || status.changes.contains(where: { $0.kind == .conflicted }) {
                glyph = .warning
            }
        }
        // A failed fetch is the one action problem the sidebar shows, unless the state already
        // says what is wrong.
        if problem?.action == .fetch && glyph != .error {
            subtitle = Strings.Sidebar.fetchFailed
            spoken.append(subtitle)
            glyph = .error
        }
        let showsAttention = changeCount > 0 || aheadBehind != nil || notPushed || glyph != nil
        if activity != nil { glyph = .busy }
        if !subtitle.isEmpty && spoken.count == 1 { spoken.append(subtitle) }
        return Row(
            subtitle: subtitle, changeCount: changeCount, aheadBehind: aheadBehind, glyph: glyph,
            accessibilityLabel: spoken.joined(separator: ", "), showsAttention: showsAttention)
    }

    /// The branch as the header and the sidebar show it; "No branch (a1b2c3d)" on a detached HEAD.
    public static func branchName(_ head: Head) -> String {
        switch head {
        case .branch(let name), .unborn(let name): Visible.text(name)
        case .detached(let oid): Strings.RepoView.detached(String(oid.prefix(7)))
        }
    }

    /// "↑2", "↓3", "↑1 ↓2", or nil when both are 0.
    public static func aheadBehindText(ahead: Int, behind: Int) -> String? {
        let parts = [ahead > 0 ? "↑\(ahead)" : nil, behind > 0 ? "↓\(behind)" : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// The line in place of the file list when there is nothing to commit.
    public static func noChangesLine(_ status: RepoStatus) -> String {
        guard case .branch = status.head else {
            if case .unborn = status.head { return Strings.RepoView.noCommitsYet }
            return Strings.RepoView.noChanges
        }
        guard let upstream = status.upstream, !upstream.gone else { return Strings.RepoView.notOnOrigin }
        if upstream.behind > 0 { return Strings.RepoView.noLocalChanges }
        if upstream.ahead > 0 { return Strings.RepoView.notPushedYet(upstream.ahead) }
        return Strings.RepoView.allPushed
    }

    /// The notice above the content while the branch is behind or has diverged; nil otherwise.
    public static func syncNotice(_ status: RepoStatus) -> SyncNotice? {
        guard case .branch = status.head, let upstream = status.upstream, upstream.behind > 0 else {
            return nil
        }
        let branch = branchName(status.head)
        let upstreamName = Visible.text(upstream.name)
        if upstream.ahead > 0 {
            return SyncNotice(
                isDiverged: true,
                text: Strings.RepoView.diverged(
                    branch: branch, upstream: upstreamName, ahead: upstream.ahead, behind: upstream.behind),
                detail: nil)
        }
        return SyncNotice(
            isDiverged: false, text: Strings.RepoView.behind(upstream.behind, upstream: upstreamName),
            detail: status.changes.isEmpty ? nil : Strings.RepoView.pullBeforeCommit)
    }

    /// See `syncNotice(_:)`.
    public struct SyncNotice: Equatable, Sendable {
        /// Diverged (warn colour, Merge and Open in Terminal), or only behind (Pull).
        public let isDiverged: Bool
        public let text: String
        public let detail: String?
    }

    /// A changed file's path as the file list shows it: its folder (with the trailing slash, or
    /// empty) and its file name, made `Visible`. The path itself stays as git gave it.
    public static func pathParts(_ path: String) -> (folder: String, file: String) {
        guard let slash = path.lastIndex(of: "/") else { return ("", Visible.text(path)) }
        return (Visible.text(String(path[...slash])), Visible.text(String(path[path.index(after: slash)...])))
    }

    /// A repo's folder as the header shows it, with `~` for the home folder, made `Visible`.
    public static func folderPath(_ path: String, home: String) -> String {
        let shown = path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : Substring(path)
        return Visible.text(String(shown))
    }

    /// The status letter in a changed file's chip.
    public static func letter(_ kind: ChangeKind) -> String {
        switch kind {
        case .added: "A"
        case .modified: "M"
        case .deleted: "D"
        case .renamed: "R"
        case .typeChanged: "T"
        case .untracked: "?"
        case .conflicted: "U"
        case .submodule: "S"
        }
    }

    /// The notice's first line for a failed action: "Couldn't fetch: <git's line>". GitMate's own
    /// sentence, for a problem that offers the terminal, is shown as it is.
    public static func problemLine(_ problem: Problem) -> String {
        guard let action = problem.action, !problem.offersTerminal else { return problem.summary }
        return Strings.Problems.failed(action) + problem.summary
    }

    /// How many of the files that can be ticked are ticked (a conflicted file can't be): for
    /// Select all and the Commit button.
    public static func ticks(selected: [Change], changes: [Change]) -> (ticked: Int, of: Int) {
        (selected.count, SelectionRules.tickable(changes).count)
    }

    /// The Commit button: "Commit 5 files" with every file ticked, "Commit 3 of 5 files" with
    /// some, "Commit" with none. `total` counts the files that can be ticked.
    public static func commitTitle(selected: Int, of total: Int) -> String {
        if selected == 0 { return Strings.Actions.commit }
        return selected == total ? Strings.Actions.commit(selected) : Strings.Actions.commit(selected, of: total)
    }

    /// The Push button: "Push 2 commits", "Push to origin" with no upstream or a gone one, or,
    /// greyed out, its reason ("Pull first").
    public static func pushTitle(_ status: RepoStatus, _ availability: Availability) -> String {
        if let reason = availability.reason { return reason }
        guard let upstream = status.upstream, !upstream.gone else { return Strings.Actions.pushToOrigin }
        return Strings.Actions.push(upstream.ahead)
    }

    /// The Repository menu's Push item: "Push to origin" when it publishes (layout §(c)).
    public static func pushMenuTitle(_ state: RepoState) -> String {
        guard case .ready(let status) = state, case .branch = status.head,
            status.upstream == nil || status.upstream?.gone == true
        else { return Strings.Menu.push }
        return Strings.Actions.pushToOrigin
    }

    /// The hint bar for a repo (layout §(c)), the main action first: ⌘↩ when it commits (also
    /// while commit is greyed out, so ⌘↩ can say why) or pushes, ⇧⌘P when pull is offered, ⌘T
    /// when diverged, then ⌘R and ⌘B. With no main action, Add Repo too. A repo whose status
    /// isn't read gets Terminal, Finder and Add Repo.
    public static func hints(
        availability: (RepoAction) -> Availability, commandReturn: CommandReturn
    ) -> [Hint] {
        var hints: [Hint] = []
        if commandReturn == .commit || availability(.commit) != .hidden {
            hints.append(Strings.Hints.commit)
        } else if commandReturn == .push {
            hints.append(Strings.Hints.push)
        }
        if availability(.pull) == .enabled { hints.append(Strings.Hints.pull) }
        if availability(.merge) != .hidden { hints.append(Strings.Hints.terminal) }
        guard availability(.fetch) != .hidden else { return Strings.Hints.repo }
        let hasMainAction = !hints.isEmpty
        hints.append(Strings.Hints.fetch)
        if availability(.switchBranch) != .hidden { hints.append(Strings.Hints.branch) }
        return hasMainAction ? hints : hints + [Strings.Hints.addRepo]
    }

    /// The Pop stash button: "Pop stash (2)" with more than one stash.
    public static func popTitle(stashCount: Int) -> String {
        stashCount > 1 ? Strings.Actions.popStash(stashCount) : Strings.Actions.popStash
    }

    /// The Repository menu's item, in title case as menus are: "Pop Stash (2)".
    public static func popMenuTitle(stashCount: Int) -> String {
        stashCount > 1 ? Strings.Menu.popStash(stashCount) : Strings.Menu.popStash
    }

    /// How long ago `date` was, for the recent commits and the fetched line: "just now",
    /// "2 min ago", "3 h ago", "2 days ago", rounded down.
    public static func age(of date: Date, now: Date) -> String {
        let minutes = Int(max(0, now.timeIntervalSince(date)) / 60)
        if minutes < 1 { return Strings.Age.justNow }
        if minutes < 60 { return Strings.Age.minutes(minutes) }
        if minutes < 24 * 60 { return Strings.Age.hours(minutes / 60) }
        return Strings.Age.days(minutes / (24 * 60))
    }

    /// The line under the header's Fetch button: "Not fetched yet" until the user fetches, pulls
    /// or pushes the repo by hand (it isn't fetched automatically before that, §5.2); then
    /// "Fetched just now", "Fetched 2 min ago", "Fetched 3 h ago", "Fetched 2 days ago"; nil
    /// before the first fetch of this run.
    public static func fetchedLine(lastFetch: Date?, fetchedByUser: Bool, now: Date) -> String? {
        guard fetchedByUser else { return Strings.Fetch.notYet }
        guard let lastFetch else { return nil }
        return Strings.Fetch.fetched(age(of: lastFetch, now: now))
    }
}

/// One keyboard hint in the footer: its keycaps and what they do, e.g. ["⌘", "T"] "terminal".
public struct Hint: Equatable, Sendable {
    /// One string per keycap.
    public let keys: [String]
    public let label: String

    public init(keys: [String], label: String) {
        self.keys = keys
        self.label = label
    }
}

extension Availability {
    /// Why the action is greyed out; nil when it is enabled or hidden.
    public var reason: String? {
        if case .disabled(let reason) = self { return reason }
        return nil
    }
}
