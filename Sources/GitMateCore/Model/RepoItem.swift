import Foundation
import Observation

/// One repo in the list: its state, and what it offers (§3, §6).
@MainActor @Observable
public final class RepoItem {
    public let id: RepoID
    /// The folder name, with its parent folder's name in front when two repos share it.
    public internal(set) var name: String
    public private(set) var state: RepoState = .loading
    /// What runs now; nil when idle.
    public private(set) var activity: RepoAction?
    /// The last action that failed (§3.2).
    public private(set) var problem: Problem?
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
    /// The secret-looking paths already seen, so each starts unticked only once (§3.3).
    private var seenSecrets: Set<String> = []
    /// The sizes of its changes, for the default message; read only while it is selected (§5.10).
    private(set) var sizes: [String: ChangeSize] = [:]
    private let queue: RepoQueue
    /// The model, for what needs the whole list: saving it, and git itself.
    weak var model: AppModel?

    init(id: RepoID, allowedConfig: [String], slots: BackgroundSlots) {
        self.id = id
        name = Visible.text((id.path as NSString).lastPathComponent)
        self.allowedConfig = allowedConfig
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

    /// The repo became selected in the window: it is read again, with its change sizes, for the
    /// message.
    public func select() {
        model?.selected(self)
        refresh()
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

    // MARK: Actions (§5.5, §5.6)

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
        start(.push) { [id] in
            let problem = await actions.push(id.path, publish: upstream == nil)
            if problem != nil { await actions.fetch(id.path) }
            return problem
        } then: { [weak self] worked in
            guard worked else { return }
            self?.model?.tell(
                upstream.map { Strings.Done.pushed($0.ahead, to: Visible.text($0.name)) }
                    ?? Strings.Done.published(Visible.text(branch)))
        }
    }

    // MARK: Inside the core

    /// Reads the repo again, in the background (§5.1), then, while it is selected, the sizes of
    /// its changes, in the same job, so they always match the status just read. A refresh
    /// already waiting isn't queued twice.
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

    /// Queues a user action ahead of background work. `activity` is set at once, so a second
    /// ⌘↩ while a hook runs does nothing. `problem` is cleared now and set if `work` fails; then
    /// `then` gets whether it worked, and the repo is read again.
    private func start(
        _ action: RepoAction, _ work: @escaping @MainActor () async -> Problem?,
        then: @escaping @MainActor (Bool) -> Void
    ) {
        problem = nil
        activity = action
        queue.add(.action(action), user: true) { [weak self] in
            let failure = await work()
            guard let self else { return }
            self.activity = nil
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
