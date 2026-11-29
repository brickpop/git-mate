// The app's entry point. GitMate is a normal app: a Dock icon, a window and the standard menus.

import AppKit

@main
@MainActor
enum GitMateMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        // NSApplication holds its delegate weakly: keep it alive while the app runs.
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
