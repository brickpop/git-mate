import Foundation

/// A repo in the list: the real path of its work tree (§3).
public struct RepoID: Hashable, Codable, Sendable {
    public let path: String

    public init(path: String) {
        self.path = path
    }
}

/// Where HEAD points.
public enum Head: Equatable, Sendable {
    case branch(String)
    case detached(oid: String)
    /// A branch with no commit yet, as in a new repo.
    case unborn(String)
}

/// The branch's upstream, and how far apart they are.
public struct Upstream: Equatable, Sendable {
    /// "origin/main"
    public let name: String
    /// Both 0 when the upstream is gone.
    public let ahead: Int
    public let behind: Int
    /// Configured, but deleted on the remote.
    public let gone: Bool

    public init(name: String, ahead: Int, behind: Int, gone: Bool) {
        self.name = name
        self.ahead = ahead
        self.behind = behind
        self.gone = gone
    }
}

public enum ChangeKind: Equatable, Sendable {
    case added, modified, deleted, renamed, typeChanged, untracked, conflicted, submodule
}

/// A changed file: staged and unstaged are both "changed" (§3).
public struct Change: Hashable, Sendable {
    /// From the repo's root. For a rename, the new path.
    public let path: String
    /// The old path of a rename.
    public let origPath: String?
    public let kind: ChangeKind
    /// Untracked and named like a secret (§3.3): the UI warns.
    public let looksSecret: Bool

    public init(path: String, origPath: String? = nil, kind: ChangeKind, looksSecret: Bool = false) {
        self.path = path
        self.origPath = origPath
        self.kind = kind
        self.looksSecret = looksSecret
    }
}

/// Something started outside GitMate and not finished yet.
public enum Operation: Equatable, Sendable {
    case merging, rebasing, cherryPicking, reverting, bisecting
}

public struct RepoStatus: Equatable, Sendable {
    public let head: Head
    /// Nil: the branch has no upstream.
    public let upstream: Upstream?
    /// Index and work tree together, untracked included, sorted by path.
    public let changes: [Change]
    public let stashCount: Int
    public let operation: Operation?

    public init(head: Head, upstream: Upstream?, changes: [Change], stashCount: Int, operation: Operation?) {
        self.head = head
        self.upstream = upstream
        self.changes = changes
        self.stashCount = stashCount
        self.operation = operation
    }
}

public enum RepoState: Equatable, Sendable {
    case loading
    case ready(RepoStatus)
    /// The folder is gone, or is no longer a repo.
    case missing
    /// The repo's config has keys outside the allowlist (§4.4), as `key=value` lines, sorted.
    case needsApproval([String])
    /// The status read itself failed (§3.2).
    case failed(Problem)
}

public enum RepoAction: Hashable, Sendable {
    case commit, push, pull, merge, stash, pop, switchBranch, fetch

    /// Everything but fetch changes the repo.
    public var isMutating: Bool { self != .fetch }
}

public enum Availability: Equatable, Sendable {
    /// Not shown at all.
    case hidden
    case enabled
    /// Shown greyed out, with the reason ("Merge first").
    case disabled(reason: String)
}

/// What went wrong, in git's words.
public struct Problem: Equatable, Sendable {
    /// Nil when the status read failed.
    public let action: RepoAction?
    /// git's first line, redacted.
    public let summary: String
    /// git's whole output, redacted, for Show Details.
    public let details: String
    /// GitMate's own sentence about something only a terminal can fix ("This repo has no remote
    /// named origin."): the notice shows it as it is, with Open in Terminal.
    public let offersTerminal: Bool

    public init(action: RepoAction?, summary: String, details: String, offersTerminal: Bool = false) {
        self.action = action
        self.summary = summary
        self.details = details
        self.offersTerminal = offersTerminal
    }
}

/// What ⌘↩ does now (§3.1): commit, push, or nothing, with the reason the hint bar shows.
public enum CommandReturn: Equatable, Sendable {
    case commit
    case push
    case none(reason: String)
}

/// One of a repo's recent commits (§5.9). `author` and `subject` are made `Visible`.
public struct Commit: Hashable, Sendable {
    /// The full hash, for Copy Hash.
    public let hash: String
    public let shortHash: String
    public let author: String
    public let date: Date
    public let subject: String
    /// On the upstream already; false for the unpushed ones (↑).
    public let isPushed: Bool

    public init(hash: String, shortHash: String, author: String, date: Date, subject: String, isPushed: Bool) {
        self.hash = hash
        self.shortHash = shortHash
        self.author = author
        self.date = date
        self.subject = subject
        self.isPushed = isPushed
    }
}

/// The commit message being written for a repo (§3.3).
public struct Draft: Equatable, Sendable {
    public var text: String
    /// True: GitMate writes it (§5.10). False: the user's own text.
    public var isDefault: Bool

    public init(text: String, isDefault: Bool) {
        self.text = text
        self.isDefault = isDefault
    }
}

/// A message for the footer's toast (§3.2). A new one has a new `id`, even with the same text.
public struct Notice: Equatable, Sendable {
    public let id: Int
    public let text: String

    public init(id: Int, text: String) {
        self.id = id
        self.text = text
    }
}

/// Why git can't be used (§3.2, §4.2): the whole window says so.
public struct GitProblem: Error, Equatable, Sendable {
    public let message: String
    /// Install… can help: no git was found, or only the stub macOS keeps at /usr/bin/git until
    /// the Command Line Tools are installed. Not for a git elsewhere that is too old or broken.
    public let offersInstall: Bool

    public init(message: String, offersInstall: Bool) {
        self.message = message
        self.offersInstall = offersInstall
    }
}
