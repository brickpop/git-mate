import AppKit
import GitMateCore

/// The app's main menu: the App, File, Edit, View, Repository and Window menus. Text fields find
/// ⌘C, ⌘V, ⌘Z and the other editing keys through the Edit menu's key equivalents. GitMate's own
/// items go to the first responder, which passes them on to the `AppDelegate`.
@MainActor
enum MainMenu {
    /// `view` fills in the View menu's Go to repo items (⌘1–⌘9) each time it is opened or searched
    /// for a key.
    static func make(view viewDelegate: NSMenuDelegate) -> NSMenu {
        let app = NSMenu(title: Strings.appName)
        app.addItem(item(Strings.Menu.about, #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""))
        app.addItem(.separator())
        app.addItem(item(Strings.Menu.hide, #selector(NSApplication.hide(_:)), "h"))
        let hideOthers = item(Strings.Menu.hideOthers, #selector(NSApplication.hideOtherApplications(_:)), "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        app.addItem(hideOthers)
        app.addItem(item(Strings.Menu.showAll, #selector(NSApplication.unhideAllApplications(_:)), ""))
        app.addItem(.separator())
        app.addItem(item(Strings.Menu.quit, #selector(NSApplication.terminate(_:)), "q"))

        let file = NSMenu(title: Strings.Menu.file)
        file.addItem(item(Strings.Menu.addRepo, #selector(AppDelegate.addRepo(_:)), "o"))
        // ⌘⌫, the Mac's key for removing the selected item from a list.
        file.addItem(item(Strings.Menu.removeRepo, #selector(AppDelegate.removeRepo(_:)), "\u{8}"))
        file.addItem(.separator())
        file.addItem(item(Strings.Menu.close, #selector(NSWindow.performClose(_:)), "w"))

        // undo: and redo: are the responder actions text views answer; there is no type to
        // write #selector against, hence the double parentheses that mark a deliberate string.
        let edit = NSMenu(title: Strings.Menu.edit)
        edit.addItem(item(Strings.Menu.undo, Selector(("undo:")), "z"))
        edit.addItem(item(Strings.Menu.redo, Selector(("redo:")), "Z"))
        edit.addItem(.separator())
        edit.addItem(item(Strings.Menu.cut, #selector(NSText.cut(_:)), "x"))
        edit.addItem(item(Strings.Menu.copy, #selector(NSText.copy(_:)), "c"))
        edit.addItem(item(Strings.Menu.paste, #selector(NSText.paste(_:)), "v"))
        edit.addItem(item(Strings.Menu.selectAll, #selector(NSText.selectAll(_:)), "a"))

        // The split view names this item Show Sidebar or Hide Sidebar itself.
        let view = NSMenu(title: Strings.Menu.view)
        let sidebar = item(Strings.Menu.showSidebar, #selector(NSSplitViewController.toggleSidebar(_:)), "s")
        sidebar.keyEquivalentModifierMask = [.control, .command]
        view.addItem(sidebar)
        view.addItem(item(Strings.Menu.showRecentCommits, #selector(AppDelegate.toggleCommits(_:)), "y"))
        view.delegate = viewDelegate

        let repository = NSMenu(title: Strings.Menu.repository)
        repository.addItem(item(Strings.Menu.commit, #selector(AppDelegate.commitOrPush(_:)), "\r"))
        repository.addItem(item(Strings.Menu.push, #selector(AppDelegate.push(_:)), "p"))
        repository.addItem(item(Strings.Menu.pull, #selector(AppDelegate.pull(_:)), "P"))
        repository.addItem(item(Strings.Menu.merge, #selector(AppDelegate.merge(_:)), ""))
        repository.addItem(.separator())
        repository.addItem(item(Strings.Actions.stash, #selector(AppDelegate.stash(_:)), ""))
        repository.addItem(item(Strings.Menu.popStash, #selector(AppDelegate.pop(_:)), ""))
        repository.addItem(item(Strings.Menu.switchBranch, #selector(AppDelegate.switchBranch(_:)), "b"))
        repository.addItem(.separator())
        repository.addItem(item(Strings.Menu.fetch, #selector(AppDelegate.fetch(_:)), "r"))
        let fetchAll = item(Strings.Menu.fetchAll, #selector(AppDelegate.fetchAll(_:)), "r")
        fetchAll.keyEquivalentModifierMask = [.command, .option]
        repository.addItem(fetchAll)
        repository.addItem(.separator())
        repository.addItem(item(Strings.Menu.openInTerminal, #selector(AppDelegate.openInTerminal(_:)), "t"))
        repository.addItem(item(Strings.Menu.showInFinder, #selector(AppDelegate.showInFinder(_:)), "R"))

        let window = NSMenu(title: Strings.Menu.window)
        window.addItem(item(Strings.Menu.minimize, #selector(NSWindow.performMiniaturize(_:)), "m"))
        window.addItem(item(Strings.Menu.zoom, #selector(NSWindow.performZoom(_:)), ""))
        window.addItem(.separator())
        window.addItem(item(Strings.Menu.bringAllToFront, #selector(NSApplication.arrangeInFront(_:)), ""))
        // macOS lists the open windows at the end of this menu.
        NSApp.windowsMenu = window

        let menu = NSMenu()
        for submenu in [app, file, edit, view, repository, window] {
            let holder = NSMenuItem()
            holder.submenu = submenu
            menu.addItem(holder)
        }
        return menu
    }

    /// Replaces the View menu's Go to repo items with one per repo, the first nine, ⌘1 to ⌘9.
    static func updateGoToItems(in view: NSMenu, names: [String]) {
        for old in view.items where old.action == #selector(AppDelegate.goToRepo(_:)) || old.tag == goToSeparatorTag {
            view.removeItem(old)
        }
        guard !names.isEmpty else { return }
        let separator = NSMenuItem.separator()
        separator.tag = goToSeparatorTag
        view.addItem(separator)
        for (index, name) in names.prefix(9).enumerated() {
            let goTo = item(name, #selector(AppDelegate.goToRepo(_:)), String(index + 1))
            goTo.tag = index
            view.addItem(goTo)
        }
    }

    /// Marks the separator before the Go to repo items, so an update can find it.
    private static let goToSeparatorTag = -1

    /// An item sent to the first responder, with ⌘ and `key` (an uppercase key adds ⇧).
    private static func item(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        NSMenuItem(title: title, action: action, keyEquivalent: key)
    }
}
