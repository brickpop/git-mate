import Foundation
import Observation

/// One repo in the list: its state, and what it offers (§3, §6).
@MainActor @Observable
public final class RepoItem {
    public let id: RepoID
    /// The folder name, with its parent folder's name in front when two repos share it.
    public internal(set) var name: String
    public private(set) var state: RepoState = .loading
    /// What runs now; nil when idle. An automatic fetch shows as `.fetch`.
    public private(set) var activity: RepoAction?
    /// When a fetch last worked, in this run of the app (§5.2).
    public private(set) var lastFetch: Date?
    /// The user fetched, pulled or pushed this repo once (§5.2). Until then GitMate never
    /// contacts its remote by itself: the header says "Not fetched yet". Saved in `repos.json`.
    public private(set) var fetchedByUser: Bool
    /// The last action that failed (§3.2).
    public private(set) var problem: Problem?
    /// The last 10 commits, newest first (§5.9): read with the status while the repo is selected.
    /// Nil until then; `[]` with no commit yet.
    public private(set) var commits: [Commit]?
    /// The local branches (§5.7), loaded by `loadBranches()` for the menu. They are git's own
    /// names, to pass back to `switchTo(branch:)`: show them `Visible`.
    public private(set) var branches: [String]?
    /// The commit message being written (§3.3).
    public private(set) var draft = Draft(text: "", isDefault: true)
    /// The paths the user unticked (§3.3).
    public private(set) var unselected: Set<String> = []

    /// The extra config lines the user allowed (§4.4), as saved in `repos.json`.
    var allowedConfig: [String]
    /// The extra config lines found by the last refresh, as git has them: what `allow()` saves.
    /// `needsApproval` shows them made `Visible`.
    private var extraConfig: [String] = []
    /// Where its git dir is, once found. In memory only.
    private var gitDir: String?
    /// After an automatic fetch failed, automatic fetches wait until then (§5.2).
    private var fetchPausedUntil: Date?
    /// An automatic fetch is waiting or running: another would only repeat it.
    private var fetchQueued = false
    /// The secret-looking paths already seen, so each starts unticked only once (§3.3).
    private var seenSecrets: Set<String> = []
    /// The sizes of its changes, for the default message; read only while it is selected (§5.10).
    private(set) var sizes: [String: ChangeSize] = [:]
    private let queue: RepoQueue
    /// The model, for what needs the whole list: saving it, and git itself.
    weak var model: AppModel?

    init(id: RepoID, allowedConfig: [String], fetchedByUser: Bool, slots: BackgroundSlots) {
        self.id = id
        name = Visible.text((id.path as NSString).lastPathComponent)
        self.allowedConfig = allowedConfig
        self.fetchedByUser = fetchedByUser
        queue = RepoQueue(slots: slots)
    }

    /// The changes that will be committed: every change but those the user unticked, and never a
    /// conflicted one.
    public var selectedChanges: [Change] {
        guard case .ready(let status) = state else { return [] }
        return SelectionRules.tickable(status.changes).filter { !unselected.contains($0.path) }
    }

    /// What ⌘↩ does now (§3.1).
    public var commandReturn: CommandReturn {
        RepoRules.commandReturn(state: state, activity: activity, selected: selectedChanges, message: draft.text)
    }

    /// The line under the header (§3.1), or nil.
    public var warning: String? { RepoRules.warning(state: state) }

    /// Whether `action` is offered, and if not, why (§3.1).
    public func availability(_ action: RepoAction) -> Availability {
        RepoRules.availability(action, state: state, activity: activity, selected: selectedChanges, message: draft.text)
    }

    /// Whether the repo needs the user (§5.11).
    public var needsAttention: Bool { RepoRules.needsAttention(state: state, problem: problem) }

    /// Trusts the extra config lines the repo has now (§4.4): saves them, then reads the repo.
    /// Does nothing unless the repo needs approval, or while `repos.json` can't be written.
    public func allow() {
        guard case .needsApproval = state, let model, model.canSave else { return }
        allowedConfig = extraConfig
        model.save()
        refresh()
    }

    // MARK: Selection and message (§3.3)

    /// The repo became selected in the window: it is read again, with its change sizes (for the
    /// message) and its recent commits, and fetched when due (§5.2). Moving through the list
    /// fetches each repo at most once every 8 minutes.
    public func select() {
        model?.selected(self)
        refresh()
        // And fetched, when due: the repo being looked at is fresh (§5.2).
        model?.fetchIfDue(self)
    }

    /// Ticks or unticks the file at `path`. A conflicted file can't be ticked.
    public func toggle(_ path: String) {
        guard case .ready(let status) = state, let change = status.changes.first(where: { $0.path == path }),
            change.kind != .conflicted
        else { return }
        if unselected.contains(path) { unselected.remove(path) } else { unselected.insert(path) }
        updateDefaultMessage()
    }

    /// Ticks every file, or none.
    public func selectAll(_ on: Bool) {
        guard case .ready(let status) = state else { return }
        unselected = on ? [] : Set(status.changes.map(\.path))
        updateDefaultMessage()
    }

