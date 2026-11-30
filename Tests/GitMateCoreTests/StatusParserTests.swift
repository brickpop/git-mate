import Foundation
import Testing

@testable import GitMateCore

/// The porcelain v2 parser, on what the real git prints (§5.1).
@Suite struct StatusParserTests {
    private let box = GitSandbox()

    /// The parsed status of `repo`, as GitMate reads it.
    private func status(_ repo: String) throws -> RepoStatus {
        let output = box.git(
            ["status", "--porcelain=v2", "--branch", "--show-stash", "-z", "--untracked-files=all"], in: repo)
        return try StatusParser.parse(Data(output.utf8))
    }

    @Test func aCleanRepoWithoutAnUpstream() throws {
        let repo = box.repo("clean")
        let parsed = try status(repo)
        #expect(parsed.head == .branch("main"))
        #expect(parsed.upstream == nil)
        #expect(parsed.changes.isEmpty && parsed.stashCount == 0 && parsed.operation == nil)
    }

    @Test func everyKindOfChangeSortedByPath() throws {
        let repo = box.repo("kinds")
        for name in ["modified.txt", "deleted.txt", "old-name.txt", "staged-deleted.txt"] {
            box.temp.write("kinds/\(name)", "\(name)\n")
        }
        box.git(["add", "."], in: repo)
        box.git(["commit", "-q", "-m", "Files"], in: repo)
        box.temp.write("kinds/modified.txt", "changed\n")
        try FileManager.default.removeItem(atPath: repo + "/deleted.txt")
        box.git(["rm", "-q", "staged-deleted.txt"], in: repo)
        box.git(["mv", "old-name.txt", "new name.txt"], in: repo)
        box.temp.write("kinds/added.txt", "new\n")
        box.git(["add", "added.txt"], in: repo)
        box.temp.write("kinds/sub folder/untracked file.txt", "u\n")
        box.temp.write("kinds/.env", "SECRET=1\n")

        let changes = try status(repo).changes
        #expect(
            changes == [
                Change(path: ".env", kind: .untracked, looksSecret: true),
                Change(path: "added.txt", kind: .added),
                Change(path: "deleted.txt", kind: .deleted),
                Change(path: "modified.txt", kind: .modified),
                Change(path: "new name.txt", origPath: "old-name.txt", kind: .renamed),
                Change(path: "staged-deleted.txt", kind: .deleted),
                Change(path: "sub folder/untracked file.txt", kind: .untracked),
            ])
    }

    @Test func oddFileNamesArentSplitOrPatterns() throws {
        let repo = box.repo("odd")
        let names = ["with space.txt", "tab\there.txt", "new\nline.txt", ":(glob)*", "ünïcødé.txt", "-dash"]
        for name in names { box.temp.write("odd/\(name)", "x\n") }
        let paths = try status(repo).changes.map(\.path)
        #expect(paths == names.sorted())
    }

    @Test func aheadBehindAndAGoneUpstream() throws {
        let remote = box.repo("remote")
        let clone = box.temp.at("clone")
        box.git(["clone", "-q", remote, clone], in: box.temp.path)
        #expect(try status(clone).upstream == Upstream(name: "origin/main", ahead: 0, behind: 0, gone: false))

        box.git(["commit", "-q", "--allow-empty", "-m", "Remote"], in: remote)
        box.git(["fetch", "-q"], in: clone)
        box.git(["commit", "-q", "--allow-empty", "-m", "Local 1"], in: clone)
        box.git(["commit", "-q", "--allow-empty", "-m", "Local 2"], in: clone)
        #expect(try status(clone).upstream == Upstream(name: "origin/main", ahead: 2, behind: 1, gone: false))

        box.git(["switch", "-q", "-c", "feature"], in: remote)
        box.git(["fetch", "-q"], in: clone)
        box.git(["switch", "-q", "-c", "topic", "--track", "origin/feature"], in: clone)
        box.git(["switch", "-q", "main"], in: remote)
        box.git(["branch", "-q", "-D", "feature"], in: remote)
        box.git(["fetch", "-q", "--prune"], in: clone)
        #expect(try status(clone).upstream == Upstream(name: "origin/feature", ahead: 0, behind: 0, gone: true))
    }

    @Test func detachedUnbornAndStashed() throws {
        let repo = box.repo("states")
        let oid = box.git(["rev-parse", "HEAD"], in: repo).trimmingCharacters(in: .whitespacesAndNewlines)
        box.git(["switch", "-q", "--detach"], in: repo)
        #expect(try status(repo).head == .detached(oid: oid))
        box.git(["switch", "-q", "main"], in: repo)

        box.temp.write("states/README.md", "changed\n")
        box.git(["stash", "-q"], in: repo)
        box.temp.write("states/README.md", "again\n")
        box.git(["stash", "-q"], in: repo)
        #expect(try status(repo).stashCount == 2)

        let empty = box.repo("empty", commit: false)
        #expect(try status(empty).head == .unborn("main"))
    }

    @Test func aConflictAfterAStashPop() throws {
        let repo = box.repo("conflict")
        box.temp.write("conflict/README.md", "stashed\n")
        box.git(["stash", "-q"], in: repo)
        box.temp.write("conflict/README.md", "committed\n")
        box.git(["commit", "-q", "-am", "Change"], in: repo)
        box.git(["stash", "pop", "-q"], in: repo, allowFailure: true)
        let parsed = try status(repo)
        #expect(parsed.changes == [Change(path: "README.md", kind: .conflicted)])
        #expect(parsed.stashCount == 1)  // git keeps the stash when pop conflicts
    }

    @Test func operationsInProgressComeFromTheGitDir() throws {
        let repo = box.repo("merge")
        box.git(["switch", "-q", "-c", "other"], in: repo)
        box.temp.write("merge/README.md", "other\n")
        box.git(["commit", "-q", "-am", "Other"], in: repo)
        box.git(["switch", "-q", "main"], in: repo)
        box.temp.write("merge/README.md", "main\n")
        box.git(["commit", "-q", "-am", "Main"], in: repo)
        box.git(["merge", "-q", "other"], in: repo, allowFailure: true)
        #expect(OperationProbe.operation(gitDir: repo + "/.git") == .merging)
        box.git(["merge", "--abort"], in: repo)
        #expect(OperationProbe.operation(gitDir: repo + "/.git") == nil)

        box.git(["rebase", "-q", "other"], in: repo, allowFailure: true)
        #expect(OperationProbe.operation(gitDir: repo + "/.git") == .rebasing)
        box.git(["rebase", "--abort"], in: repo)

        box.git(["cherry-pick", "other"], in: repo, allowFailure: true)
        #expect(OperationProbe.operation(gitDir: repo + "/.git") == .cherryPicking)
        box.git(["cherry-pick", "--abort"], in: repo)

        box.git(["bisect", "start"], in: repo)
        #expect(OperationProbe.operation(gitDir: repo + "/.git") == .bisecting)
    }

    @Test func aSubmoduleIsItsOwnKind() throws {
        let sub = box.repo("sub")
        let repo = box.repo("super")
        box.git(["-c", "protocol.file.allow=always", "submodule", "add", "-q", sub, "lib"], in: repo)
        box.git(["commit", "-q", "-m", "Add lib"], in: repo)
        box.temp.write("super/lib/README.md", "changed\n")
        #expect(try status(repo).changes == [Change(path: "lib", kind: .submodule)])
    }

    @Test func somethingElseIsAnErrorNotAGuess() {
        #expect(throws: StatusParser.ParseError.unexpected("X nonsense")) {
            try StatusParser.parse(Data("# branch.head main\0X nonsense\0".utf8))
        }
        #expect(throws: StatusParser.ParseError.self) {
            try StatusParser.parse(Data("1 .M N...\0".utf8))
        }
        // A rename without its original path.
        #expect(throws: StatusParser.ParseError.self) {
            try StatusParser.parse(Data("2 R. N... 100644 100644 100644 a b R100 new\0".utf8))
        }
    }

    @Test func secretLookingNames() {
        for name in [
            ".env", ".env.local", "config/.ENV.prod", "server.pem", "a/b/tls.KEY", "id_rsa", "id_ed25519", "id_ecdsa",
            "cert.p12", "key.P8", "a.pfx", "vault.kdbx", "credentials.json", "credentials-prod.json",
        ] {
            #expect(SecretNames.matches(name), "\(name)")
        }
        for name in [
            "environment.md", "pem.txt", "keys/readme", "my_id_rsa_notes", ".envrc.d/x", "id_rsa.pub", "id_ed25519.pub",
            "credentials.yaml",
        ] {
            #expect(!SecretNames.matches(name), "\(name)")
        }
    }
}
