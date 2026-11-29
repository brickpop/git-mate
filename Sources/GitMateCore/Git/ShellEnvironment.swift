import Foundation

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

/// The environment of the user's terminal, for git (§4.2). An app opened from Finder gets only
/// `PATH=/usr/bin:/bin:/usr/sbin:/sbin`, which breaks hooks that use nvm or `git lfs`. A login
/// shell run with `-c` doesn't read the files an interactive one does (`.zshrc`, `.bashrc`,
/// fish's config), and that is where most people set their PATH. So the login shell runs once as
/// an interactive login shell and prints its environment, as VS Code does, and git runs with that.
public enum ShellEnvironment {
    /// Variables that belong to the shell that printed them, not to the user.
    static let dropped: Set<String> = ["PWD", "OLDPWD", "SHLVL", "_"]

    /// The command the shell runs: the environment, NUL-separated, between two marker lines.
    /// Only `printf`, `env -0` and `;`, so fish, zsh and bash all run it the same way. It holds
    /// nothing from the user.
    static func script(marker: String) -> String {
        "printf '\\n%s\\n' \(marker)_BEGIN; env -0; printf '\\n%s\\n' \(marker)_END"
    }

    /// The variables printed between the markers. Anything before or after them (a greeting, a
    /// prompt, an rc file's messages) is ignored. Nil without both markers, or with no variables.
    static func parse(_ output: Data, marker: String) -> [String: String]? {
        let begin = Data("\n\(marker)_BEGIN\n".utf8)
        // The end follows the NUL of the last variable; a value can't start a record with "\n".
        let end = Data("\0\n\(marker)_END\n".utf8)
        guard let start = output.range(of: begin)?.upperBound,
            let stop = output.range(of: end, in: start..<output.endIndex)?.lowerBound
        else { return nil }
        var environment: [String: String] = [:]
        for record in output[start..<stop].split(separator: 0) {
            guard let equals = record.firstIndex(of: UInt8(ascii: "=")), equals > record.startIndex,
                let key = String(data: record[record.startIndex..<equals], encoding: .utf8),
                let value = String(data: record[(equals + 1)...], encoding: .utf8),
                !dropped.contains(key)
            else { continue }
            environment[key] = value
        }
        return environment.isEmpty ? nil : environment
    }

    /// Where package managers put tools, in the order they are added to PATH.
    static func usualFolders(home: String) -> [String] {
        [
            "/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", home + "/.local/bin", home + "/.cargo/bin",
            home + "/go/bin",
        ]
    }

    /// `path` with each of `folders` it lacks added at the end, in order: never before what the
    /// user set. Only a safe folder is added (`isSafeFolder`).
    static func appendingFolders(_ folders: [String], to path: String) -> String {
        var parts = path.split(separator: ":", omittingEmptySubsequences: true).map(String.init)
        for folder in folders where !parts.contains(folder) && isSafeFolder(folder) {
            parts.append(folder)
        }
        return parts.joined(separator: ":")
    }

    /// A folder that exists and that nobody but root and the user can change: its real path
    /// (links resolved), and every folder from / down to it, pass `isSafeChain`.
    static func isSafeFolder(_ path: String) -> Bool {
        guard let real = SecureFile.realPath(path) else { return false }
        var info = stat()
        guard stat(real, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return false }
        var chain: [(owner: uid_t, mode: mode_t)] = []
        var folder = ""
        for part in [""] + real.split(separator: "/").map(String.init) {
            folder = part.isEmpty ? "/" : (folder == "/" ? "/" : folder + "/") + part
            guard lstat(folder, &info) == 0 else { return false }
            chain.append((info.st_uid, info.st_mode))
        }
        return isSafeChain(chain, user: getuid())
    }

    /// The folders from / down to a target, in order. Each is owned by root or `user` and not
    /// group- or world-writable. Only a sticky, world-writable folder like /tmp may be shared,
    /// and then only when the next folder down is `user`'s: others can't rename or remove it.
    static func isSafeChain(_ chain: [(owner: uid_t, mode: mode_t)], user: uid_t) -> Bool {
        var underSticky = false
        for (index, folder) in chain.enumerated() {
            if underSticky && folder.owner != user { return false }
            underSticky = false
            if isSafe(owner: folder.owner, mode: folder.mode, user: user) { continue }
            let isLast = index == chain.count - 1
            let ownedWell = folder.owner == 0 || folder.owner == user
            guard !isLast, ownedWell, folder.mode & S_ISVTX != 0 else { return false }
            underSticky = true
        }
        return !chain.isEmpty
    }

    /// Owned by root or `user`, and not group- or world-writable.
    static func isSafe(owner: uid_t, mode: mode_t, user: uid_t) -> Bool {
        (owner == 0 || owner == user) && mode & (S_IWGRP | S_IWOTH) == 0
    }

    /// How long the shell may take: an rc file that waits for input, or a slow one, ends the read.
    static let timeout: Duration = .seconds(5)

    /// The login shell's environment, read once through `runner`: `<shell> -l -i -c <script>`,
    /// run from `home` with `base` (the app's own environment). Nil when the shell fails, takes
    /// longer than `timeout`, or prints no environment.
    static func read(
        runner: ProcessRunner, shell: String, home: String, base: [String: String]
    ) async -> [String: String]? {
        let marker = "GITMATE_ENV_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let request = GitRequest(
            executable: shell, arguments: ["-l", "-i", "-c", script(marker: marker)], directory: home,
            environment: base, timeout: timeout, background: true)
        let result = await runner.run(request)
        return parse(result.stdout, marker: marker)
    }

    /// The environment git runs with (§4.2): the login shell's, or, when it can't be read, `base`
    /// with the usual folders added at the end of PATH. Then cleaned (`GitSetup.cleaned`).
    static func forGit(
        runner: ProcessRunner, shell: String, home: String, base: [String: String]
    ) async -> [String: String] {
        if let shellEnvironment = await read(runner: runner, shell: shell, home: home, base: base) {
            return GitSetup.cleaned(shellEnvironment)
        }
        var fallback = base
        fallback["PATH"] = appendingFolders(
            usualFolders(home: home), to: base["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        return GitSetup.cleaned(fallback)
    }

    /// The login shell from the user database, or /bin/zsh, macOS's default.
    public static var loginShell: String {
        guard let entry = getpwuid(getuid()), let shell = entry.pointee.pw_shell else { return "/bin/zsh" }
        let path = String(cString: shell)
        return path.hasPrefix("/") ? path : "/bin/zsh"
    }
}
