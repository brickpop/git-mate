import Foundation

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

/// The sizes of a repo's changes, for the default message (§5.10).
enum ChangeSizes {
    /// The empty tree's id: what an unborn branch's index is compared with.
    static let emptyTree = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"
    /// How much of an untracked file is read to count its lines.
    static let readLimit = 1 << 20
    /// How much of an untracked file is looked at for a NUL byte, as git does to call it binary.
    static let binaryProbe = 8 << 10

    /// At most this many untracked files have their lines counted, the first by path: the
    /// message names only two files, and a repo can hold thousands that aren't ignored.
    static let untrackedLimit = 200

    /// The arguments of the numstat read, by whether the branch has a commit yet.
    /// `--ignore-submodules=dirty`, as for the status: a diff inside a submodule would run commands
    /// from the submodule's own config (Scan A1).
    static func numstatArguments(unborn: Bool) -> [String] {
        let options = ["--numstat", "-z", "--no-ext-diff", "--no-textconv", "--ignore-submodules=dirty"]
        return unborn ? ["diff", "--cached"] + options + [emptyTree] : ["diff"] + options + ["HEAD"]
    }

    /// Reads `git diff --numstat -z`: `added\tdeleted\tpath\0`, or for a rename
    /// `added\tdeleted\t\0old\0new\0`, counted under the new path. `-\t-` is a binary file.
    static func parseNumstat(_ output: Data) -> [String: ChangeSize] {
        var sizes: [String: ChangeSize] = [:]
        var records = output.split(separator: 0, omittingEmptySubsequences: false)[...]
        while let record = records.popFirst() {
            let fields = record.split(separator: UInt8(ascii: "\t"), maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3 else { continue }
            let added = Int(String(decoding: fields[0], as: UTF8.self))
            let deleted = Int(String(decoding: fields[1], as: UTF8.self))
            var path = fields[2]
            if path.isEmpty {
                // A rename: the old path, then the new one, each its own record.
                guard records.popFirst() != nil, let new = records.popFirst() else { break }
                path = new
            }
            let size =
                if let added, let deleted { ChangeSize(lines: added + deleted, isBinary: false) } else {
                    ChangeSize(lines: 0, isBinary: true)
                }
            sizes[GitPath.string(path)] = size
        }
        return sizes
    }

    /// The size of an untracked file: its lines, counting at most `readLimit` bytes, and binary
    /// when its first 8 KB hold a NUL byte. Only a regular file is read, never through a link
    /// (§9, S3). Nil when it can't be read.
    static func untracked(_ path: String, in repo: String) -> ChangeSize? {
        let full = GitPath.bytes(repo + "/" + path) + Data([0])
        let fd = full.withUnsafeBytes {
            open($0.baseAddress!.assumingMemoryBound(to: CChar.self), O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        }
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while data.count < readLimit {
            let count = buffer.withUnsafeMutableBytes {
                read(fd, $0.baseAddress, min($0.count, readLimit - data.count))
            }
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { break }
            data.append(contentsOf: buffer[0..<count])
        }
        if data.prefix(binaryProbe).contains(0) { return ChangeSize(lines: 0, isBinary: true) }
        let newlines = data.reduce(0) { $1 == UInt8(ascii: "\n") ? $0 + 1 : $0 }
        let lastLineOpen = data.last.map { $0 != UInt8(ascii: "\n") } ?? false
        return ChangeSize(lines: newlines + (lastLineOpen ? 1 : 0), isBinary: false)
    }
}
