import Foundation
import Observation

/// The whole app's state and the calls the UI makes (§6). Every call returns at once; git runs
/// in the background, and the result shows up in these properties.
@MainActor @Observable
public final class AppModel {
    /// What the model works with, real or fake.
    public struct Ports: Sendable {
        public let runner: ProcessRunner
        /// Where `repos.json` lives. Nil keeps the list in memory only.
        public let dataFolder: URL?
        /// Where commit message files go while a commit runs: `~/Library/Caches/GitMate` (§7).
        public let cacheFolder: URL
        /// The app's own environment: the start for git's when the login shell can't be read.
        public let environment: [String: String]
        public let home: String
        public let loginShell: String
        /// The time, for the fetch rules (§5.2).
        public let clock: Clock
        /// The automatic fetch every 5 minutes, also with the window closed (§5.2).
        public let scheduler: Scheduler

        public init(
            runner: ProcessRunner, dataFolder: URL?, cacheFolder: URL,
            environment: [String: String] = ProcessInfo.processInfo.environment,
            home: String = NSHomeDirectory(), loginShell: String = ShellEnvironment.loginShell,
            clock: Clock = SystemClock(), scheduler: Scheduler = SystemScheduler()
        ) {
            self.runner = runner
            self.dataFolder = dataFolder
            self.cacheFolder = cacheFolder
            self.environment = environment
            self.home = home
            self.loginShell = loginShell
            self.clock = clock
            self.scheduler = scheduler
        }
    }

    /// The user's repos, in the user's order.
    public private(set) var repos: [RepoItem] = []
    /// Git can't be used (§3.2, §4.2): the whole window says why. Checked again each time the
    /// window becomes key, so installing or updating git needs no relaunch.
    public private(set) var gitProblem: GitProblem?
    /// `repos.json` can't be used (§3.2, §7): the whole window says why.
    public private(set) var loadError: ListFileProblem?
    /// The last result of `add` or `relocate` worth telling, or a save that failed, for the
    /// footer's toast (§3.2). Each one has a new `id`, so the same text twice shows twice.
    public private(set) var notice: Notice?

    /// The Mac is offline (`networkChanged`): no automatic fetches, and no fetch problems (§5.2).
    public private(set) var isOffline = false

    /// How many repos need attention (§5.11), for the Dock badge.
    public var attentionCount: Int { repos.filter(\.needsAttention).count }

    /// Smart fetch (§5.2): a round every 5 minutes; on focus and when going online, only repos
    /// fetched longer than 60 s ago; after an automatic fetch fails, that repo waits 30 minutes.
    static let fetchInterval: TimeInterval = 5 * 60
    static let fetchAge: TimeInterval = 60
    static let fetchPause: TimeInterval = 30 * 60

    private let ports: Ports
    /// The next automatic fetch round.
    private var fetchRound: ScheduledWork?
    private let file: ReposFile
    private let slots = BackgroundSlots()
    /// Git and its environment, once found.
    private(set) var reader: GitReader?
    /// Finding git: at `start()`, and again on `windowBecameKey()` while it can't be used.
    private var starting: Task<Void, Never>?
    private var findingGit = false
    /// The environment git runs with: the login shell's, read once (§4.2).
    private var gitEnvironment: [String: String]?
    /// Install…, while it runs.
    private(set) var installing: Task<Void, Never>?

    public init(ports: Ports) {
        self.ports = ports
        file = ReposFile(folder: ports.dataFolder)
    }

    /// Loads `repos.json`, finds git, then reads and fetches every repo. Called at launch.
    public func start() {
        loadList()
        findGitThenRefresh()
        scheduleFetchRound()
    }

    /// Try Again, after a `loadError`: reads `repos.json` again, and the repos with it.
    public func reload() {
        guard loadError != nil else { return }
        loadList()
        refreshAll()
    }

    /// The window became key: reads every repo again (§5.1) and fetches those due (§5.2), or,
    /// while git can't be used, looks for it again.
    public func windowBecameKey() {
        if gitProblem != nil {
            findGitThenRefresh()
        } else {
            refreshAll()
            fetchDue()
        }
    }

    /// The network came or went (the app watches it). Offline, nothing is fetched by itself and
    /// fetch problems go away; back online, the repos due are fetched (§5.2).
    public func networkChanged(online: Bool) {
        isOffline = !online
        if online {
            fetchDue()
        } else {
            for repo in repos { repo.forgetFetchProblem() }
        }
    }

    /// Fetch All (⌥⌘R): fetches every repo now, as if the user pressed ⌘R on each.
    public func fetchAll() {
        for repo in repos { repo.fetch() }
    }

