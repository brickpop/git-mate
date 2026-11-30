/// The SF Symbols the views show. Symbol names live only here.
enum Symbols {
    /// A repo's icon chip, in the sidebar and the welcome.
    static let repo = "folder"
    /// The warning icon of a notice, and a diverged repo's glyph, in `warn`.
    static let warning = "exclamationmark.triangle.fill"
    /// A failure, in red: the notice icon and the sidebar glyph.
    static let error = "xmark.circle.fill"
    /// New commits to pull.
    static let behind = "arrow.down"
    /// The branch chip in the header.
    static let branch = "arrow.triangle.branch"
    /// The ▾ after the branch name: the chip opens a menu.
    static let menuArrow = "chevron.down"
    /// The Recent commits disclosure, closed and open.
    static let disclosureClosed = "chevron.right"
    static let disclosureOpen = "chevron.down"
    /// The toolbar's Add Repo button.
    static let add = "plus"
    /// Git is missing or too old.
    static let tools = "hammer"
    /// The list of repos can't be read.
    static let listProblem = "list.bullet.rectangle"
    static let terminal = "terminal"
    /// Fetch, in the header and the toolbar.
    static let fetch = "arrow.clockwise"
    /// The Offline pill.
    static let offline = "wifi.slash"
}
