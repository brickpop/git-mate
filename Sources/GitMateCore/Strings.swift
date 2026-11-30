#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

/// Every piece of text GitMate shows, in one place, so the shell holds no copy of its own.
public enum Strings {
    public static let appName = "GitMate"

    /// The standard menus of a Mac app.
    public enum Menu {
        public static let about = "About \(appName)"
        public static let hide = "Hide \(appName)"
        public static let hideOthers = "Hide Others"
        public static let showAll = "Show All"
        public static let quit = "Quit \(appName)"

        public static let file = "File"
        public static let addRepo = "Add Repo…"
        public static let removeRepo = "Remove from List"
        public static let close = "Close"

        public static let edit = "Edit"
        public static let undo = "Undo"
        public static let redo = "Redo"
        public static let cut = "Cut"
        public static let copy = "Copy"
        public static let paste = "Paste"
        public static let selectAll = "Select All"

        public static let view = "View"
        public static let showSidebar = "Show Sidebar"

        public static let repository = "Repository"
        public static let commit = "Commit"
        public static let push = "Push"
        public static let pull = "Pull"
        public static let merge = "Merge"
        public static let fetch = "Fetch"
        public static let fetchAll = "Fetch All"
        public static let switchBranch = "Switch Branch…"
        public static let showRecentCommits = "Show Recent Commits"
        public static let hideRecentCommits = "Hide Recent Commits"
        public static let popStash = "Pop Stash"
        public static func popStash(_ count: Int) -> String { "Pop Stash (\(count))" }
        public static let openInTerminal = "Open in Terminal"
        public static let showInFinder = "Show in Finder"

        public static let window = "Window"
        public static let minimize = "Minimize"
        public static let zoom = "Zoom"
        public static let bringAllToFront = "Bring All to Front"
    }

    /// The repo list in the sidebar.
    public enum Sidebar {
        public static let title = "Repos"
        public static let folderMissing = "folder missing"
        public static let needsApproval = "needs approval"
        public static let fetchFailed = "fetch failed"
        /// VoiceOver's hint on a repo with changes to commit.
        public static let returnHint = "Press Return to write a commit message"
        /// After the branch, for a branch with no upstream: "main · not pushed yet".
        public static let notPushedSuffix = " · not pushed yet"
        public static let notPushed = "not pushed yet"
        public static func changes(_ count: Int) -> String { count == 1 ? "1 change" : "\(count) changes" }
        public static func toPush(_ count: Int) -> String { "\(count) to push" }
        public static func toPull(_ count: Int) -> String { "\(count) to pull" }
    }

    /// The repo view on the right.
    public enum RepoView {
        public static func detached(_ shortHash: String) -> String { "No branch (\(shortHash))" }
        public static func changesTitle(_ count: Int) -> String { "Changes · \(count)" }
        public static let noCommitsYet = "No commits yet."
        public static let allPushed = "Everything is committed and pushed."
        public static let nothingToCommit = "Nothing to commit."
        public static let notFetchedYet = "This repo hasn't been fetched yet."
        public static func notPushed(_ count: Int) -> String {
            count == 1 ? "1 commit not pushed yet." : "\(count) commits not pushed yet."
        }
        public static func notOnOrigin(_ branch: String) -> String { "\(branch) is not on origin yet." }
        public static func behind(_ count: Int, upstream: String) -> String {
            count == 1 ? "1 new commit on \(upstream)." : "\(count) new commits on \(upstream)."
        }
        public static func diverged(branch: String, upstream: String, ahead: Int, behind: Int) -> String {
            "\(branch) and \(upstream) have diverged: \(ahead) to push, \(behind) to pull."
        }
        public static func divergedCommitFirst(branch: String, upstream: String) -> String {
            "\(branch) and \(upstream) have diverged. Commit or stash your changes, then merge."
        }
        public static let pullBeforeCommit = "Pull before you commit to avoid diverging."
        public static let selectAll = "Select all"
        public static let looksSecret = "Looks like a secret: not ticked by default"
        public static let messageLabel = "Commit message"
        public static let messagePlaceholder = "Select files to commit"
        public static let missing = "Can't find this folder."
        public static let needsApproval =
            "This repo's settings can run commands. GitMate won't check it in the background until you allow them."
        /// What VoiceOver reads for a changed file's status letter.
        public static func kindName(_ kind: ChangeKind) -> String {
            switch kind {
            case .added: "Added"
            case .modified: "Modified"
            case .deleted: "Deleted"
            case .renamed: "Renamed"
            case .typeChanged: "Type changed"
            case .untracked: "New"
            case .conflicted: "Conflicted"
            case .submodule: "Submodule"
            }
        }
    }