    /// Adds the repos `folders` are in, at `index` (the end when nil), in order (§8). Returns
    /// the IDs of the repos added or already in the list, so the UI can select the first. The
    /// folders that can't be added are named in one `notice`.
    public func add(_ folders: [URL], at index: Int? = nil) async -> [RepoID] {
        await starting?.value
        guard canSave, let reader else { return [] }
        var insertAt = min(max(index ?? repos.count, 0), repos.count)
        var ids: [RepoID] = []
        var rejected: [String] = []
        for folder in folders {
            switch await validate(folder, reader: reader) {
            case .success(let id):
                ids.append(id)
                // The list may have changed while git ran.
                guard canSave, !repos.contains(where: { $0.id == id }) else { continue }
                insertAt = min(insertAt, repos.count)
                repos.insert(makeItem(id, allowedConfig: []), at: insertAt)
                insertAt += 1
            case .failure(let reason):
                rejected.append(reason.text)
            }
        }
        if !rejected.isEmpty { tell(rejected.joined(separator: " ")) }
        listChanged()
        return ids
    }

    /// Moves the repos at `offsets` to before the repo at `destination`, as in a list's drag (§6).
    public func move(from offsets: IndexSet, to destination: Int) {
        guard canSave else { return }
        let moving = offsets.filter { repos.indices.contains($0) }.map { repos[$0] }
        let before = repos.prefix(min(max(destination, 0), repos.count))
        let insertAt = before.filter { item in !moving.contains { $0 === item } }.count
        var rest = repos.filter { item in !moving.contains { $0 === item } }
        rest.insert(contentsOf: moving, at: insertAt)
        repos = rest
        save()
    }

    /// Locate… on a missing repo: it becomes the repo `folder` is in, at the same place in the
    /// list (§8). Returns the repo's new ID, for the UI to select, or nil, with a `notice`, when
    /// that folder can't be added.
    public func relocate(_ id: RepoID, to folder: URL) async -> RepoID? {
        await starting?.value
        guard canSave, let reader, repos.contains(where: { $0.id == id }) else { return nil }
        let validated = await validate(folder, reader: reader)
        // The list may have changed while git ran.
        guard canSave, let index = repos.firstIndex(where: { $0.id == id }) else { return nil }
        switch validated {
        case .success(let newID):
            if newID != id && repos.contains(where: { $0.id == newID }) {
                // That repo is in the list already: it stays where it is, and the missing one goes.
                repos.remove(at: index)
            } else {
                repos[index] = makeItem(newID, allowedConfig: [])
            }
            listChanged()
            return newID
        case .failure(let reason):
            tell(reason.text)
            return nil
        }
    }

    /// Removes a repo from the list. Its folder isn't touched.
    public func remove(_ id: RepoID) {
        guard canSave else { return }
        repos.removeAll { $0.id == id }
        listChanged()
    }

    /// Install…: asks macOS to install the Command Line Tools, which have git (§4.2).
    public func installCommandLineTools() {
        let request = GitRequest(
            executable: GitSetup.xcodeSelect, arguments: ["--install"], directory: "/",
            environment: ports.environment, timeout: .seconds(60), background: false)
        let runner = ports.runner
        installing = Task { _ = await runner.run(request) }
    }

    // MARK: Inside the core

    /// Whether `repos.json` may be written: not while it couldn't be read (§7).
    var canSave: Bool { loadError == nil }

    /// Writes the list. A failure shows in `notice`; the change stays in memory.
    func save() {
        guard canSave else { return }
        let entries = repos.map {
            RepoEntry(
                path: $0.id.path, allowedConfig: $0.allowedConfig.isEmpty ? nil : $0.allowedConfig,
                fetchedByUser: $0.fetchedByUser ? true : nil)
        }
        if let failure = file.write(entries) { tell(failure) }
    }

    /// The git the user's actions run, once git is found.
    var actions: GitActions? {
        reader.map { GitActions(runner: $0.runner, setup: $0.setup, cacheFolder: ports.cacheFolder) }
    }

    /// The time, for the fetch rules.
    var clock: Clock { ports.clock }

    /// The repo selected in the window: the only one whose change sizes are read (§5.10).
    private(set) var selectedID: RepoID?

    /// A repo became selected (`RepoItem.select()`).
    func selected(_ item: RepoItem) {
        selectedID = item.id
    }

    /// Shows `text` in the footer, as a new notice.
    func tell(_ text: String) {
        notice = Notice(id: (notice?.id ?? 0) + 1, text: text)
    }

    /// Returns once start-up is done and every repo's queue is empty: for tests.
    func idle() async {
        await starting?.value
        for repo in repos { await repo.idle() }
    }

    private func loadList() {
        switch file.load() {
        case .success(let entries):
            loadError = nil
            var seen = Set<String>()
            repos = entries.filter { seen.insert($0.path).inserted }.map {
                makeItem(
                    RepoID(path: $0.path), allowedConfig: $0.allowedConfig ?? [],
                    fetchedByUser: $0.fetchedByUser ?? false)
            }
            updateNames()
        case .failure(let problem):
            loadError = problem
            repos = []
        }
    }

    /// Finds git, unless that is already under way, then reads every repo. `gitProblem` and the
    /// reader change once, when the check ends, so the window doesn't flicker while it runs.
    private func findGitThenRefresh() {
        guard !findingGit else { return }
        findingGit = true
        starting = Task {
            if gitEnvironment == nil {
                gitEnvironment = await ShellEnvironment.forGit(
                    runner: ports.runner, shell: ports.loginShell, home: ports.home, base: ports.environment)
            }
            switch await checkGit(environment: gitEnvironment ?? [:]) {
            case .success(let found):
                reader = found
                gitProblem = nil
            case .failure(let problem):
                reader = nil
                gitProblem = problem
            }
            findingGit = false
            refreshAll()
            fetchDue()
        }
    }