    /// The user edited the message: from now on it is theirs, even empty, and never rewritten.
    public func editMessage(_ text: String) {
        draft = Draft(text: text, isDefault: false)
    }

    // MARK: Actions (§5.2–§5.6)

    /// Commits the ticked files with the message (§5.5). Returns false, keeping the message, when
    /// it isn't offered or git refused (a hook, signing); `problem` then says why.
    public func commit() async -> Bool {
        guard availability(.commit) == .enabled, let actions = model?.actions else { return false }
        let changes = selectedChanges
        let message = draft.text
        return await withCheckedContinuation { continuation in
            start(.commit) { [id] in
                await actions.commit(id.path, changes: changes, message: message)
            } then: { [weak self] worked in
                if worked, let self, case .ready(let status) = self.state {
                    self.unselected = SelectionRules.afterCommit(unselected: self.unselected, changes: status.changes)
                    self.draft = Draft(text: "", isDefault: true)
                    self.model?.tell(Strings.Done.committed(changes.count))
                }
                continuation.resume(returning: worked)
            }
        }
    }

    /// Pushes the branch; with no upstream, or a gone one, publishes it to origin (§5.6). A push
    /// that fails is followed at once by a fetch, so the repo shows behind or diverged.
    public func push() {
        guard availability(.push) == .enabled, let actions = model?.actions, case .ready(let status) = state,
            case .branch(let branch) = status.head
        else { return }
        let upstream = status.upstream.flatMap { $0.gone ? nil : $0 }
        start(.push) { [weak self, id] in
            let problem = await actions.push(id.path, publish: upstream == nil)
            if problem != nil, await actions.fetch(id.path) == nil { self?.fetched(byUser: true) }
            return problem
        } then: { [weak self] worked in
            guard worked else { return }
            self?.contactedByUser()
            self?.model?.tell(
                upstream.map { Strings.Done.pushed($0.ahead, to: Visible.text($0.name)) }
                    ?? Strings.Done.published(Visible.text(branch)))
        }
    }

    /// Fetch (⌘R), now, whenever the last one was (§5.2). It also ends a pause after a failed
    /// automatic fetch. Offline, a failed fetch sets no `problem`.
    public func fetch() {
        guard availability(.fetch) == .enabled, let actions = model?.actions else { return }
        fetchPausedUntil = nil
        start(.fetch) { [weak self, id] in
            let problem = await actions.fetch(id.path)
            guard let self else { return problem }
            if problem == nil { self.fetched(byUser: true) }
            return self.model?.isOffline == true ? nil : problem
        }
    }

    /// Pull (⇧⌘P): a fetch, then a fast-forward (§5.3).
    public func pull() {
        guard availability(.pull) == .enabled, let actions = model?.actions else { return }
        start(.pull) { [weak self, id] in
            let problem = await actions.pull(id.path)
            if problem == nil { self?.fetched(byUser: true) }
            return problem
        }
    }

    /// Merge: merges the upstream into a clean tree; on conflicts, nothing changes (§5.4).
    public func merge() {
        guard availability(.merge) == .enabled, let actions = model?.actions, case .ready(let status) = state,
            let upstream = status.upstream
        else { return }
        let name = Visible.text(upstream.name)
        start(.merge) { [id] in await actions.merge(id.path, upstream: name) }
    }

    /// Stash: puts every change away, untracked files too (§5.8).
    public func stash() {
        guard availability(.stash) == .enabled, let actions = model?.actions else { return }
        start(.stash) { [id] in await actions.stash(id.path) }
    }

    /// Pop stash: brings back the latest stash (§5.8). On conflicts git keeps the stash, and the
    /// repo shows "Some files have conflicts."
    public func pop() {
        guard availability(.pop) == .enabled, let actions = model?.actions else { return }
        start(.pop) { [id] in await actions.pop(id.path) }
    }

    /// Reads the local branches, for the branch menu (⌘B, §5.7). `now`: the menu is opening, so it
    /// goes ahead of background work, cancelling an automatic fetch, and the menu fills at once.
    /// Otherwise it is a background job, for reading the list ahead when a repo is selected: it
    /// waits its turn and cancels nothing.
    public func loadBranches(now: Bool = true) {
        guard model?.reader != nil else { return }
        queue.add(.branches, user: now) { [weak self] in
            guard let self, let reader = self.model?.reader else { return }
            if let names = await reader.branches(self.id.path) { self.branches = names }
        }
    }

    /// Switches to `branch`, one of `branches` (§5.7); any other name does nothing. git carries
    /// the changes across, or refuses and `problem` says why.
    public func switchTo(branch: String) {
        guard availability(.switchBranch) == .enabled, let actions = model?.actions,
            branches?.contains(branch) == true
        else { return }
        start(.switchBranch) { [id] in await actions.switchTo(id.path, branch: branch) }
    }

    // MARK: Inside the core

