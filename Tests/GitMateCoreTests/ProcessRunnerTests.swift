import Foundation
import Testing

@testable import GitMateCore

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

/// POSIXProcessRunner with real processes (§4.1).
@Suite struct ProcessRunnerTests {
    private let temp = TempFolder()

    private func sh(
        _ script: String, stdin: Data? = nil, timeout: Duration = .seconds(10), environment: [String: String] = [:]
    ) -> GitRequest {
        GitRequest(
            executable: "/bin/sh", arguments: ["-c", script], directory: temp.path,
            environment: environment.isEmpty ? ["PATH": "/usr/bin:/bin"] : environment, stdin: stdin,
            timeout: timeout, background: true)
    }

    @Test func stdoutStderrAndTheExitCodeComeBackSeparately() async {
        let result = await POSIXProcessRunner().run(sh("printf out; printf err >&2; exit 3"))
        #expect(result == GitResult(exit: .code(3), stdout: Data("out".utf8), stderr: Data("err".utf8)))
        #expect(!result.succeeded)
    }

    @Test func itRunsInTheRequestsFolderWithExactlyItsEnvironment() async {
        let result = await POSIXProcessRunner().run(
            sh("pwd; env", environment: ["PATH": "/usr/bin:/bin", "ONLY": "this"]))
        let lines = String(decoding: result.stdout, as: UTF8.self).split(separator: "\n").map(String.init)
        #expect(lines.first == temp.path)
        // sh adds PWD, SHLVL and _ of its own; nothing else from the test process gets through.
        let names = Set(lines.dropFirst().map { String($0.split(separator: "=")[0]) })
        #expect(names.subtracting(["PWD", "SHLVL", "_", "OLDPWD"]) == ["PATH", "ONLY"])
    }

    @Test func argumentsArePassedAsTheyAreNeverThroughAShell() async {
        let request = GitRequest(
            executable: "/bin/echo", arguments: ["$(touch pwned)", "a b", ";", "*"], directory: temp.path,
            environment: [:], timeout: .seconds(5), background: true)
        let result = await POSIXProcessRunner().run(request)
        #expect(String(decoding: result.stdout, as: UTF8.self) == "$(touch pwned) a b ; *\n")
        #expect(!FileManager.default.fileExists(atPath: temp.at("pwned")))
    }

    @Test func stdinIsTheRequestsDataOrNothing() async {
        // More than a pipe holds, so the write must not block the run.
        let big = Data((0..<300_000).map { UInt8($0 % 251) })
        let echoed = await POSIXProcessRunner().run(sh("cat", stdin: big))
        #expect(echoed.succeeded && echoed.stdout == big)
        let empty = await POSIXProcessRunner().run(sh("cat"))
        #expect(empty.succeeded && empty.stdout.isEmpty)
    }

    @Test func aProcessThatClosesStdinEarlyDoesntHurtTheApp() async {
        let result = await POSIXProcessRunner().run(sh("exec 0<&-; echo done", stdin: Data(count: 1 << 20)))
        #expect(result.succeeded && String(decoding: result.stdout, as: UTF8.self) == "done\n")
    }

    @Test func thereIsNoTerminalSoNothingCanPrompt() async {
        let result = await POSIXProcessRunner().run(sh("tty; exec </dev/tty"))
        #expect(String(decoding: result.stdout, as: UTF8.self) == "not a tty\n")
        #expect(result.exit != .code(0))
    }

    @Test func noOtherFileDescriptorIsInherited() async throws {
        let fd = open(temp.at("open-file"), O_CREAT | O_WRONLY, 0o600)  // without O_CLOEXEC
        #expect(fd > 2)
        defer { close(fd) }
        let result = await POSIXProcessRunner().run(sh("[ -e /dev/fd/\(fd) ] && echo leaked || echo closed"))
        #expect(String(decoding: result.stdout, as: UTF8.self) == "closed\n")
    }

