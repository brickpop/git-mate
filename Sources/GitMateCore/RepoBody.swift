/// What the repo view's body shows (repo view v2): nothing while the repo loads, a simple block
/// when there is nothing to commit, or a form when there is. Pure functions of the repo's state,
/// derived from `availability`, `warning` and `problem`, so every case is tested on Linux.
extension RepoPresentation {
    public enum Body: Equatable, Sendable {
        /// The repo is loading: the body stays empty.
        case empty
        /// Nothing to commit: a description, one main button and text links, centered.
        case simple(SimpleBlock)
        /// Changes to commit: an optional status line, the files, the message, and a footer with
        /// these links on its left and Commit on its right.
        case form(status: StatusLine?, footerLinks: [Control])
    }

    /// The simple block: a description, a main button, and links under it.
    public struct SimpleBlock: Equatable, Sendable {
        public let description: String
        public let tone: Tone
        public let main: Control?
        /// The main button is accent-filled: it moves the repo forward. Otherwise it is secondary.
        public let mainIsAccent: Bool
        public let links: [Control]
        /// The config lines to approve, listed under the block (needs approval).
        public let configKeys: [String]
        /// A line that blocks nothing (detached, a gone upstream), in warn, above the description,
        /// which then says the state, in secondary. The main button follows the state.
        public var warning: String? = nil
    }

    /// One line above the files in form mode, with an icon and links on its right.
    public struct StatusLine: Equatable, Sendable {
        public let kind: StatusKind
        public let text: String
        public let links: [Control]
    }

    /// What a status line is about, for its icon and colour.
    public enum StatusKind: Equatable, Sendable {
        /// New commits on the remote: ↓, secondary.
        case behind
        /// Commits not pushed yet: ↑, secondary.
        case ahead
        /// ⚠ in warn: diverged, detached, a gone upstream.
        case warning
        /// ⓧ in red: the last action failed.
        case failed
    }

    /// A description's colour: secondary, warn, or red with ⓧ.
    public enum Tone: Equatable, Sendable {
        case normal, warning, error
    }

    /// A button or text link of the body: what it does, its title, its keycap, and whether it is
    /// offered now (greyed out with the reason when not).
    public struct Control: Equatable, Sendable {
        public let action: Action
        public let title: String
        public let key: String?
        public let availability: Availability

        public init(_ action: Action, _ title: String, key: String? = nil, availability: Availability = .enabled) {
            self.action = action
            self.title = title
            self.key = key
            self.availability = availability
        }
    }

    /// What a control does when pressed.
    public enum Action: Equatable, Sendable {
        case commit, push, pull, merge, fetch, stash, pop
        case locate, allow, openInTerminal, removeFromList
        /// Shows the problem's whole output, in a popover.
        case details
    }

    /// The body for a repo in `state`. `availability` is the repo's own (`RepoItem.availability`).
    public static func body(
        state: RepoState, problem: Problem?, fetchedByUser: Bool, availability: (RepoAction) -> Availability
    ) -> Body {
        let terminal = Control(.openInTerminal, Strings.Menu.openInTerminal, key: Strings.Keys.terminal)
        switch state {
        case .loading:
            return .empty
        case .missing:
            return .simple(
                SimpleBlock(
                    description: Strings.RepoView.missing, tone: .error, main: Control(.locate, Strings.Actions.locate),
                    mainIsAccent: true, links: [Control(.removeFromList, Strings.Menu.removeRepo)], configKeys: []))
        case .needsApproval(let keys):
            // Allow is secondary and never focused: a stray key must not trust these settings.
            return .simple(
                SimpleBlock(
                    description: Strings.RepoView.needsApproval, tone: .error,
                    main: Control(.allow, Strings.Actions.allow), mainIsAccent: false,
                    links: [Control(.openInTerminal, Strings.Menu.openInTerminal)], configKeys: keys))
        case .failed(let failure):
            return .simple(
                SimpleBlock(
                    description: failure.summary, tone: .error, main: terminal, mainIsAccent: true,
                    links: failure.details.isEmpty ? [] : [Control(.details, Strings.Actions.details)], configKeys: []))
        case .ready(let status):
            if RepoRules.isBlocked(status), let blocked = RepoRules.warning(state: state) {
                return .simple(
                    SimpleBlock(
                        description: blocked, tone: .error, main: terminal, mainIsAccent: true, links: [],
                        configKeys: []))
            }
            if !status.changes.isEmpty && availability(.commit) != .hidden {
                return .form(
                    status: statusLine(status, state: state, problem: problem, availability: availability),
                    footerLinks: stashLinks(status, availability: availability))
            }
            return .simple(
                simpleBlock(
                    status, state: state, problem: problem, fetchedByUser: fetchedByUser, availability: availability))
        }
    }

