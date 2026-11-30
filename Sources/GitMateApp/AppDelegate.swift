import AppKit
import GitMateCore
import SwiftUI

/// Builds the app at launch (the model, the main menu, the window, the Dock badge) and answers
/// the menu items, the Dock icon and folders dropped on it.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    private var commands: Commands?
    private var window: NSWindow?
    /// Folders dropped on the Dock icon to launch GitMate, which arrive before the model exists.
    private var pendingFolders: [URL] = []
    private var keyObserver: NSObjectProtocol?
    private var keyMonitor: Any?
    private var network: NetworkMonitor?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make(view: self)
        let model = AppModel(ports: Self.ports())
        let commands = Commands(model: model, selection: Selection())
        self.commands = commands
        // The Dock badge counts the repos that need attention; it is hidden at 0.
        track(
            { model.attentionCount },
            apply: { count in NSApp.dockTile.badgeLabel = count > 0 ? String(count) : nil })
        model.start()
        network = NetworkMonitor(model: model)
        // Esc and ⌘↩ close Recent commits before anything else sees them (⌘↩ runs nothing then).
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Only the modifier keys count: Caps Lock, and the keypad flag keypad Enter carries, don't.
            let key = (
                event.keyCode, event.modifierFlags.intersection([.command, .option, .control, .shift]),
                event.windowNumber
            )
            let closes = MainActor.assumeIsolated {
                self?.closesCommits(keyCode: key.0, modifiers: key.1, windowNumber: key.2) ?? false
            }
            return closes ? nil : event
        }
        showWindow()
        NSApp.activate()
        commands.add(pendingFolders)
        pendingFolders = []
    }

    /// Clicking the Dock icon with the window closed opens it again.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { showWindow() }
        return true
    }

    /// Folders dropped on the Dock icon (Info.plist's folder document type): the app comes
    /// forward, adds them and selects the first.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let commands else {
            pendingFolders += urls
            return
        }
        showWindow()
        NSApp.activate()
        commands.add(urls)
    }

    // MARK: Menu items

    @objc func addRepo(_ sender: Any?) {
        commands?.addWithPicker()
    }

    @objc func removeRepo(_ sender: Any?) {
        if let commands, let item = commands.selected { commands.remove(item) }
    }

    @objc func openInTerminal(_ sender: Any?) {
        if let commands, let item = commands.selected { commands.openInTerminal(item) }
    }

    @objc func showInFinder(_ sender: Any?) {
        if let commands, let item = commands.selected { commands.showInFinder(item) }
    }

    /// ⌘↩: commit, or push, or the hint bar says why not.
    @objc func commitOrPush(_ sender: Any?) {
        if let commands, let item = commands.selected { commands.commitOrPush(item) }
    }

    /// ⌘P: push, or publish to origin.
    @objc func push(_ sender: Any?) {
        perform(.push)
    }

    /// ⇧⌘P: pull, fast-forward only.
    @objc func pull(_ sender: Any?) {
        perform(.pull)
    }

    /// Merge the upstream into a diverged branch with a clean tree.
    @objc func merge(_ sender: Any?) {
        perform(.merge)
    }

    /// Stash every change, untracked files too.
    @objc func stash(_ sender: Any?) {
        perform(.stash)
    }

    /// Pop the latest stash.
    @objc func pop(_ sender: Any?) {
        perform(.pop)
    }

    /// ⌘Y: show or hide Recent commits.
    @objc func toggleCommits(_ sender: Any?) {
        commands?.toggleCommits()
    }

    /// ⌘B: the branch menu, under the branch selector.
    @objc func switchBranch(_ sender: Any?) {
        if let commands, let item = commands.selected { commands.showBranchMenu(item) }
    }

    /// ⌘R: fetch this repo now.
    @objc func fetch(_ sender: Any?) {
        perform(.fetch)
    }

    private func perform(_ action: RepoPresentation.Action) {
        if let commands, let item = commands.selected { commands.perform(action, on: item) }
    }

    /// Esc, or ⌘↩, while Recent commits covers the body of the window: it closes, and the key goes
    /// no further. Not in a sheet, a popover or a menu, which have windows or loops of their own.
    private func closesCommits(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, windowNumber: Int) -> Bool {
        guard let commands, commands.selection.showsCommits, windowNumber == window?.windowNumber else {
            return false
        }
        let isEscape = keyCode == KeyCode.escape && modifiers.isEmpty
        let isCommandReturn = (keyCode == KeyCode.return || keyCode == KeyCode.keypadEnter) && modifiers == .command
        guard isEscape || isCommandReturn else { return false }
        commands.selection.closeCommits()
        return true
    }

    /// The virtual key codes the key monitor looks for.
    private enum KeyCode {
        static let `return`: UInt16 = 36
        static let escape: UInt16 = 53
        static let keypadEnter: UInt16 = 76
    }

    /// ⌥⌘R: fetch every repo now.
    @objc func fetchAll(_ sender: Any?) {
        commands?.model.fetchAll()
    }

    /// ⌘1–⌘9: the item's tag is the repo's place in the list.
    @objc func goToRepo(_ sender: NSMenuItem) {
        guard let commands, commands.model.repos.indices.contains(sender.tag) else { return }
        commands.select(commands.model.repos[sender.tag].id)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let commands else { return false }
        let model = commands.model
        // Commit, Stash and Merge need the body, which Recent commits covers while open.
        let bodyActions = [
            #selector(commitOrPush(_:)), #selector(stash(_:)), #selector(pop(_:)), #selector(merge(_:)),
        ]
        let needsBody = menuItem.action.map { bodyActions.contains($0) } ?? false
        menuItem.toolTip = nil
        if needsBody && commands.selection.showsCommits {
            menuItem.toolTip = Strings.History.closeFirst
            return false
        }
        switch menuItem.action {
        case #selector(addRepo(_:)):
            return model.gitProblem == nil && model.loadError == nil
        case #selector(removeRepo(_:)):
            // In a text field, ⌘⌫ deletes to the start of the line instead.
            return commands.selected != nil && !(window?.firstResponder is NSText)
        case #selector(openInTerminal(_:)), #selector(showInFinder(_:)):
            return commands.selected.map(commands.hasFolder) ?? false
        case #selector(commitOrPush(_:)):
            // Enabled whenever a repo's status is shown, so that ⌘↩ can say why it does nothing.
            guard let item = commands.selected, case .ready = item.state else { return false }
            menuItem.title = item.commandReturn == .push ? Strings.Menu.push : Strings.Menu.commit
            return true
        case #selector(push(_:)):
            guard let item = commands.selected else { return false }
            menuItem.title = RepoPresentation.pushMenuTitle(item.state)
            return item.availability(.push) == .enabled
        case #selector(pull(_:)):
            return commands.selected?.availability(.pull) == .enabled
        case #selector(merge(_:)):
            return commands.selected?.availability(.merge) == .enabled
        case #selector(stash(_:)):
            return commands.selected?.availability(.stash) == .enabled
        case #selector(pop(_:)):
            guard let item = commands.selected else { return false }
            if case .ready(let status) = item.state {
                menuItem.title = RepoPresentation.popMenuTitle(stashCount: status.stashCount)
            }
            return item.availability(.pop) == .enabled
        case #selector(toggleCommits(_:)):
            menuItem.title =
                commands.selection.showsCommits ? Strings.Menu.hideRecentCommits : Strings.Menu.showRecentCommits
            return commands.selected?.commits != nil
        case #selector(switchBranch(_:)):
            return commands.selected?.availability(.switchBranch) == .enabled
        case #selector(fetch(_:)):
            return commands.selected?.availability(.fetch) == .enabled
        case #selector(fetchAll(_:)):
            return !model.repos.isEmpty && model.gitProblem == nil && model.loadError == nil
        default:
            return true
        }
    }

    /// The View menu is about to open, or AppKit looks in it for a key: brings its Go to repo
    /// items up to date.
    func menuNeedsUpdate(_ menu: NSMenu) {
        MainMenu.updateGoToItems(in: menu, names: commands?.model.repos.map(\.name) ?? [])
    }

    /// The real git, `~/Library/Application Support/GitMate` and `~/Library/Caches/GitMate`, and
    /// the core's own system clock and scheduler (the defaults), which run the 5-minute fetches
    /// with the window closed too. A debug build started with GITMATE_FIXTURES=1 shows the core's
    /// fixtures instead: one repo in each state, on a fake git.
    private static func ports() -> AppModel.Ports {
        #if DEBUG
            if ProcessInfo.processInfo.environment["GITMATE_FIXTURES"] == "1" { return Fixture.ports() }
        #endif
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return AppModel.Ports(
            runner: POSIXProcessRunner(), dataFolder: support.appendingPathComponent(Strings.appName),
            cacheFolder: caches.appendingPathComponent(Strings.appName))
    }

    // MARK: Window

    /// Shows the main window, made on first use. Closing it only hides it, so drops on the Dock
    /// icon and background checks keep working.
    private func showWindow() {
        guard let commands else { return }
        let window = self.window ?? makeWindow(commands: commands)
        self.window = window
        commands.window = window
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow(commands: Commands) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: HUDStyle.Window.width, height: HUDStyle.Window.height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false)
        let host = NSHostingController(rootView: MainView(commands: commands))
        // The SwiftUI toolbar and title go to the window's unified toolbar.
        host.sceneBridgingOptions = [.toolbars, .title]
        window.contentViewController = host
        window.toolbarStyle = .unified
        window.tabbingMode = .disallowed
        window.setContentSize(NSSize(width: HUDStyle.Window.width, height: HUDStyle.Window.height))
        window.minSize = NSSize(width: HUDStyle.Window.minWidth, height: HUDStyle.Window.minHeight)
        window.isReleasedWhenClosed = false
        window.center()
        // macOS keeps the window's size and place between launches under this name.
        _ = window.setFrameAutosaveName("Main")
        let model = commands.model
        keyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
        ) { _ in
            MainActor.assumeIsolated { model.windowBecameKey() }
        }
        return window
    }
}
