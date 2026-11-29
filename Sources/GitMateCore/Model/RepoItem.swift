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
    private let queue: RepoQueue
    /// The model, for what needs the whole list: saving it, and git itself.
    weak var model: AppModel?

    init(id: RepoID, allowedConfig: [String], slots: BackgroundSlots) {
        self.id = id
        name = Visible.text((id.path as NSString).lastPathComponent)
        self.allowedConfig = allowedConfig
        queue = RepoQueue(slots: slots)
    }

    /// The changes that will be committed: every change but those the user unticked.
    public var selectedChanges: [Change] {
        guard case .ready(let status) = state else { return [] }
        return status.changes.filter { !unselected.contains($0.path) }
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

    // MARK: Inside the core

    /// Reads the repo again, in the background (§5.1). A refresh already waiting isn't queued twice.
    func refresh() {
        queue.add(.refresh, user: false) { [weak self] in
            guard let self, let reader = self.model?.reader else { return }
            let result = await reader.refresh(self.id.path, gitDir: self.gitDir, allowed: self.allowedConfig)
            self.gitDir = result.gitDir
            self.extraConfig = result.extraConfig
            self.state = result.state
        }
    }

    /// Returns once its queue is empty: for tests.
    func idle() async {
        await queue.idle()
    }
}