    /// Queues an automatic fetch (§5.2) unless the user never fetched this repo, one is waiting
    /// or running, one ran less than `AppModel.fetchAge` ago, or fetches are paused after a
    /// failure. It runs in the background:
    /// it waits behind user actions, a user action cancels it, and it runs only on a repo whose
    /// status was read.
    func fetchIfDue(now: Date) {
        if !fetchedByUser || fetchQueued { return }
        if let fetchPausedUntil, now < fetchPausedUntil { return }
        if let lastFetch, now.timeIntervalSince(lastFetch) < AppModel.fetchAge { return }
        fetchQueued = true
        queue.add(.fetch, user: false, interruptible: true) { [weak self] in
            defer { self?.fetchQueued = false }
            guard let self, let model = self.model, let reader = model.reader, case .ready = self.state else { return }
            self.began(.fetch)
            let result = await reader.fetch(self.id.path, allowed: self.allowedConfig)
            self.ended(.fetch)
            // A user action came first: the next focus or selection tries again.
            if result?.ending == .cancelled { return }
            if let result {
                if result.succeeded {
                    self.fetched(byUser: false)
                    if self.problem?.action == .fetch { self.problem = nil }
                } else if !model.isOffline {
                    self.fetchPausedUntil = model.clock.now.addingTimeInterval(AppModel.fetchPause)
                    // A problem from the user's own action stays until they act again.
                    if self.problem == nil || self.problem?.action == .fetch {
                        self.problem = Problem(action: .fetch, result: result)
                    }
                }
            }
            // Read again: the upstream moved, or the config changed and now needs approval.
            self.refresh()
        }
    }

    /// Going offline: a fetch problem is no longer shown (§3.2).
    func forgetFetchProblem() {
        if problem?.action == .fetch { problem = nil }
    }

    /// A fetch worked; `byUser` when the user started it.
    private func fetched(byUser: Bool) {
        if let model { lastFetch = model.clock.now }
        if byUser { contactedByUser() }
    }

    /// The user's own fetch, pull or push worked: from now on, automatic fetches may contact the
    /// remote (§5.2). Saved at once.
    private func contactedByUser() {
        guard !fetchedByUser else { return }
        fetchedByUser = true
        model?.save()
    }

    /// `action` starts to run: it shows in `activity`, unless another action already does.
    private func began(_ action: RepoAction) {
        if activity == nil { activity = action }
    }

    /// `action` is over: it leaves `activity`, unless another action shows there now.
    private func ended(_ action: RepoAction) {
        if activity == action { activity = nil }
    }

    /// Reads the repo again, in the background (§5.1), then, while it is selected, the sizes of
    /// its changes and its recent commits, in the same job, so they always match the status just
    /// read. Every action ends with a refresh, so commits it adds show at once. A refresh already
    /// waiting isn't queued twice.
    func refresh() {
        queue.add(.refresh, user: false) { [weak self] in
            guard let self, let reader = self.model?.reader else { return }
            let result = await reader.refresh(self.id.path, gitDir: self.gitDir, allowed: self.allowedConfig)
            self.gitDir = result.gitDir
            self.extraConfig = result.extraConfig
            self.apply(result.state)
            guard self.model?.selectedID == self.id, case .ready(let status) = result.state else { return }
            self.sizes = await reader.sizes(self.id.path, status: status)
            self.updateDefaultMessage()
            if let commits = await reader.commits(self.id.path, status: status) { self.commits = commits }
        }
    }

    /// Takes a new state: the selection follows the files (§3.3), and a default message is rewritten.
    private func apply(_ newState: RepoState) {
        state = newState
        if case .ready(let status) = newState {
            (unselected, seenSecrets) = SelectionRules.updated(
                unselected: unselected, seenSecrets: seenSecrets, changes: status.changes)
            sizes = sizes.filter { path, _ in status.changes.contains { $0.path == path } }
        }
        updateDefaultMessage()
    }

    /// While the message is GitMate's, it follows the ticked files (§5.10).
    private func updateDefaultMessage() {
        guard draft.isDefault else { return }
        draft.text = CommitMessage.standard(for: selectedChanges, sizes: sizes)
    }

    /// Queues a user action ahead of background work. A mutating action shows in `activity` at
    /// once, so a second ⌘↩ while a hook runs does nothing; a fetch only when nothing else shows
    /// there. `problem` is cleared now and set if `work` fails; then `then` gets whether it
    /// worked, and the repo is read again.
    private func start(
        _ action: RepoAction, _ work: @escaping @MainActor () async -> Problem?,
        then: @escaping @MainActor (Bool) -> Void = { _ in }
    ) {
        problem = nil
        if action.isMutating { activity = action } else { began(action) }
        queue.add(.action(action), user: true) { [weak self] in
            self?.began(action)
            let failure = await work()
            guard let self else { return }
            self.ended(action)
            self.problem = failure
            then(failure == nil)
            self.refresh()
        }
    }

    /// Returns once its queue is empty: for tests.
    func idle() async {
        await queue.idle()
    }
}
