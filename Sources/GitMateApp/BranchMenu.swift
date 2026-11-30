import AppKit
import GitMateCore
import SwiftUI

/// The branch menu (§5.7, ⌘B): a native menu of the repo's local branches, the current one
/// checked, shown under the branch selector. Choosing one switches to it; a refused switch shows in
/// the body, as a failed action does. The list comes from `loadBranches`, which the selector calls
/// in the background when it appears and this calls again at once, so it is usually there by the
/// time the menu opens; until then the menu says it is loading.
@MainActor
enum BranchMenu {
    static func show(for item: RepoItem, under anchor: NSView) {
        item.loadBranches()
        let menu = NSMenu()
        if let branches = item.branches {
            let current = currentBranch(item)
            for branch in branches {
                let entry = ClosureMenuItem(title: Visible.text(branch)) { item.switchTo(branch: branch) }
                entry.state = branch == current ? .on : .off
                menu.addItem(entry)
            }
        } else {
            let loading = NSMenuItem(title: Strings.History.loadingBranches, action: nil, keyEquivalent: "")
            loading.isEnabled = false
            menu.addItem(loading)
        }
        menu.autoenablesItems = false
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.height + 4), in: anchor)
    }

    /// The branch HEAD is on, unborn or not; nil when detached.
    private static func currentBranch(_ item: RepoItem) -> String? {
        guard case .ready(let status) = item.state else { return nil }
        switch status.head {
        case .branch(let name), .unborn(let name): return name
        case .detached: return nil
        }
    }
}

/// A menu item that runs a closure: the branch menu's items each switch to their own branch.
final class ClosureMenuItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    init(title: String, handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("ClosureMenuItem isn't loaded from a nib")
    }

    /// AppKit calls a menu action on the main thread.
    @MainActor @objc private func run() {
        handler()
    }
}

/// An empty AppKit view behind a SwiftUI view, handed to `found`, so an AppKit menu can pop up
/// under it. Flipped, so its bottom edge is at `bounds.height`.
struct MenuAnchor: NSViewRepresentable {
    let found: @MainActor (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = FlippedView()
        found(view)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }
}
