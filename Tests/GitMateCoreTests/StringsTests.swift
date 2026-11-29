import GitMateCore
import Testing

// The core's only test until the first core slice brings real ones: delete it then.
@Suite struct StringsTests {
    // macOS expects the app's own name in these items of the app menu.
    @Test func appMenuItemsNameTheApp() {
        #expect(Strings.Menu.about == "About GitMate")
        #expect(Strings.Menu.hide == "Hide GitMate")
        #expect(Strings.Menu.quit == "Quit GitMate")
    }
}
