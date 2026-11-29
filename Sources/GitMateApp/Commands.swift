import AppKit
import GitMateCore
import Observation

/// The repo selected in the sidebar. It belongs to the window, not to the core.
@MainActor
@Observable
final class Selection {
    private(set) var id: RepoID?

    func select(_ id: RepoID?) {
        self.id = id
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

    init(model: AppModel, selection: Selection) {
        self.model = model
        self.selection = selection
    }

    /// The selected repo, if any.
    var selected: RepoItem? {
        model.repos.first { $0.id == selection.id }
    }

    func select(_ id: RepoID?) {
        selection.select(id)
    }

    /// Keeps a repo selected while there are any: the first one when nothing (or a removed
    /// repo) is selected.
    func keepSelection() {
        if selected == nil { select(model.repos.first?.id) }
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
    /// when nil), then selects the first one: added, or already there.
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