    /// Nothing to commit: Pull when behind, Merge when diverged, Push when ahead, else Fetch. A
    /// failed action (but a fetch, shown on the sync control) takes the description, in red, and
    /// the main button stays, to try again; one that offers the terminal gets Open in Terminal.
    private static func simpleBlock(
        _ status: RepoStatus, state: RepoState, problem: Problem?, fetchedByUser: Bool,
        availability: (RepoAction) -> Availability
    ) -> SimpleBlock {
        let branch = branchName(status.head)
        let upstream = status.upstream.flatMap { $0.gone ? nil : $0 }
        let upstreamName = upstream.map { Visible.text($0.name) } ?? ""
        var description: String
        var tone = Tone.normal
        var main: Control
        var accent = true
        var links: [Control] = []

        let pull = availability(.pull)
        let merge = availability(.merge)
        let push = availability(.push)
        if pull != .hidden, let upstream {
            description = Strings.RepoView.behind(upstream.behind, upstream: upstreamName)
            main = Control(.pull, Strings.Menu.pull, key: Strings.Keys.pull, availability: pull)
        } else if merge != .hidden, let upstream {
            // Merge is secondary, with no keycap, and never focused: a stray Space must not make a
            // merge commit.
            description = Strings.RepoView.diverged(
                branch: branch, upstream: upstreamName, ahead: upstream.ahead, behind: upstream.behind)
            tone = .warning
            main = Control(.merge, Strings.Menu.merge, availability: merge)
            accent = false
            links.append(Control(.openInTerminal, Strings.Menu.openInTerminal))
        } else if push != .hidden {
            description =
                upstream.map { Strings.RepoView.notPushed($0.ahead) } ?? Strings.RepoView.notOnOrigin(branch)
            main = Control(.push, pushTitle(status), key: Strings.Keys.commandReturn, availability: push)
        } else {
            let fetch = Control(.fetch, Strings.Menu.fetch, key: Strings.Keys.fetch, availability: availability(.fetch))
            main = fetch
            if !fetchedByUser {
                description = Strings.RepoView.notFetchedYet
            } else {
                // Clean: nothing needs doing, so Fetch is secondary.
                accent = false
                // Detached, nothing can be "pushed": it only has nothing to commit.
                description =
                    switch status.head {
                    case .unborn: Strings.RepoView.noCommitsYet
                    case .detached: Strings.RepoView.nothingToCommit
                    case .branch: Strings.RepoView.allPushed
                    }
            }
        }
        // A line that blocks nothing (detached, a gone upstream) goes above the state's own text.
        // Diverged says it in warn already.
        let warning = tone == .normal ? RepoRules.warning(state: state) : nil
        links += stashLinks(status, availability: availability)

        if let problem, problem.action != .fetch {
            description = problemLine(problem)
            tone = .error
            if problem.offersTerminal {
                main = Control(.openInTerminal, Strings.Menu.openInTerminal, key: Strings.Keys.terminal)
                accent = true
            }
            if !problem.details.isEmpty { links.insert(Control(.details, Strings.Actions.details), at: 0) }
        }
        return SimpleBlock(
            description: description, tone: tone, main: main, mainIsAccent: accent, links: links, configKeys: [],
            warning: warning)
    }

    /// The form's status line: the last failed action first, then what the remote needs, then a
    /// line that blocks nothing; nil when there is nothing to say.
    private static func statusLine(
        _ status: RepoStatus, state: RepoState, problem: Problem?, availability: (RepoAction) -> Availability
    ) -> StatusLine? {
        if let problem, problem.action != .fetch {
            var links: [Control] = []
            if !problem.details.isEmpty { links.append(Control(.details, Strings.Actions.details)) }
            if problem.offersTerminal { links.append(Control(.openInTerminal, Strings.Menu.openInTerminal)) }
            return StatusLine(kind: .failed, text: problemLine(problem), links: links)
        }
        let branch = branchName(status.head)
        let upstream = status.upstream.flatMap { $0.gone ? nil : $0 }
        let upstreamName = upstream.map { Visible.text($0.name) } ?? ""
        let pull = availability(.pull)
        if pull != .hidden, let upstream {
            return StatusLine(
                kind: .behind,
                text: Strings.RepoView.behind(upstream.behind, upstream: upstreamName) + " "
                    + Strings.RepoView.pullBeforeCommit,
                links: [Control(.pull, Strings.Menu.pull, key: Strings.Keys.pull, availability: pull)])
        }
        let merge = availability(.merge)
        if merge != .hidden, let upstream {
            // With only untracked files, Merge is possible now; with tracked changes, it waits.
            guard merge == .enabled else {
                return StatusLine(
                    kind: .warning, text: Strings.RepoView.divergedCommitFirst(branch: branch, upstream: upstreamName),
                    links: [Control(.openInTerminal, Strings.Menu.openInTerminal)])
            }
            return StatusLine(
                kind: .warning,
                text: Strings.RepoView.diverged(
                    branch: branch, upstream: upstreamName, ahead: upstream.ahead, behind: upstream.behind),
                links: [Control(.merge, Strings.Menu.merge), Control(.openInTerminal, Strings.Menu.openInTerminal)])
        }
        let push = availability(.push)
        let pushLinks =
            push == .hidden
            ? []
            : [Control(.push, pushMenuTitle(state), key: Strings.Keys.push, availability: push)]
        // A line that blocks nothing (detached, a gone upstream) comes before "not pushed yet".
        if let warning = RepoRules.warning(state: state) {
            return StatusLine(kind: .warning, text: warning, links: pushLinks)
        }
        guard !pushLinks.isEmpty else { return nil }
        return StatusLine(
            kind: .ahead,
            text: upstream.map { Strings.RepoView.notPushed($0.ahead) } ?? Strings.RepoView.notOnOrigin(branch),
            links: pushLinks)
    }

    /// The sync control's tooltip and VoiceOver hint: with no upstream, or a gone one, it says why
    /// there are no digits.
    public static func syncHelp(_ status: RepoStatus) -> String {
        guard case .branch = status.head else { return Strings.Fetch.help }
        guard let upstream = status.upstream else { return Strings.Fetch.notPushedHelp }
        return upstream.gone ? Strings.Fetch.goneHelp : Strings.Fetch.help
    }

    /// Stash and Pop stash, as text links, when they are offered.
    private static func stashLinks(_ status: RepoStatus, availability: (RepoAction) -> Availability) -> [Control] {
        var links: [Control] = []
        let stash = availability(.stash)
        if stash != .hidden { links.append(Control(.stash, Strings.Actions.stash, availability: stash)) }
        let pop = availability(.pop)
        if pop != .hidden {
            links.append(Control(.pop, popTitle(stashCount: status.stashCount), availability: pop))
        }
        return links
    }
}
