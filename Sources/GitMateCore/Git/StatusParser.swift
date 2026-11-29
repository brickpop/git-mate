import Foundation

/// Reads `git status --porcelain=v2 --branch --show-stash -z --untracked-files=all` (§5.1).
public enum StatusParser {
    public enum ParseError: Error, Equatable {
        /// A record that isn't porcelain v2, quoted for the details.
        case unexpected(String)
    }

    /// The status, with `operation` left to the caller (it comes from the git dir, not from git's
    /// output). Changes are sorted by path.
    public static func parse(_ output: Data, operation: Operation? = nil) throws(ParseError) -> RepoStatus {
        var oid = ""
        var head = ""
        var upstreamName: String?
        var aheadBehind: (ahead: Int, behind: Int)?
        var stashCount = 0
        var changes: [Change] = []

        var records = output.split(separator: 0, omittingEmptySubsequences: true)[...]
        while let first = records.popFirst() {
            let record = String(decoding: first, as: UTF8.self)
            if record.hasPrefix("# ") {
                let fields = record.dropFirst(2).split(separator: " ", maxSplits: 1).map(String.init)
                let value = fields.count > 1 ? fields[1] : ""
                switch fields.first {
                case "branch.oid": oid = value
                case "branch.head": head = value
                case "branch.upstream": upstreamName = value
                case "branch.ab": aheadBehind = parseAheadBehind(value)
                case "stash": stashCount = Int(value) ?? 0
                default: break  // headers added by a newer git
                }
                continue
            }
            guard let type = record.first else { continue }
            switch type {
            case "1":
                // 1 XY sub mH mI mW hH hI path
                let fields = record.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: false)
                guard fields.count == 9 else { throw .unexpected(record) }
                let kind = fields[2].hasPrefix("S") ? .submodule : ordinaryKind(fields[1])
                changes.append(Change(path: String(fields[8]), kind: kind))
            case "2":
                // 2 XY sub mH mI mW hH hI Xscore path, then the original path as the next record
                let fields = record.split(separator: " ", maxSplits: 9, omittingEmptySubsequences: false)
                guard fields.count == 10, let original = records.popFirst() else { throw .unexpected(record) }
                let kind: ChangeKind = fields[2].hasPrefix("S") ? .submodule : .renamed
                changes.append(
                    Change(path: String(fields[9]), origPath: String(decoding: original, as: UTF8.self), kind: kind))
            case "u":
                // u XY sub m1 m2 m3 mW h1 h2 h3 path
                let fields = record.split(separator: " ", maxSplits: 10, omittingEmptySubsequences: false)
                guard fields.count == 11 else { throw .unexpected(record) }
                changes.append(Change(path: String(fields[10]), kind: .conflicted))
            case "?":
                let path = String(record.dropFirst(2))
                changes.append(Change(path: path, kind: .untracked, looksSecret: SecretNames.matches(path)))
            case "!":
                continue  // ignored files: only with --ignored, which GitMate never passes
            default:
                throw .unexpected(record)
            }
        }

        let headValue: Head
        if head == "(detached)" {
            headValue = .detached(oid: oid)
        } else if oid == "(initial)" {
            headValue = .unborn(head)
        } else {
            headValue = .branch(head)
        }
        // An upstream with no ahead/behind line no longer exists: it was deleted on the remote.
        let upstream = upstreamName.map { name in
            Upstream(
                name: name, ahead: aheadBehind?.ahead ?? 0, behind: aheadBehind?.behind ?? 0, gone: aheadBehind == nil)
        }
        return RepoStatus(
            head: headValue, upstream: upstream, changes: changes.sorted { $0.path < $1.path },
            stashCount: stashCount, operation: operation)
    }

    /// "+2 -1" → (2, 1)
    private static func parseAheadBehind(_ value: String) -> (ahead: Int, behind: Int)? {
        let parts = value.split(separator: " ")
        guard parts.count == 2, let ahead = Int(parts[0].dropFirst()), let behind = Int(parts[1].dropFirst())
        else { return nil }
        return (ahead, behind)
    }

    /// The kind of an ordinary change from its XY (index, work tree) letters. What the work tree
    /// holds wins: a file added then deleted from the work tree is deleted.
    private static func ordinaryKind(_ xy: Substring) -> ChangeKind {
        let index = xy.first ?? "."
        let tree = xy.dropFirst().first ?? "."
        if tree == "D" || (index == "D" && tree == ".") { return .deleted }
        if index == "A" { return .added }
        if index == "T" || tree == "T" { return .typeChanged }
        return .modified
    }
}

/// The file names that look like secrets (§3.3): `.env*`, `*.pem`, `*.key`, `id_rsa*`, `*.p12`,
/// case-insensitive, on the file name only.
public enum SecretNames {
    public static func matches(_ path: String) -> Bool {
        let name = (path.split(separator: "/").last.map(String.init) ?? path).lowercased()
        return name.hasPrefix(".env") || name.hasPrefix("id_rsa") || name.hasSuffix(".pem")
            || name.hasSuffix(".key") || name.hasSuffix(".p12")
    }
}

/// An `operation` from the files git leaves in the git dir while it is in progress (§5.1).
public enum OperationProbe {
    /// The files to look for, in this order. The rebase folders come first: a rebase that stopped
    /// can leave other marker files beside them.
    static let markers: [(file: String, operation: Operation)] = [
        ("rebase-merge", .rebasing), ("rebase-apply", .rebasing), ("MERGE_HEAD", .merging),
        ("CHERRY_PICK_HEAD", .cherryPicking), ("REVERT_HEAD", .reverting), ("BISECT_LOG", .bisecting),
    ]

    public static func operation(gitDir: String) -> Operation? {
        markers.first { FileManager.default.fileExists(atPath: gitDir + "/" + $0.file) }?.operation
    }
}
