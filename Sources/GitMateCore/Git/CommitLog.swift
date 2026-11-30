import Foundation

/// Reads a repo's recent commits (§5.9).
enum CommitLog {
    static let limit = 10

    /// Every field ends with NUL, which no commit text can hold: hash, short hash, author, time,
    /// subject. `--no-show-signature`: a global `log.showSignature` would run gpg for each commit
    /// and put its output among the fields.
    static let logArguments = [
        "log", "-n", String(limit), "--no-show-signature", "--format=%H%x00%h%x00%an%x00%at%x00%s%x00",
    ]

    /// The unpushed commits' hashes, one per line: only when the branch is ahead of its upstream.
    static let unpushedArguments = ["rev-list", "-n", String(limit), "@{upstream}..HEAD"]

    /// With no upstream: the hashes of the commits no remote-tracking branch has.
    static let onNoRemoteArguments = ["rev-list", "-n", String(limit), "HEAD", "--not", "--remotes"]

    /// The commits in `output`, newest first, each pushed unless its hash is in `unpushed`. Nil
    /// when the output isn't what `logArguments` asks for.
    static func parse(_ output: Data, isPushed: (String) -> Bool) -> [Commit]? {
        var fields = output.split(separator: 0, omittingEmptySubsequences: false).map {
            String(decoding: $0, as: UTF8.self)
        }
        // git ends each commit's record with a newline, which then starts the next hash.
        if fields.last?.allSatisfy(\.isNewline) == true { fields.removeLast() }
        guard fields.count % 5 == 0 else { return nil }
        var commits: [Commit] = []
        for start in stride(from: 0, to: fields.count, by: 5) {
            let hash = fields[start].trimmingCharacters(in: .newlines)
            guard !hash.isEmpty, hash.allSatisfy(\.isHexDigit), let time = TimeInterval(fields[start + 3]) else {
                return nil
            }
            commits.append(
                Commit(
                    hash: hash, shortHash: fields[start + 1], author: Visible.text(fields[start + 2]),
                    date: Date(timeIntervalSince1970: time), subject: Visible.text(fields[start + 4]),
                    isPushed: isPushed(hash)))
        }
        return commits
    }
}
