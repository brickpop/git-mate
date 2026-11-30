import AppKit
import GitMateCore
import Observation

/// The window's own state, not the core's: the repo selected in the sidebar, where keyboard focus
/// is and is asked to go, whether Recent commits is open, and why ⌘↩ did nothing.
@MainActor
@Observable
final class Selection {
    private(set) var id: RepoID?
    /// Where focus is asked to go: the message field (↩ in the sidebar, closing Recent commits) or
    /// the sidebar (Esc in the field, the field going away). The view that takes it clears it.
    var focusRequest: FocusTarget?
    /// The message field has keyboard focus, for the hint bar.
    var messageHasFocus = false
    /// Recent commits covers the body. It starts closed, and selecting a repo closes it.
    private(set) var showsCommits = false
    /// The message field had focus when Recent commits opened, so closing it goes back there.
    private var messageHadFocus = false
    /// Why ⌘↩ did nothing, for the hint bar to show for a moment.
    private(set) var reason: Notice?

    enum FocusTarget {
        case message, sidebar
    }

    /// Selecting a repo leaves focus where it is, in the sidebar, and closes Recent commits.
    func select(_ id: RepoID?) {
        self.id = id
        showsCommits = false
        focusRequest = nil
    }

    func openCommits() {
        messageHadFocus = messageHasFocus
        showsCommits = true
    }

    /// Closes Recent commits; focus goes back to the message field if it was there, else to the
    /// sidebar.
    func closeCommits() {
        showsCommits = false
        focusRequest = messageHadFocus ? .message : .sidebar
    }

    /// Where focus is, for the hint bar.
    var hintFocus: RepoPresentation.HintFocus {
        if showsCommits { return .commits }
        return messageHasFocus ? .message : .list
    }

    func say(_ text: String) {
        reason = Notice(id: (reason?.id ?? 0) + 1, text: text)
    }
}

/// What the user can ask for from the menus, the toolbar, the sidebar and the repo view, in
/// one place. The macOS-only parts (pickers, Finder, Terminal, the Remove question) live here;
/// everything else is a call on the model.
@MainActor
final class Commands {
    let model: AppModel
    let selection: Selection
    /// The main window, for sheets.
    weak var window: NSWindow?
    /// The selected repo's branch selector, for the branch menu to pop up under.
    weak var branchSelector: NSView?

    init(model: AppModel, selection: Selection) {
        self.model = model
        self.selection = selection
    }

    /// The selected repo, if any.
    var selected: RepoItem? {
        model.repos.first { $0.id == selection.id }
    }

    /// Selects a repo, which then reads its change sizes for the default message. Focus stays
    /// where it is.
    func select(_ id: RepoID?) {
        selection.select(id)
        selected?.select()
    }

    /// Keeps a repo selected while there are any: the first one when nothing (or a removed
    /// repo) is selected.
    func keepSelection() {
        if selected == nil { select(model.repos.first?.id) }
    }

    // MARK: Commit and push

    /// ⌘↩: commits, or pushes, as the core says; otherwise the hint bar says why. Never pulls.
    func commitOrPush(_ item: RepoItem) {
        switch item.commandReturn {
        case .commit: commit(item)
        case .push: item.push()
        case .none(let reason): selection.say(reason)
        }
    }

    /// The branch menu (the selector, ⌘B), under the selector; a beep when switching isn't offered.
    func showBranchMenu(_ item: RepoItem) {
        guard item.availability(.switchBranch) == .enabled, let selector = branchSelector, selector.window != nil else {
            NSSound.beep()
            return
        }
        BranchMenu.show(for: item, under: selector)
    }

    /// Commits the ticked files. A failed commit keeps the message and shows the problem.
    func commit(_ item: RepoItem) {
        Task { _ = await item.commit() }
    }

    /// Runs one of the body's buttons or links, a menu item or the sync control. Push, Pull and
    /// Fetch close Recent commits first, so you see what happens; the others are only on screen,
    /// or in the menu, while it is closed.
    func perform(_ action: RepoPresentation.Action, on item: RepoItem) {
        switch action {
        case .push, .pull, .fetch:
            if selection.showsCommits { selection.closeCommits() }
        default:
            break
        }
        switch action {
        case .commit: commit(item)
        case .push: item.push()
        case .pull: item.pull()
        case .merge: item.merge()
        case .fetch: item.fetch()
        case .stash: item.stash()
        case .pop: item.pop()
        case .locate: locate(item)
        case .allow: item.allow()
        case .openInTerminal: openInTerminal(item)
        case .removeFromList: remove(item)
        // The view shows the popover itself.
        case .details: break
        }
    }