    @Test func aTimeoutKillsTheWholeGroup() async throws {
        let clock = ContinuousClock()
        let started = clock.now
        // The child ignores SIGTERM and outlives the leader, which SIGTERM ends: only the
        // group's SIGKILL ends it. (In `sh -c`, `$$` is that sh's own pid, which exec keeps.)
        let result = await POSIXProcessRunner().run(
            sh(
                "sh -c 'echo $$ > child.pid; trap \"\" TERM; exec sleep 30' & sleep 30",
                timeout: .milliseconds(300)))
        #expect(result.ending == .timedOut)
        #expect(clock.now - started < .seconds(15))  // far below the 30 s sleep; loose for a busy CI runner
        let child = try String(contentsOfFile: temp.at("child.pid"), encoding: .utf8)
        let pid = try #require(Int32(child.trimmingCharacters(in: .whitespacesAndNewlines)))
        // The child is gone, or a zombie its parent left (no init reaps it in a container).
        await waitUntil { kill(pid, 0) != 0 || isZombie(pid) }
        #expect(kill(pid, 0) != 0 || isZombie(pid))
    }

    @Test func aRunEndsWhenTheProcessExitsEvenIfAChildKeepsTheOutputOpen() async {
        let clock = ContinuousClock()
        let started = clock.now
        // Like an ssh ControlPersist master: it outlives git, holding git's stdout.
        let result = await POSIXProcessRunner().run(sh("sleep 20 & echo done"))
        #expect(result.succeeded && String(decoding: result.stdout, as: UTF8.self) == "done\n")
        // About drainGrace (1 s) here; the bound is loose so a busy CI runner can't fail it, and
        // still far below the child's 20 s, which is what this test is about.
        #expect(clock.now - started < .seconds(10))
    }

    @Test func tooMuchOutputKillsTheProcess() async {
        let result = await POSIXProcessRunner(outputLimit: 10_000).run(sh("yes"))
        #expect(result.ending == .tooMuchOutput)
        #expect(result.stdout.count <= 10_000)
    }

    @Test func cancellingTheTaskKillsTheProcess() async {
        let clock = ContinuousClock()
        let started = clock.now
        let request = sh("sleep 30")
        let task = Task { await POSIXProcessRunner().run(request) }
        try? await Task.sleep(for: .milliseconds(200))
        task.cancel()
        let result = await task.value
        #expect(result.ending == .cancelled)
        #expect(clock.now - started < .seconds(15))  // far below the 30 s sleep; loose for a busy CI runner
    }

    @Test func aProgramThatCantStartSaysWhy() async {
        let request = GitRequest(
            executable: temp.at("no-such-git"), arguments: [], directory: temp.path, environment: [:],
            timeout: .seconds(5), background: true)
        let result = await POSIXProcessRunner().run(request)
        #expect(result.exit == .code(127))
        #expect(String(decoding: result.stderr, as: UTF8.self).contains("no-such-git"))
        let badFolder = GitRequest(
            executable: "/bin/sh", arguments: ["-c", "true"], directory: temp.at("gone"), environment: [:],
            timeout: .seconds(5), background: true)
        #expect(await POSIXProcessRunner().run(badFolder).exit != .code(0))
    }

    @Test func theSubcommandSkipsOptionsAndConfigValues() {
        func request(_ arguments: [String]) -> GitRequest {
            GitRequest(
                executable: "/usr/bin/git", arguments: arguments, directory: "/", environment: [:],
                timeout: .seconds(1), background: true)
        }
        #expect(request(["-c", "core.hooksPath=/dev/null", "-c", "x=y", "status", "-z"]).subcommand == "status")
        #expect(request(["--version"]).subcommand == nil)
    }

    private func isZombie(_ pid: Int32) -> Bool {
        guard let stat = try? String(contentsOfFile: "/proc/\(pid)/stat", encoding: .utf8) else { return false }
        return stat.split(separator: ")").last?.split(separator: " ").first == "Z"
    }
}
