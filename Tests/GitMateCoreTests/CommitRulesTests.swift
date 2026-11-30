import Foundation
import Testing

@testable import GitMateCore

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

/// The selection (§3.3), the default message (§5.10), sizes and ⌘↩ (§3.1).
@Suite struct CommitRulesTests {
    private func change(_ path: String, _ kind: ChangeKind = .modified) -> Change {
        Change(path: path, kind: kind, looksSecret: kind == .untracked && SecretNames.matches(path))
    }

    // MARK: Selection

    @Test func newFilesArriveTickedAndUntickedOnesStayUnticked() {
        var (unselected, seen) = SelectionRules.updated(unselected: [], seenSecrets: [], changes: [change("a")])
        #expect(unselected == [])
        unselected.insert("a")
        (unselected, seen) = SelectionRules.updated(
            unselected: unselected, seenSecrets: seen, changes: [change("a"), change("b")])
        #expect(unselected == ["a"])
        // A file that is gone leaves the selection.
        (unselected, seen) = SelectionRules.updated(unselected: unselected, seenSecrets: seen, changes: [change("b")])
        #expect(unselected == [])
    }

    @Test func aSecretLookingFileStartsUntickedOnce() {
        let env = change(".env", .untracked)
        var (unselected, seen) = SelectionRules.updated(unselected: [], seenSecrets: [], changes: [env, change("a")])
        #expect(unselected == [".env"])
        // The user ticks it: it stays ticked.
        unselected.remove(".env")
        (unselected, seen) = SelectionRules.updated(unselected: unselected, seenSecrets: seen, changes: [env])
        #expect(unselected == [])
        // Gone, then back: it is new again, and unticked.
        (unselected, seen) = SelectionRules.updated(unselected: unselected, seenSecrets: seen, changes: [])
        (unselected, seen) = SelectionRules.updated(unselected: unselected, seenSecrets: seen, changes: [env])
        #expect(unselected == [".env"])
    }

    @Test func afterACommitOnlyTheSecretsStayUnticked() {
        let changes = [change(".env", .untracked), change("a"), change("notes.txt", .untracked)]
        #expect(SelectionRules.afterCommit(unselected: [".env", "a", "notes.txt"], changes: changes) == [".env"])
    }

    // MARK: The default message

    @Test func theMessageNamesUpToTwoFiles() {
        #expect(CommitMessage.standard(for: [], sizes: [:]) == "")
        #expect(CommitMessage.standard(for: [change("Sources/App.swift")], sizes: [:]) == "Update App.swift")
        #expect(CommitMessage.standard(for: [change("a.md"), change("b.md")], sizes: [:]) == "Update a.md and b.md")
        let five = ["a", "b", "c", "d", "e"].map { change($0) }
        #expect(CommitMessage.standard(for: five, sizes: [:]) == "Update a, b and 3 more")
    }