    // MARK: Recent commits and focus

    /// Opens or closes Recent commits (⌘Y, a click on its box or its header).
    func toggleCommits() {
        if selection.showsCommits { selection.closeCommits() } else { selection.openCommits() }
    }

    /// ↩ in the sidebar: focus moves to the message field, when the repo has one.
    func focusMessage() -> Bool {
        // Recent commits covers the body: there is no field to go to.
        guard !selection.showsCommits, let item = selected, case .form = body(of: item) else { return false }
        selection.focusRequest = .message
        return true
    }

    /// What the selected repo's body shows now.
    func body(of item: RepoItem) -> RepoPresentation.Body {
        RepoPresentation.body(
            state: item.state, problem: item.problem, fetchedByUser: item.fetchedByUser,
            availability: { item.availability($0) })
    }

    // MARK: Adding repos

    /// Add Repo… (⌘O and the toolbar's +): the folder picker, several folders allowed.
    func addWithPicker() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = Strings.Dialogs.addMessage
        panel.prompt = Strings.Actions.add
        Task {
            guard await run(panel) else { return }
            add(panel.urls)
        }
    }

    /// Adds folders from the picker, a drop or the Dock icon, at `index` in the list (the end
    /// when nil), then selects the first one, added or already there.
    func add(_ folders: [URL], at index: Int? = nil) {
        guard !folders.isEmpty else { return }
        Task {
            let ids = await model.add(folders, at: index)
            if let first = ids.first { select(first) }
        }
    }

    /// Adds the folders dragged onto the window.
    func add(_ providers: [NSItemProvider], at index: Int? = nil) {
        Task {
            let folders = await DroppedFolders.urls(from: providers)
            add(folders, at: index)
        }
    }

    // MARK: One repo

    /// Locate… on a missing repo: the picker, one folder, then the core checks it.
    func locate(_ item: RepoItem) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = Strings.Dialogs.locateMessage(item.name)
        let id = item.id
        Task {
            guard await run(panel), let folder = panel.url else { return }
            if let located = await model.relocate(id, to: folder) { select(located) }
        }
    }

    /// Remove from List (⌘⌫ and the sidebar's menu), after asking. Selects the next repo.
    func remove(_ item: RepoItem) {
        let alert = NSAlert()
        alert.messageText = Strings.Dialogs.removeTitle(item.name)
        alert.informativeText = Strings.Dialogs.removeText
        alert.addButton(withTitle: Strings.Actions.remove)
        alert.addButton(withTitle: Strings.Actions.cancel)
        let id = item.id
        guard let window else { return }
        Task {
            guard await alert.beginSheetModal(for: window) == .alertFirstButtonReturn else { return }
            let index = model.repos.firstIndex { $0.id == id }
            model.remove(id)
            if selection.id == id {
                let next = index.flatMap { model.repos.indices.contains($0) ? $0 : model.repos.indices.last }
                select(next.map { model.repos[$0].id })
            }
        }
    }

    /// Show in Finder (⇧⌘R): reveals the folder, never opens it.
    func showInFinder(_ item: RepoItem) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.id.path)])
    }

    /// Open in Terminal (⌘T): a Terminal window in the repo's folder. Only for a real directory,
    /// never a link or a file, since Terminal runs `.command` files it is given (Scan F8).
    func openInTerminal(_ item: RepoItem) {
        guard isRealDirectory(item.id.path),
            let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
        else {
            NSSound.beep()
            return
        }
        let folder = URL(fileURLWithPath: item.id.path, isDirectory: true)
        Task {
            do {
                _ = try await NSWorkspace.shared.open(
                    [folder], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
            } catch {
                _ = NSApp.presentError(error)
            }
        }
    }

    /// Whether Open in Terminal and Show in Finder have a folder to work on.
    func hasFolder(_ item: RepoItem) -> Bool {
        item.state != .missing
    }

    // MARK: Helpers

    /// Shows a picker as a sheet on the window; true when the user chose.
    private func run(_ panel: NSOpenPanel) async -> Bool {
        guard let window else { return panel.runModal() == .OK }
        return await panel.beginSheetModal(for: window) == .OK
    }

    /// A directory itself, not a link to one (the attributes of a link are the link's own).
    private func isRealDirectory(_ path: String) -> Bool {
        let type = (try? FileManager.default.attributesOfItem(atPath: path))?[.type] as? FileAttributeType
        return type == .typeDirectory
    }
}
