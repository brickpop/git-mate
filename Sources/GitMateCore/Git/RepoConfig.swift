/// The repo's own config, checked before any background work (§4.4).
///
/// A repo's `.git/config` can run commands in a background read (`filter.*.clean` in a status,
/// `core.sshCommand` in a fetch). So only the keys `git init` and `git clone` write, and a few
/// more GitMate knows to be harmless, may be there. Every other key is an "extra" line, which the
/// user must allow before GitMate runs anything in the background for that repo.
public enum RepoConfig {
    /// Read with `git config --list --show-scope -z`.
    public static let listArguments = ["config", "--list", "--show-scope", "-z"]

    /// Keys allowed as they are. git writes section and key names in lowercase.
    static let allowedKeys: Set<String> = [
        "core.repositoryformatversion", "core.filemode", "core.bare", "core.logallrefupdates", "core.ignorecase",
        "core.precomposeunicode", "extensions.objectformat", "extensions.worktreeconfig", "user.name", "user.email",
        // Background commands override these two (`backgroundOverrides`).
        "core.hookspath", "core.fsmonitor",
    ]

    /// `-c` options every background command starts with: no hooks, no fsmonitor command, and no
    /// credential prompt (a global `core.askPass` would show a window).
    public static let backgroundOverrides = [
        "-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false", "-c", "core.askPass=", "-c",
        "credential.interactive=false",
    ]

    /// The repo's own entries (local and worktree scope) that aren't allowed, as `key=value`
    /// lines exactly as git has them, sorted. Empty: background work may run. They are compared
    /// and saved as they are; only what is shown is made `Visible`.
    public static func extraLines(_ output: [UInt8]) -> [String] {
        var extras: [String] = []
        var fields = output.split(separator: 0, omittingEmptySubsequences: false)[...]
        while let scope = fields.popFirst(), let entry = fields.popFirst() {
            guard scope.elementsEqual("local".utf8) || scope.elementsEqual("worktree".utf8) else { continue }
            let text = String(decoding: entry, as: UTF8.self)
            // "key\nvalue"; a key with no value at all ("[core] bare") has no newline.
            let parts = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            let key = String(parts[0])
            let value = parts.count > 1 ? String(parts[1]) : nil
            if !isAllowed(key: key, value: value) {
                extras.append(value.map { "\(key)=\($0)" } ?? key)
            }
        }
        return extras.sorted()
    }

    static func isAllowed(key: String, value: String?) -> Bool {
        if allowedKeys.contains(key) { return true }
        // section.subsection.name: the subsection may hold dots, so split at the first and last.
        guard let first = key.firstIndex(of: "."), let last = key.lastIndex(of: "."), first < last else {
            return false
        }
        let section = key[..<first]
        let subsection = String(key[key.index(after: first)..<last])
        let name = key[key.index(after: last)...]
        switch (section, name) {
        case ("remote", "url"), ("remote", "pushurl"), ("branch", "remote"), ("branch", "merge"),
            ("submodule", "url"), ("submodule", "active"):
            return true
        case ("remote", "fetch"):
            return value.map { fetchStaysInRemote($0, remote: subsection) } ?? false
        default:
            return false
        }
    }

    /// A fetch refspec whose destination is under `refs/remotes/<remote>/`: a fetch only writes
    /// that remote's remote-tracking refs.
    static func fetchStaysInRemote(_ refspec: String, remote: String) -> Bool {
        let spec = refspec.hasPrefix("+") ? refspec.dropFirst() : Substring(refspec)
        let sides = spec.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard sides.count == 2 else { return false }
        let destination = sides[1]
        return destination.hasPrefix("refs/remotes/\(remote)/") && !destination.contains("..")
    }
}