    @Test func theLargestChangesComeFirstAndBinaryFilesLast() {
        let files = ["small.txt", "big.txt", "image.png", "tie-b.txt", "tie-a.txt", "unknown.txt"].map { change($0) }
        let sizes: [String: ChangeSize] = [
            "small.txt": ChangeSize(lines: 2, isBinary: false), "big.txt": ChangeSize(lines: 90, isBinary: false),
            "image.png": ChangeSize(lines: 0, isBinary: true), "tie-b.txt": ChangeSize(lines: 2, isBinary: false),
            "tie-a.txt": ChangeSize(lines: 2, isBinary: false),
        ]
        #expect(CommitMessage.standard(for: files, sizes: sizes) == "Update big.txt, small.txt and 4 more")
        // Binary files rank after every text file, even an unknown one.
        let binaryFirst = [change("logo.png"), change("readme.md")]
        #expect(
            CommitMessage.standard(for: binaryFirst, sizes: ["logo.png": ChangeSize(lines: 0, isBinary: true)])
                == "Update readme.md and logo.png")
    }

    @Test func twoNamedFilesWithTheSameNameAreNamedByPath() {
        let files = [change("app/index.ts"), change("web/index.ts"), change("other.ts")]
        #expect(CommitMessage.standard(for: files, sizes: [:]) == "Update app/index.ts, web/index.ts and 1 more")
        // Only the named files count: a third index.ts further down doesn't.
        let named = [change("a/x.ts"), change("b/y.ts"), change("c/x.ts")]
        #expect(CommitMessage.standard(for: named, sizes: [:]) == "Update x.ts, y.ts and 1 more")
    }

    @Test func theMessageIsOneLineWithNothingHidden() {
        let odd = change("two\nlines\u{202E}gpj.exe")
        #expect(CommitMessage.standard(for: [odd], sizes: [:]) == "Update twolinesgpj.exe")
        let latin1 = change(GitPath.string(Data([0x72, 0xE9, 0x2E, 0x74, 0x78, 0x74])))
        #expect(CommitMessage.standard(for: [latin1], sizes: [:]) == "Update r\u{FFFD}.txt")
        #expect(CommitMessage.standard(for: [change("a\\b.txt")], sizes: [:]) == "Update a\\b.txt")
    }

    // MARK: Sizes

    @Test func numstatCountsAddedPlusDeletedAndRenamesUnderTheNewPath() {
        let output = Data("3\t1\ta.txt\0-\t-\tlogo.png\0005\t2\t\0old name.txt\0new name.txt\0".utf8)
        #expect(
            ChangeSizes.parseNumstat(output) == [
                "a.txt": ChangeSize(lines: 4, isBinary: false), "logo.png": ChangeSize(lines: 0, isBinary: true),
                "new name.txt": ChangeSize(lines: 7, isBinary: false),
            ])
    }

    @Test func untrackedFilesAreCountedSafely() throws {
        let temp = TempFolder()
        temp.write("three.txt", "a\nb\nc")
        temp.write("two.txt", "a\nb\n")
        temp.write("empty.txt", "")
        try Data([0x41, 0, 0x42]).write(to: URL(fileURLWithPath: temp.at("bin.dat")))
        try Data(repeating: UInt8(ascii: "\n"), count: 3 << 20).write(to: URL(fileURLWithPath: temp.at("huge.txt")))
        try FileManager.default.createSymbolicLink(atPath: temp.at("link.txt"), withDestinationPath: temp.at("two.txt"))
        mkfifo(temp.at("pipe"), 0o600)

        func size(_ name: String) -> ChangeSize? { ChangeSizes.untracked(name, in: temp.path) }
        #expect(size("three.txt") == ChangeSize(lines: 3, isBinary: false))
        #expect(size("two.txt") == ChangeSize(lines: 2, isBinary: false))
        #expect(size("empty.txt") == ChangeSize(lines: 0, isBinary: false))
        #expect(size("bin.dat") == ChangeSize(lines: 0, isBinary: true))
        #expect(size("huge.txt") == ChangeSize(lines: 1 << 20, isBinary: false))  // the first 1 MB only
        #expect(size("link.txt") == nil)  // never through a link
        #expect(size("pipe") == nil)  // a regular file only, and opening it doesn't wait
        #expect(size("missing.txt") == nil)
    }

    // MARK: ⌘↩

    private func ready(
        ahead: Int? = 0, behind: Int = 0, changes: [Change] = [], operation: GitMateCore.Operation? = nil
    ) -> RepoState {
        .ready(
            RepoStatus(
                head: .branch("main"),
                upstream: ahead.map { Upstream(name: "origin/main", ahead: $0, behind: behind, gone: false) },
                changes: changes, stashCount: 0, operation: operation))
    }

    private func commandReturn(_ state: RepoState, selected: [Change]? = nil, message: String = "Fix") -> CommandReturn
    {
        let changes = if case .ready(let status) = state { status.changes } else { [Change]() }
        return RepoRules.commandReturn(state: state, activity: nil, selected: selected ?? changes, message: message)
    }

    @Test func commandReturnCommitsThenPushesAndNeverPulls() {
        let changed = [change("a")]
        #expect(commandReturn(ready(ahead: 2, changes: changed)) == .commit)  // never pushes with changes
        #expect(commandReturn(ready(changes: changed), selected: []) == .none(reason: "Select a file first"))
        #expect(commandReturn(ready(changes: changed), message: "") == .none(reason: "Write a message first"))
        #expect(commandReturn(ready(ahead: 2)) == .push)
        #expect(commandReturn(ready(ahead: nil)) == .push)  // publish
        #expect(commandReturn(ready(ahead: 0, behind: 2)) == .none(reason: "Nothing to commit or push. Pull with ⇧⌘P."))
        #expect(commandReturn(ready(ahead: 1, behind: 2)) == .none(reason: "Merge first"))
        #expect(commandReturn(ready()) == .none(reason: "Nothing to commit or push."))
        #expect(commandReturn(.loading) == .none(reason: "Nothing to commit or push."))
        #expect(
            commandReturn(ready(changes: changed, operation: .merging))
                == .none(reason: "A merge is in progress in this repo."))
        let busy = RepoRules.commandReturn(
            state: ready(changes: changed), activity: .commit, selected: changed, message: "Fix")
        #expect(busy == .none(reason: "Committing…"))
    }

    @Test func behindWithChangesStillCommits() {
        // Committing while behind is allowed (layout §(c)); the notice suggests pulling first.
        #expect(commandReturn(ready(ahead: 0, behind: 3, changes: [change("a")])) == .commit)
    }
}
