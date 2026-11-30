/// Which changes are ticked (§3.3): kept as the paths the user unticked, so a new file arrives
/// ticked and an unticked one stays unticked across refreshes. Pure functions, tested.
enum SelectionRules {
    /// `unselected` and the secret-looking paths already seen, after a new status: paths that
    /// are gone are dropped, and a secret-looking file seen for the first time starts unticked.
    /// Once the user ticks it, it stays ticked.
    static func updated(
        unselected: Set<String>, seenSecrets: Set<String>, changes: [Change]
    ) -> (unselected: Set<String>, seenSecrets: Set<String>) {
        let paths = Set(changes.map(\.path))
        var unselected = unselected.intersection(paths)
        var seen = seenSecrets.intersection(paths)
        for change in changes where change.looksSecret && !seen.contains(change.path) {
            seen.insert(change.path)
            unselected.insert(change.path)
        }
        return (unselected, seen)
    }

    /// After a successful commit, every file left is ticked again, except the secret-looking
    /// files the user kept unticked.
    static func afterCommit(unselected: Set<String>, changes: [Change]) -> Set<String> {
        let secrets = Set(changes.filter(\.looksSecret).map(\.path))
        return unselected.intersection(secrets)
    }

    /// The changes that can be ticked: a conflicted file can't.
    static func tickable(_ changes: [Change]) -> [Change] {
        changes.filter { $0.kind != .conflicted }
    }
}

/// How much a file changed, to rank it in the default message (§5.10).
public struct ChangeSize: Equatable, Sendable {
    /// Lines added plus lines deleted; for an untracked file, its lines.
    public let lines: Int
    public let isBinary: Bool

    public init(lines: Int, isBinary: Bool) {
        self.lines = lines
        self.isBinary = isBinary
    }
}

/// The default commit message (§5.10, CEO): `Update a`, `Update a and b`, or
/// `Update a, b and N more`, the largest changes first.
public enum CommitMessage {
    public static func standard(for selected: [Change], sizes: [String: ChangeSize]) -> String {
        guard !selected.isEmpty else { return "" }
        // Text files by changed lines, most first; binary files after them; ties, and files whose
        // size isn't known yet, keep the list's order (by path).
        let ranked = selected.enumerated().sorted { a, b in
            let sizeA = sizes[a.element.path]
            let sizeB = sizes[b.element.path]
            let binaryA = sizeA?.isBinary ?? false
            let binaryB = sizeB?.isBinary ?? false
            if binaryA != binaryB { return !binaryA }
            let linesA = binaryA ? 0 : sizeA?.lines ?? 0
            let linesB = binaryB ? 0 : sizeB?.lines ?? 0
            if linesA != linesB { return linesA > linesB }
            return a.offset < b.offset
        }.map(\.element)

        let named = Array(ranked.prefix(2))
        let fileNames = named.map { fileName($0.path) }
        // Two named files with the same name are named by their path from the root.
        let clash = fileNames.count == 2 && fileNames[0] == fileNames[1]
        let names = named.map { oneLine(clash ? $0.path : fileName($0.path)) }
        switch ranked.count {
        case 1: return Strings.Message.update(names[0])
        case 2: return Strings.Message.update(names[0], names[1])
        default: return Strings.Message.update(names[0], names[1], more: ranked.count - 2)
        }
    }

    private static func fileName(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    /// The name as it goes in a one-line message: what `Visible` would escape is dropped (S5),
    /// and a byte that isn't UTF-8 becomes U+FFFD.
    static func oneLine(_ name: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in name.unicodeScalars {
            if GitPath.keptByte(scalar) != nil {
                result.append("\u{FFFD}")
            } else if Visible.text(String(scalar)) == String(scalar) || scalar == "\\" {
                result.append(scalar)
            }
        }
        return String(result)
    }
}
