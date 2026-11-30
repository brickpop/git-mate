import Foundation
import Testing

@testable import GitMateCore

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

/// Which git, with which environment (§4.2).
@Suite struct GitSetupTests {
    @Test func gitVariablesAreDroppedExceptTheKeptOnes() {
        let cleaned = GitSetup.cleaned([
            "GIT_DIR": "/evil", "GIT_WORK_TREE": "/evil", "GIT_CONFIG_PARAMETERS": "'core.pager=sh'",
            "GIT_TRACE": "1", "GIT_TRACE_PACKET": "1", "GIT_EXEC_PATH": "/evil", "GIT_SSH_COMMAND": "ssh -i k",
            "GIT_CONFIG_GLOBAL": "/g", "GIT_AUTHOR_NAME": "Ana", "GIT_COMMITTER_EMAIL": "a@b", "SSH_AUTH_SOCK": "/s",
            "LANG": "en_US.UTF-8",
        ])
        #expect(
            cleaned == [
                "GIT_SSH_COMMAND": "ssh -i k", "GIT_CONFIG_GLOBAL": "/g", "GIT_AUTHOR_NAME": "Ana",
                "GIT_COMMITTER_EMAIL": "a@b", "SSH_AUTH_SOCK": "/s", "LANG": "en_US.UTF-8",
            ])
    }

    @Test func pathEntriesThatArentAbsoluteAreDropped() {
        let cleaned = GitSetup.cleaned(["PATH": ".:bin:/usr/bin::~/bin:/opt/homebrew/bin"])
        #expect(cleaned["PATH"] == "/usr/bin:/opt/homebrew/bin")
    }

    @Test func everyRunAddsNoPromptNoEditorNoPagerAndBackgroundNoLocksNoCredentialWindow() {
        let setup = GitSetup(
            git: "/usr/bin/git",
            environment: ["PATH": "/usr/bin", "GIT_TERMINAL_PROMPT": "1", "SSH_ASKPASS": "/opt/askpass"])
        // The user's own actions may ask for credentials, as in a terminal.
        #expect(
            setup.environment(background: false) == [
                "PATH": "/usr/bin", "GIT_TERMINAL_PROMPT": "0", "GIT_EDITOR": ":", "GIT_PAGER": "cat",
                "SSH_ASKPASS": "/opt/askpass",
            ])
        #expect(
            setup.environment(background: true) == [
                "PATH": "/usr/bin", "GIT_TERMINAL_PROMPT": "0", "GIT_EDITOR": ":", "GIT_PAGER": "cat",
                "GIT_OPTIONAL_LOCKS": "0", "GCM_INTERACTIVE": "never", "SSH_ASKPASS_REQUIRE": "never",
                "SSH_ASKPASS": "",
            ])
    }

    @Test func versions() {
        #expect(
            GitVersion(versionOutput: "git version 2.39.5 (Apple Git-154)\n")
                == GitVersion(major: 2, minor: 39, patch: 5))
        #expect(GitVersion(versionOutput: "git version 2.47.3\n") == GitVersion(major: 2, minor: 47, patch: 3))
        #expect(GitVersion(versionOutput: "git version 2.50.0.rc1") == GitVersion(major: 2, minor: 50, patch: 0))
        #expect(GitVersion(versionOutput: "git version 3.0") == GitVersion(major: 3, minor: 0, patch: 0))
        #expect(GitVersion(versionOutput: "xcode-select: note: no developer tools were found") == nil)
        #expect(GitVersion(major: 2, minor: 34, patch: 9) < GitSetup.minimumVersion)
        #expect(GitVersion(major: 2, minor: 35, patch: 0) >= GitSetup.minimumVersion)
        #expect(GitVersion(major: 2, minor: 100, patch: 0) > GitVersion(major: 2, minor: 99, patch: 9))
    }

    @Test func gitIsTheFirstExecutableOneInASafeFolder() throws {
        let temp = TempFolder()
        chmod(temp.path, 0o700)
        let unsafe = temp.folder("unsafe")
        let notExecutable = temp.folder("plain")
        let safe = temp.folder("safe")
        for folder in [unsafe, notExecutable, safe] {
            temp.write((folder as NSString).lastPathComponent + "/git", "#!/bin/sh\n")
            chmod(folder + "/git", folder == notExecutable ? 0o644 : 0o755)
        }
        chmod(unsafe, 0o777)
        chmod(notExecutable, 0o755)
        chmod(safe, 0o755)
        // Only if the temp folder's own chain is safe can this machine show the safe case.
        guard ShellEnvironment.isSafeFolder(safe) else { return }
        #expect(
            GitSetup.findGit(path: "relative:\(unsafe):\(notExecutable):\(temp.at("missing")):\(safe)") == safe + "/git"
        )
        #expect(GitSetup.findGit(path: "\(unsafe):\(notExecutable)") == nil)
        // A link to git is resolved to the real file.
        let links = temp.folder("links")
        chmod(links, 0o755)
        try FileManager.default.createSymbolicLink(atPath: links + "/git", withDestinationPath: safe + "/git")
        #expect(GitSetup.findGit(path: links) == safe + "/git")
    }
}

/// The login shell's environment (§4.2). The parse and folder tests come from HeadsUp.
@Suite struct ShellEnvironmentTests {
    private let marker = "GITMATE_ENV_test"

    /// What the shell prints: chatter, then the environment between the markers.
    private func shellOutput(_ variables: [String], marker: String) -> String {
        "Last login: today\n\n\(marker)_BEGIN\n" + variables.map { $0 + "\0" }.joined() + "\n\(marker)_END\nbye\n"
    }