    /// Finds git on the environment's PATH and checks its version (§4.2).
    private func checkGit(environment: [String: String]) async -> Result<GitReader, GitProblem> {
        let installNeeded = GitProblem(message: Strings.GitProblem.notFound, offersInstall: true)
        guard let git = GitSetup.findGit(path: environment["PATH"] ?? "") else { return .failure(installNeeded) }
        let setup = GitSetup(git: git, environment: environment)
        func run(_ executable: String, _ arguments: [String]) async -> GitResult {
            await ports.runner.run(
                GitRequest(
                    executable: executable, arguments: arguments, directory: ports.home,
                    environment: setup.environment(background: true), timeout: GitReader.readTimeout,
                    background: true))
        }
        // Without the Command Line Tools, /usr/bin/git is a stub that opens macOS's install
        // dialog. It is never run then: closing that dialog brings the window back, which would
        // run it again. xcode-select says whether the tools are there. Where it can't start at
        // all (not macOS), there is no stub.
        if git == GitSetup.stubPath {
            let tools = await run(GitSetup.xcodeSelect, ["-p"])
            if !tools.succeeded && tools.exit != GitResult.notStartedExit { return .failure(installNeeded) }
        }
        let result = await run(git, ["--version"])
        guard result.succeeded,
            let version = GitVersion(versionOutput: String(decoding: result.stdout, as: UTF8.self))
        else {
            return .failure(
                GitProblem(message: Strings.GitProblem.unusable(path: Visible.text(git)), offersInstall: false))
        }
        guard version >= GitSetup.minimumVersion else {
            return .failure(
                GitProblem(
                    message: Strings.GitProblem.tooOld(path: Visible.text(git), version: version.description),
                    offersInstall: false))
        }
        return .success(GitReader(runner: ports.runner, setup: setup))
    }

    private func refreshAll() {
        guard reader != nil else { return }
        for repo in repos { repo.refresh() }
    }

    /// Queues an automatic fetch of each repo that is due, unless offline (§5.2).
    private func fetchDue() {
        guard reader != nil, !isOffline else { return }
        for repo in repos { repo.fetchIfDue(now: clock.now) }
    }

    /// Every 5 minutes, also with the window closed: reads every repo, and fetches those due.
    private func scheduleFetchRound() {
        fetchRound?.cancel()
        fetchRound = ports.scheduler.schedule(at: clock.now.addingTimeInterval(Self.fetchInterval)) { [weak self] in
            guard let self else { return }
            self.refreshAll()
            self.fetchDue()
            self.scheduleFetchRound()
        }
    }

    /// A repo for the list. A new or relocated one isn't `fetchedByUser` (§5.2).
    private func makeItem(_ id: RepoID, allowedConfig: [String], fetchedByUser: Bool = false) -> RepoItem {
        let item = RepoItem(id: id, allowedConfig: allowedConfig, fetchedByUser: fetchedByUser, slots: slots)
        item.model = self
        return item
    }

    /// After repos were added, replaced or removed: names, file, and a first read of new ones.
    /// New ones aren't fetched: their remote is contacted only once the user fetches (§5.2).
    private func listChanged() {
        updateNames()
        save()
        for repo in repos where repo.state == .loading { repo.refresh() }
    }

    /// Each repo's name is its folder's; when two share one, each gets its parent folder's in
    /// front. Names are shown, so they are made `Visible`.
    private func updateNames() {
        let folderNames = repos.map { ($0.id.path as NSString).lastPathComponent }
        for (repo, folderName) in zip(repos, folderNames) {
            let clashes = folderNames.filter { $0 == folderName }.count > 1
            let parent = ((repo.id.path as NSString).deletingLastPathComponent as NSString).lastPathComponent
            repo.name = Visible.text(clashes && !parent.isEmpty ? "\(parent)/\(folderName)" : folderName)
        }
    }

    /// Why a folder can't be added, in words for the notice.
    private struct Rejection: Error {
        let text: String
    }

    /// The repo `folder` is in, or why it can't be added (§8).
    private func validate(_ folder: URL, reader: GitReader) async -> Result<RepoID, Rejection> {
        let name = Visible.text(folder.lastPathComponent)
        switch await reader.locate(folder.path) {
        case .repo(let top, _): return .success(RepoID(path: top))
        case .notFound: return .failure(Rejection(text: Strings.Adding.notFound(name)))
        case .notAFolder: return .failure(Rejection(text: Strings.Adding.notAFolder(name)))
        case .notARepo: return .failure(Rejection(text: Strings.Adding.notARepo(name)))
        case .bare: return .failure(Rejection(text: Strings.Adding.bare(name)))
        case .refused(let problem): return .failure(Rejection(text: Strings.Adding.gitRefused(name, problem.summary)))
        }
    }
}
