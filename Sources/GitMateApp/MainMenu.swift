import AppKit
import GitMateCore

/// The app's main menu: the standard App, File, Edit and Window menus. Text fields find ⌘C, ⌘V,
/// ⌘Z and the other editing keys through the Edit menu's key equivalents.
@MainActor
enum MainMenu {
    static func make() -> NSMenu {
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

        let window = NSMenu(title: Strings.Menu.window)
        window.addItem(item(Strings.Menu.minimize, #selector(NSWindow.performMiniaturize(_:)), "m"))
        window.addItem(item(Strings.Menu.zoom, #selector(NSWindow.performZoom(_:)), ""))
        window.addItem(.separator())
        window.addItem(item(Strings.Menu.bringAllToFront, #selector(NSApplication.arrangeInFront(_:)), ""))
        // macOS lists the open windows at the end of this menu.
        NSApp.windowsMenu = window

        let menu = NSMenu()
        for submenu in [app, file, edit, window] {
            let holder = NSMenuItem()
            holder.submenu = submenu
            menu.addItem(holder)
        }
        return menu
    }

    /// An item sent to the first responder, with ⌘ and `key` (an uppercase key adds ⇧).
    private static func item(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        NSMenuItem(title: title, action: action, keyEquivalent: key)
    }
}