    /// Buttons of the repo view and its notices.
    public enum Actions {
        public static let locate = "Locate…"
        public static let allow = "Allow"
        public static let addRepo = "Add Repo…"
        public static let add = "Add"
        public static let remove = "Remove"
        public static let cancel = "Cancel"
        /// Opens a problem's whole output.
        public static let details = "Details"
        public static let commit = "Commit"
        public static func commit(_ files: Int) -> String { files == 1 ? "Commit 1 file" : "Commit \(files) files" }
        public static func commit(_ selected: Int, of total: Int) -> String { "Commit \(selected) of \(total) files" }
        public static func push(_ commits: Int) -> String { commits == 1 ? "Push 1 commit" : "Push \(commits) commits" }
        public static let pushToOrigin = "Push to origin"
        public static let stash = "Stash"
        public static let popStash = "Pop stash"
        public static func popStash(_ count: Int) -> String { "Pop stash (\(count))" }
    }

    /// The first part of a failed action's notice, before git's own line.
    public enum Problems {
        public static func failed(_ action: RepoAction) -> String {
            switch action {
            case .commit: "Commit failed: "
            case .push: "Push failed: "
            case .pull: "Couldn't pull: "
            case .merge: "Couldn't merge: "
            case .stash: "Couldn't stash: "
            case .pop: "Couldn't pop the stash: "
            case .switchBranch: "Couldn't switch branch: "
            case .fetch: "Couldn't fetch: "
            }
        }
    }

    /// What a repo is doing, while it runs: the reason other actions are disabled.
    public enum Activity {
        public static func running(_ action: RepoAction) -> String {
            switch action {
            case .commit: "Committing…"
            case .push: "Pushing…"
            case .pull: "Pulling…"
            case .merge: "Merging…"
            case .stash: "Stashing…"
            case .pop: "Popping the stash…"
            case .switchBranch: "Switching branch…"
            case .fetch: "Fetching…"
            }
        }
    }

    /// The whole window with no repos yet.
    public enum Window {
        public static let welcomeTitle = "Add your Git repos"
        public static let welcomeText = "Drop folders here, or choose them in Finder."
    }

    /// The folder pickers and the Remove question.
    public enum Dialogs {
        public static let addMessage = "Choose the Git repos to add."
        public static func locateMessage(_ name: String) -> String { "Where is “\(name)” now?" }
        public static func removeTitle(_ name: String) -> String { "Remove “\(name)” from the list?" }
        public static let removeText = "The folder and its files stay where they are."
    }

    /// The keycaps of GitMate's shortcuts, as buttons, links and hints show them.
    public enum Keys {
        public static let commandReturn = "⌘↩"
        public static let push = "⌘P"
        public static let pull = "⇧⌘P"
        public static let fetch = "⌘R"
        public static let branch = "⌘B"
        public static let terminal = "⌘T"
        public static let finder = "⇧⌘R"
        public static let addRepo = "⌘O"
        public static let copy = "⌘C"
        public static let `return` = "↩"
        public static let escape = "esc"
        public static let backTab = "⇧⇥"
        public static let upDown = "↑↓"
    }

