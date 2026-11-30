/// The SF Symbols the views show. Symbol names live only here.
enum Symbols {
    /// A repo's icon chip, in the sidebar and the welcome.
    static let repo = "folder"
    /// A warning, in `warn`: a description or status line, and a diverged repo's glyph.
    static let warning = "exclamationmark.triangle.fill"
    /// A failure, in red: a description or status line, the sync control and the sidebar glyph.
    static let error = "xmark.circle.fill"
    /// New commits to pull.
    static let behind = "arrow.down"
    /// Commits not pushed yet.
    static let ahead = "arrow.up"
    /// The branch selector in the info bar.
    static let branch = "arrow.triangle.branch"
    /// The ▾ after the branch name: the selector opens a menu.
    static let menuArrow = "chevron.down"
    /// The Recent commits box, closed and open.
    static let disclosureClosed = "chevron.right"
    static let disclosureOpen = "chevron.down"
    /// The toolbar's Add Repo button.
    static let add = "plus"
    /// Git is missing or too old.
    static let tools = "hammer"
    /// The list of repos can't be read.
    static let listProblem = "list.bullet.rectangle"
    /// Fetch, on the sync control and in the toolbar.
    static let fetch = "arrow.clockwise"
    /// The Offline pill.
    static let offline = "wifi.slash"
}
