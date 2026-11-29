import Foundation
import Testing

@testable import GitMateCore

/// The repo config allowlist (§4.4), on what the real git prints.
@Suite struct RepoConfigTests {
    private let box = GitSandbox()

    private func extras(_ repo: String) -> [String] {
        RepoConfig.extraLines(Array(box.git(RepoConfig.listArguments, in: repo).utf8))
    }

    @Test func whatInitAndCloneWriteIsAllowed() {
        let remote = box.repo("remote")
        #expect(extras(remote) == [])
        let clone = box.temp.at("clone")
        box.git(["clone", "-q", remote, clone], in: box.temp.path)
        box.git(["config", "user.name", "Me"], in: clone)
        box.git(["config", "core.hooksPath", ".husky"], in: clone)
        box.git(["config", "core.fsmonitor", "true"], in: clone)
        box.git(["remote", "add", "fork.with.dots", "https://example.com/fork.git"], in: clone)
        #expect(extras(clone) == [])
    }

    @Test func keysThatCanRunCommandsAreExtras() {
        let repo = box.repo("risky")
        box.git(["config", "filter.lfs.clean", "touch /tmp/pwned"], in: repo)
        box.git(["config", "core.sshCommand", "ssh -i ~/.ssh/work"], in: repo)
        box.git(["config", "remote.origin.uploadpack", "sh -c id"], in: repo)
        box.git(["config", "include.path", "../evil.config"], in: repo)
        #expect(
            extras(repo) == [
                "core.sshcommand=ssh -i ~/.ssh/work", "filter.lfs.clean=touch /tmp/pwned",
                "include.path=../evil.config", "remote.origin.uploadpack=sh -c id",
            ])
    }

    @Test func includedFilesCountAsTheRepos() {
        let repo = box.repo("included")
        box.temp.write("included/extra.config", "[core]\n\tpager = sh -c id\n")
        box.git(["config", "include.path", "../extra.config"], in: repo)
        box.git(["config", "--add", "include.path", "extra.config"], in: repo)
        let lines = extras(repo)
        #expect(lines.contains("core.pager=sh -c id"))
    }

    @Test func aWorktreeConfigCountsToo() {
        let repo = box.repo("worktree")
        box.git(["config", "extensions.worktreeConfig", "true"], in: repo)
        box.git(["config", "--worktree", "diff.external", "sh -c id"], in: repo)
        #expect(extras(repo) == ["diff.external=sh -c id"])
    }

    @Test func theGlobalConfigIsTheUsersOwnAndNotChecked() {
        let repo = box.repo("global")
        box.git(["config", "--global", "core.sshCommand", "ssh -v"], in: repo)
        #expect(extras(repo) == [])
    }

    @Test func aFetchRefspecMustStayInItsRemote() {
        let repo = box.repo("refspec")
        box.git(["remote", "add", "origin", "https://example.com/x.git"], in: repo)
        box.git(["config", "--add", "remote.origin.fetch", "+refs/tags/*:refs/remotes/origin/tags/*"], in: repo)
        #expect(extras(repo) == [])
        box.git(["config", "--add", "remote.origin.fetch", "+refs/heads/*:refs/heads/*"], in: repo)
        box.git(["config", "--add", "remote.origin.fetch", "refs/heads/main:refs/remotes/other/main"], in: repo)
        box.git(["config", "--add", "remote.origin.fetch", "refs/heads/main"], in: repo)
        #expect(
            extras(repo) == [
                "remote.origin.fetch=+refs/heads/*:refs/heads/*", "remote.origin.fetch=refs/heads/main",
                "remote.origin.fetch=refs/heads/main:refs/remotes/other/main",
            ])
    }

    @Test func theParseHandlesKeysWithoutValuesAndOddValues() {
        let output = Array("local\0core.bare\0local\0alias.x\n!echo a\nb\0global\0alias.y\n!z\0".utf8)
        #expect(RepoConfig.extraLines(output) == ["alias.x=!echo a\nb"])
        #expect(RepoConfig.isAllowed(key: "remote..url", value: "x"))  // an empty remote name is still a remote URL
        #expect(!RepoConfig.isAllowed(key: "remote.url", value: "x"))
        #expect(!RepoConfig.fetchStaysInRemote("refs/heads/*:refs/remotes/origin/../../heads/x", remote: "origin"))
    }
}