    /// The hint bar: keycaps from `Keys`, and what they do.
    public enum Hints {
        public static let commit = Hint(keys: [Keys.commandReturn], label: "commit")
        public static let push = Hint(keys: [Keys.commandReturn], label: "push")
        public static let pull = Hint(keys: [Keys.pull], label: "pull")
        public static let fetch = Hint(keys: [Keys.fetch], label: "fetch")
        public static let terminal = Hint(keys: [Keys.terminal], label: "terminal")
        public static let branch = Hint(keys: [Keys.branch], label: "branch")
        /// ↩ in the sidebar moves focus to the message field.
        public static let message = Hint(keys: [Keys.return], label: "message")
        public static let messageField = [
            commit, Hint(keys: [Keys.escape], label: "back"), Hint(keys: [Keys.backTab], label: "files"),
        ]
        public static let commitsPanel = [
            Hint(keys: [Keys.escape], label: "back"), Hint(keys: [Keys.upDown], label: "choose"),
            Hint(keys: [Keys.copy], label: "copy hash"),
        ]
        public static let addRepo = Hint(keys: [Keys.addRepo], label: "add repo")
        /// A repo whose status isn't read: missing, failed, needing approval.
        public static let repo = [terminal, Hint(keys: [Keys.finder], label: "Finder"), addRepo]
        public static let welcome = [addRepo]
    }

    /// Why an action is disabled (§3.1).
    public enum Reason {
        public static let selectAFile = "Select a file first"
        public static let writeAMessage = "Write a message first"
        public static let pullFirst = "Pull first"
        public static let mergeFirst = "Merge first"
        public static let commitOrStashToMerge = "Commit or stash your changes to merge"
        public static let nothingToCommitOrPush = "Nothing to commit or push."
        public static let nothingToCommitPullWith = "Nothing to commit or push. Pull with \(Keys.pull)."
    }

    /// The default commit message (§5.10, CEO).
    public enum Message {
        public static func update(_ a: String) -> String { "Update \(a)" }
        public static func update(_ a: String, _ b: String) -> String { "Update \(a) and \(b)" }
        public static func update(_ a: String, _ b: String, more: Int) -> String {
            "Update \(a), \(b) and \(more) more"
        }
    }

    /// The footer's toast after an action worked (layout).
    public enum Done {
        public static func committed(_ files: Int) -> String {
            files == 1 ? "✓ Committed 1 file" : "✓ Committed \(files) files"
        }
        public static func pushed(_ commits: Int, to upstream: String) -> String {
            commits == 1 ? "✓ Pushed 1 commit to \(upstream)" : "✓ Pushed \(commits) commits to \(upstream)"
        }
        public static func published(_ branch: String) -> String { "✓ Published \(branch) to origin" }
    }

    /// Why a commit couldn't start.
    public enum Commit {
        public static func messageNotWritten(_ reason: String) -> String {
            "Couldn't write the commit message: \(reason)"
        }
    }

    /// Why Push did nothing (§5.6).
    public enum Push {
        public static let noOrigin = "This repo has no remote named origin."
    }

    /// A merge that was aborted because of conflicts (§5.4). `upstream` is shown `Visible`.
    public enum Merge {
        public static func conflicts(upstream: String, files: Int) -> String {
            let count = files == 1 ? "1 file" : "\(files) files"
            return "Merging \(upstream) would cause conflicts in \(count). Nothing was changed."
        }
    }

    /// A pop that conflicted (§5.8).
    public enum Stash {
        public static func popConflicts(files: Int) -> String {
            let count = files == 1 ? "1 file" : "\(files) files"
            return "Popping the stash caused conflicts in \(count). The stash was kept."
        }
    }

    /// The line under a repo's header (§3.1).
    public enum Warning {
        public static func inProgress(_ operation: Operation) -> String {
            let name =
                switch operation {
                case .merging: "A merge"
                case .rebasing: "A rebase"
                case .cherryPicking: "A cherry-pick"
                case .reverting: "A revert"
                case .bisecting: "A bisect"
                }
            return "\(name) is in progress in this repo."
        }
        public static let conflicts = "Some files have conflicts."
        public static let detached = "Not on a branch: commits made here are easy to lose."
        public static func upstreamGone(_ upstream: String) -> String { "\(upstream) was deleted on the remote." }
    }

    /// Why a repo's status couldn't be read, when git itself said nothing useful.
    public enum Status {
        public static let tooManyChanges = "Too many changes to list. Is a large folder missing from .gitignore?"
        public static func timedOut(seconds: Int) -> String { "Git took longer than \(seconds) seconds to answer." }
        public static let unreadable = "GitMate couldn't read what Git answered."
        /// A git that failed with no output at all.
        public static let noOutput = "Git stopped without saying why."
    }

