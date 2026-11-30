import Foundation

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

/// Which git GitMate runs, and with which environment (§4.2). Found once, at `start()`.
public struct GitSetup: Equatable, Sendable {
    /// The git binary, by absolute path.
    public let git: String
    /// The cleaned environment every run starts from (`cleaned(_:)`).
    public let environment: [String: String]

    /// macOS's git until the Command Line Tools are installed: a stub that asks to install them.
    public static let stubPath = "/usr/bin/git"
    /// Says whether the Command Line Tools are installed (`-p`), and installs them (`--install`).
    public static let xcodeSelect = "/usr/bin/xcode-select"

    /// The oldest git GitMate works with: `status --show-stash` needs 2.35.
    public static let minimumVersion = GitVersion(major: 2, minor: 35, patch: 0)

    /// The environment for one run: this setup's, plus what every run adds (§4.2), plus
    /// `GIT_OPTIONAL_LOCKS=0` for background work, so a status never takes `index.lock` (§4.3).
    public func environment(background: Bool) -> [String: String] {
        var result = environment
        result["GIT_TERMINAL_PROMPT"] = "0"
        result["GIT_EDITOR"] = ":"
        result["GIT_PAGER"] = "cat"
        if background {
            result["GIT_OPTIONAL_LOCKS"] = "0"
            // No credential window for work the user didn't start (lead, §4.2): Git Credential
            // Manager and ssh fail instead of asking. Git's own askpass is off in
            // `RepoConfig.backgroundOverrides`.
            result["GCM_INTERACTIVE"] = "never"
            result["SSH_ASKPASS_REQUIRE"] = "never"
            result["SSH_ASKPASS"] = ""
        }
        return result
    }

    // MARK: The environment

    /// The `GIT_*` variables that pass from the shell to git: how to reach and sign in to
    /// remotes, which config files to read, and who commits. Every other `GIT_*` is dropped, so
    /// none of `GIT_DIR`, `GIT_WORK_TREE`, `GIT_CONFIG_PARAMETERS` or `GIT_TRACE*` gets through.
    static let keptGitVariables: Set<String> = [
        "GIT_SSH", "GIT_SSH_COMMAND", "GIT_SSH_VARIANT", "GIT_CONFIG_GLOBAL", "GIT_CONFIG_SYSTEM",
        "GIT_CONFIG_NOSYSTEM", "GIT_AUTHOR_NAME", "GIT_AUTHOR_EMAIL", "GIT_AUTHOR_DATE", "GIT_COMMITTER_NAME",
        "GIT_COMMITTER_EMAIL", "GIT_COMMITTER_DATE",
    ]

    /// `environment` with every `GIT_*` variable dropped except `keptGitVariables`, and every PATH
    /// entry that isn't an absolute path dropped.
    public static func cleaned(_ environment: [String: String]) -> [String: String] {
        var result = environment.filter { key, _ in !key.hasPrefix("GIT_") || keptGitVariables.contains(key) }
        if let path = result["PATH"] {
            result["PATH"] = path.split(separator: ":").filter { $0.hasPrefix("/") }.joined(separator: ":")
        }
        return result
    }

    /// The first `git` on `path` that is a regular, executable file in a safe folder
    /// (`ShellEnvironment.isSafeFolder`), with its links resolved. Nil when there is none.
    public static func findGit(path: String) -> String? {
        for folder in path.split(separator: ":") where folder.hasPrefix("/") {
            let candidate = String(folder) + "/git"
            guard let real = SecureFile.realPath(candidate) else { continue }
            var info = stat()
            guard stat(real, &info) == 0, info.st_mode & S_IFMT == S_IFREG, access(real, X_OK) == 0,
                ShellEnvironment.isSafeFolder((real as NSString).deletingLastPathComponent)
            else { continue }
            return real
        }
        return nil
    }
}

/// A git version, from `git --version`.
public struct GitVersion: Comparable, Sendable {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// "git version 2.39.5 (Apple Git-154)" → 2.39.5. Nil for anything else.
    public init?(versionOutput: String) {
        let prefix = "git version "
        guard versionOutput.hasPrefix(prefix) else { return nil }
        let number = versionOutput.dropFirst(prefix.count).prefix { $0.isNumber || $0 == "." }
        let parts = number.split(separator: ".").compactMap { Int($0) }
        guard parts.count >= 2 else { return nil }
        self.init(major: parts[0], minor: parts[1], patch: parts.count > 2 ? parts[2] : 0)
    }

    public static func < (a: GitVersion, b: GitVersion) -> Bool {
        (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
    }

    public var description: String { "\(major).\(minor).\(patch)" }
}