    @Test func theParseReadsOnlyBetweenTheMarkers() {
        let output = Data(
            shellOutput(
                [
                    "PATH=/opt/homebrew/bin:/usr/bin", "GREETING=one\ntwo", "EMPTY=", "A=b=c", "noequals", "PWD=/tmp",
                    "OLDPWD=/", "SHLVL=2", "_=/usr/bin/env",
                ],
                marker: marker
            ).utf8)
        #expect(
            ShellEnvironment.parse(output, marker: marker) == [
                "PATH": "/opt/homebrew/bin:/usr/bin", "GREETING": "one\ntwo", "EMPTY": "", "A": "b=c",
            ])
        // The marker inside chatter or a value doesn't end it early.
        let tricky = Data("\(marker)_END\n\n\(marker)_BEGIN\nNOTE=\n\(marker)_END\n\0X=1\0\n\(marker)_END\n".utf8)
        #expect(ShellEnvironment.parse(tricky, marker: marker) == ["NOTE": "\n\(marker)_END\n", "X": "1"])
    }

    @Test func aParseWithoutBothMarkersIsNothing() {
        #expect(ShellEnvironment.parse(Data("PATH=/usr/bin\0".utf8), marker: marker) == nil)
        #expect(ShellEnvironment.parse(Data("\n\(marker)_BEGIN\nPATH=/usr/bin\0".utf8), marker: marker) == nil)
        #expect(ShellEnvironment.parse(Data("\n\(marker)_BEGIN\n\0\n\(marker)_END\n".utf8), marker: marker) == nil)
    }

    @Test func theScriptIsOnlyPrintfEnvAndSemicolons() {
        #expect(
            ShellEnvironment.script(marker: marker)
                == "printf '\\n%s\\n' GITMATE_ENV_test_BEGIN; env -0; printf '\\n%s\\n' GITMATE_ENV_test_END")
    }

    @Test func theRealShellIsReadAndCleaned() async {
        let temp = TempFolder()
        let environment = await ShellEnvironment.forGit(
            runner: POSIXProcessRunner(), shell: "/bin/sh", home: temp.path,
            base: ["PATH": "/usr/bin:/bin:relative", "GIT_DIR": "/evil", "FROM_APP": "1"])
        // The login shell may set its own PATH (/etc/profile); whatever it is, it is cleaned.
        #expect(environment["FROM_APP"] == "1")
        #expect(environment["GIT_DIR"] == nil)
        let path = environment["PATH"]?.split(separator: ":") ?? []
        #expect(!path.isEmpty && path.allSatisfy { $0.hasPrefix("/") })
    }

    @Test func aShellThatFailsGivesTheAppsEnvironmentWithTheUsualFolders() async {
        let runner = FakeRunner { _ in GitResult(exit: .code(1)) }
        let environment = await ShellEnvironment.forGit(
            runner: runner, shell: "/bin/zsh", home: "/nonexistent-home",
            base: ["PATH": "/usr/bin:/bin", "GIT_WORK_TREE": "/evil"])
        #expect(environment["GIT_WORK_TREE"] == nil)
        #expect(environment["PATH"]?.hasPrefix("/usr/bin:/bin") == true)
        let read = runner.requests.first
        #expect(read?.executable == "/bin/zsh" && read?.arguments.prefix(3) == ["-l", "-i", "-c"])
        #expect(read?.directory == "/nonexistent-home" && read?.timeout == .seconds(5))
    }

    @Test func theUsualFoldersAreAppendedInOrderWhenMissing() throws {
        let temp = TempFolder()
        let a = temp.folder("a")
        let b = temp.folder("b")
        let c = temp.folder("c")
        for folder in [temp.path, a, b, c] { #expect(chmod(folder, 0o755) == 0) }
        guard ShellEnvironment.isSafeFolder(a) else { return }  // the machine's temp folder isn't safe
        let missing = temp.at("missing")
        #expect(
            ShellEnvironment.appendingFolders([c, missing, a, b], to: "/usr/bin:\(b)") == "/usr/bin:\(b):\(c):\(a)")
        #expect(chmod(a, 0o775) == 0)
        #expect(ShellEnvironment.appendingFolders([a, c], to: "/usr/bin") == "/usr/bin:\(c)")
    }

    private func folder(_ owner: uid_t, _ mode: mode_t) -> (owner: uid_t, mode: mode_t) { (owner, mode) }

    @Test func aStickySharedFolderIsAllowedOnlyAboveTheUsersOwn() {
        let me = getuid()
        let other = me + 1
        let root = folder(0, 0o755)
        let sticky = folder(0, 0o1777)
        #expect(ShellEnvironment.isSafeChain([root, sticky, folder(me, 0o755)], user: me))
        #expect(!ShellEnvironment.isSafeChain([root, sticky, folder(0, 0o755)], user: me))
        #expect(!ShellEnvironment.isSafeChain([root, sticky, folder(other, 0o755)], user: me))
        #expect(!ShellEnvironment.isSafeChain([root, folder(0, 0o777), folder(me, 0o755)], user: me))
        #expect(!ShellEnvironment.isSafeChain([root, sticky], user: me))
        #expect(!ShellEnvironment.isSafeChain([root, folder(other, 0o755), folder(me, 0o755)], user: me))
        #expect(!ShellEnvironment.isSafeChain([], user: me))
    }
}