    /// The whole-window message when git can't be used (§3.2, §4.2). Paths are shown `Visible`.
    public enum GitProblem {
        public static let notFound = "GitMate needs Git. Install the Xcode Command Line Tools."
        public static func tooOld(path: String, version: String) -> String {
            "GitMate needs Git \(GitSetup.minimumVersion.major).\(GitSetup.minimumVersion.minor) or newer. "
                + "The Git at \(path) is \(version). "
                + "Update it, then come back to this window."
        }
        public static func unusable(path: String) -> String {
            "GitMate couldn't run the Git at \(path). Fix it, then come back to this window."
        }
        public static let install = "Install…"
    }

    /// The footer notice after adding or locating folders (§8). Names are folder names.
    public enum Adding {
        public static func notFound(_ name: String) -> String { "“\(name)” can't be found." }
        public static func notAFolder(_ name: String) -> String { "“\(name)” isn't a folder." }
        public static func notARepo(_ name: String) -> String { "“\(name)” is not a Git repo." }
        public static func bare(_ name: String) -> String { "“\(name)” is a bare repo, with no files to commit." }
        public static func gitRefused(_ name: String, _ line: String) -> String { "“\(name)”: \(line)" }
    }

    /// `repos.json` can't be used (§7).
    public enum ReposFile {
        public static let title = "Your repo list couldn't be loaded"
        public static func text(_ problem: ListFileProblem) -> String {
            switch problem {
            case .unreadable(let reason?):
                "GitMate couldn't read repos.json (\(reason)), so it left the file as it is. Fix it, then try again."
            case .unreadable(nil):
                "GitMate couldn't read repos.json, so it left the file as it is. Fix it, then try again."
            case .newerVersion:
                "repos.json is from a newer version of GitMate, so this one left it as it is."
            }
        }
        public static let tryAgain = "Try Again"
        public static let notJSON = "it isn't valid JSON"
        public static let notAllowedToRead = "GitMate isn't allowed to read it"
        public static func saveFailed(_ reason: String) -> String { "Couldn't save your repo list: \(reason)" }
    }

    /// File errors in plain words.
    public enum Files {
        public static func plainWords(errno code: Int32) -> String {
            switch code {
            case ENOSPC, EDQUOT: "The disk is full."
            case EACCES, EPERM: "GitMate isn't allowed to write to its folder."
            case EROFS: "The disk is read-only."
            default: "The file couldn't be written."
            }
        }
    }

    /// Fetching (§5.2): the line under the header's Fetch button, and the footer's pills.
    public enum Fetch {
        public static let notYet = "Not fetched yet"
        /// "Fetched 2 min ago", with `age` from `Age`.
        public static func fetched(_ age: String) -> String { "Fetched \(age)" }
        public static func fetching(_ repos: Int) -> String {
            repos == 1 ? "Fetching 1 repo…" : "Fetching \(repos) repos…"
        }
        public static let offline = "Offline"
        /// The info bar after a failed fetch, before its Details link.
        public static let failed = "Couldn't fetch"
        /// The sync control's tooltip.
        public static let help = "Fetch (\(Keys.fetch))"
        public static let notPushedHelp = "Not pushed yet · \(help)"
        public static let goneHelp = "Remote branch gone · \(help)"
    }

    /// How long ago something was: a commit, the last fetch.
    public enum Age {
        public static let justNow = "just now"
        public static func minutes(_ minutes: Int) -> String { "\(minutes) min ago" }
        public static func hours(_ hours: Int) -> String { "\(hours) h ago" }
        public static func days(_ days: Int) -> String { days == 1 ? "1 day ago" : "\(days) days ago" }
    }

    /// Recent commits (§5.9) and the branch menu (§5.7).
    public enum History {
        public static let recentCommits = "Recent commits"
        public static let notPushed = "not pushed"
        public static let loadingBranches = "Loading branches…"
        /// What VoiceOver says of the Recent commits header: the list is open or closed.
        public static let expanded = "expanded"
        public static let collapsed = "collapsed"
        public static func notPushedCount(_ count: Int) -> String { "\(count) not pushed" }
        public static let copyHash = "Copy Hash"
        public static let copyMessage = "Copy Message"
        /// Why Commit, Stash and Merge are greyed out while the list covers the body.
        public static let closeFirst = "Close recent commits first"
    }
}
