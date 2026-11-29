import Foundation

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

/// The real runner, with `posix_spawn` (§4.1).
///
/// - The process starts a new session (`POSIX_SPAWN_SETSID`): it has no controlling terminal, so
///   git, ssh and hooks can never wait on a prompt, and the session's process group holds
///   everything it starts, so a timeout kills hooks and ssh too.
/// - stdin is the request's data, or /dev/null. stdout and stderr go to two pipes, each capped at
///   `outputLimit`. No other file descriptor reaches the process.
/// - On timeout, cancel or too much output, SIGTERM goes to the group, and SIGKILL `killGrace`
///   later, or as soon as the leader has exited, so nothing in the group outlives the run.
/// - A run ends when the process exits, not when its pipes close: output still buffered is read
///   for `drainGrace` more, so a process it left behind holding a pipe can't stall the run.
/// - The process is reaped only at the end, so its process group id can't go to another process
///   while it may still be signalled.
///
/// Each run blocks one thread of its own, off the main actor.
public struct POSIXProcessRunner: ProcessRunner {
    /// The most stdout or stderr a run may write.
    public static let outputLimit = 32 << 20
    static let killGrace: Duration = .seconds(2)
    static let drainGrace: Duration = .seconds(1)

    /// `outputLimit` for tests, which use a small one.
    let outputLimit: Int

    public init() {
        self.init(outputLimit: Self.outputLimit)
    }

    init(outputLimit: Int) {
        self.outputLimit = outputLimit
        // A write to the stdin of a process that has exited must fail with EPIPE, not kill the
        // app. Children get every signal back to its default (POSIX_SPAWN_SETSIGDEF).
        signal(SIGPIPE, SIG_IGN)
    }

    public func run(_ request: GitRequest) async -> GitResult {
        let cancelled = CancelFlag()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let limit = outputLimit
                Thread.detachNewThread {
                    continuation.resume(returning: Self.runBlocking(request, outputLimit: limit, cancelled: cancelled))
                }
            }
        } onCancel: {
            cancelled.set()
        }
    }

    // MARK: The run, on its own thread

    private static func runBlocking(_ request: GitRequest, outputLimit: Int, cancelled: CancelFlag) -> GitResult {
        let process: Spawned
        do {
            process = try spawn(request)
        } catch {
            return .notStarted(error.description)
        }

        var out = Stream(fd: process.stdout)
        var err = Stream(fd: process.stderr)
        var input = process.stdin.map { InputStream(fd: $0, data: request.stdin ?? Data()) }
        var ending = Ending.normal
        var exit: ProcessExit?
        var exitedAt: ContinuousClock.Instant?
        var terminatedAt: ContinuousClock.Instant?
        let clock = ContinuousClock()
        let deadline = clock.now + request.timeout

        func terminate(_ why: Ending) {
            guard terminatedAt == nil else { return }
            if ending == .normal { ending = why }
            _ = kill(-process.pid, SIGTERM)
            terminatedAt = clock.now
        }

        while true {
            poll(&out, &err, &input, milliseconds: 50)
            if out.data.count > outputLimit || err.data.count > outputLimit {
                out.close()
                err.close()
                terminate(.tooMuchOutput)
            }
            if exit == nil, let ended = exitStatus(process.pid) {
                exit = ended
                exitedAt = clock.now
                input?.close()
            }
            if let exitedAt {
                if (out.isClosed && err.isClosed) || clock.now - exitedAt > drainGrace { break }
                continue
            }
            if cancelled.isSet { terminate(.cancelled) }
            if clock.now > deadline { terminate(.timedOut) }
            if let terminatedAt, clock.now - terminatedAt > killGrace {
                _ = kill(-process.pid, SIGKILL)
            }
        }
        out.close()
        err.close()
        input?.close()
        // A run that was stopped leaves nothing behind: what in its group outlived the leader
        // (it ignored SIGTERM) gets SIGKILL. The leader is still unreaped, so the group id is its own.
        if terminatedAt != nil { _ = kill(-process.pid, SIGKILL) }
        reap(process.pid)
        let cap = { (data: Data) in data.count > outputLimit ? data.prefix(outputLimit) : data }
        return GitResult(exit: exit ?? .code(-1), stdout: cap(out.data), stderr: cap(err.data), ending: ending)
    }

    /// Waits up to `milliseconds` for any open pipe to be ready, then reads or writes what it can.
    private static func poll(_ out: inout Stream, _ err: inout Stream, _ input: inout InputStream?, milliseconds: Int32)
    {
        var fds: [pollfd] = []
        if !out.isClosed { fds.append(pollfd(fd: out.fd, events: Int16(POLLIN), revents: 0)) }
        if !err.isClosed { fds.append(pollfd(fd: err.fd, events: Int16(POLLIN), revents: 0)) }
        if let input, !input.isClosed { fds.append(pollfd(fd: input.fd, events: Int16(POLLOUT), revents: 0)) }
        guard !fds.isEmpty else {
            usleep(UInt32(milliseconds) * 1000)
            return
        }
        let ready = fds.withUnsafeMutableBufferPointer { Glue.poll($0.baseAddress, nfds_t($0.count), milliseconds) }
        guard ready > 0 else { return }
        for entry in fds where entry.revents != 0 {
            if entry.fd == out.fd {
                out.readAvailable()
            } else if entry.fd == err.fd {
                err.readAvailable()
            } else if entry.fd == input?.fd {
                input?.writeAvailable()
            }
        }
    }

    /// How `pid` ended, if it has, leaving it a zombie (`WNOWAIT`) until `reap`.
    private static func exitStatus(_ pid: pid_t) -> ProcessExit? {
        var info = siginfo_t()
        while waitid(P_PID, id_t(pid), &info, WEXITED | WNOHANG | WNOWAIT) < 0 {
            if errno != EINTR { return .code(-1) }
        }
        #if canImport(Darwin)
            let (child, status) = (info.si_pid, info.si_status)
        #else
            let (child, status) = (info._sifields._sigchld.si_pid, info._sifields._sigchld.si_status)
        #endif
        guard child == pid else { return nil }
        return info.si_code == CLD_EXITED ? .code(status) : .signal(status)
    }

    private static func reap(_ pid: pid_t) {
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
    }

    // MARK: Spawning

    struct SpawnError: Error, CustomStringConvertible {
        let operation: String
        let code: Int32
        var description: String { "\(operation): \(String(cString: strerror(code)))" }
    }

    /// The process, and the parent's ends of its pipes.
    private struct Spawned {
        let pid: pid_t
        let stdout: Int32
        let stderr: Int32
        let stdin: Int32?
    }

    private static func spawn(_ request: GitRequest) throws(SpawnError) -> Spawned {
        // Each pipe: [read end, write end]. The parent keeps one end of each, the child the other.
        var made: [[Int32]] = []
        func makePipe() throws(SpawnError) -> [Int32] {
            var fds: [Int32] = [0, 0]
            guard pipe(&fds) == 0 else { throw SpawnError(operation: "pipe", code: errno) }
            for fd in fds { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
            made.append(fds)
            return fds
        }
        func closeAll() {
            for fds in made { for fd in fds { close(fd) } }
        }

        let out: [Int32]
        let err: [Int32]
        var input: [Int32]?
        do {
            out = try makePipe()
            err = try makePipe()
            if request.stdin != nil { input = try makePipe() }
        } catch {
            closeAll()
            throw error
        }

        #if canImport(Darwin)
            var actions: posix_spawn_file_actions_t? = nil
            var attributes: posix_spawnattr_t? = nil
        #else
            var actions = posix_spawn_file_actions_t()
            var attributes = posix_spawnattr_t()
        #endif
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer {
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&attributes)
        }

        if let input {
            posix_spawn_file_actions_adddup2(&actions, input[0], 0)
        } else {
            posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        }
        posix_spawn_file_actions_adddup2(&actions, out[1], 1)
        posix_spawn_file_actions_adddup2(&actions, err[1], 2)
        let chdirStatus = posix_spawn_file_actions_addchdir_np(&actions, request.directory)
        guard chdirStatus == 0 else {
            closeAll()
            throw SpawnError(operation: "chdir action", code: chdirStatus)
        }

        var flags = Int32(Glue.spawnSetSID | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK)
        #if canImport(Darwin)
            flags |= Int32(POSIX_SPAWN_CLOEXEC_DEFAULT)
        #else
            posix_spawn_file_actions_addclosefrom_np(&actions, 3)
        #endif
        posix_spawnattr_setflags(&attributes, Int16(truncatingIfNeeded: flags))
        var noSignals = sigset_t()
        sigemptyset(&noSignals)
        posix_spawnattr_setsigmask(&attributes, &noSignals)
        var allSignals = sigset_t()
        sigfillset(&allSignals)
        posix_spawnattr_setsigdefault(&attributes, &allSignals)

        var pid: pid_t = 0
        let arguments = [request.executable] + request.arguments
        let environment = request.environment.map { "\($0.key)=\($0.value)" }
        let status = withCStrings(arguments) { argv in
            withCStrings(environment) { envp in
                posix_spawn(&pid, request.executable, &actions, &attributes, argv, envp)
            }
        }
        // The child's ends are the child's now.
        close(out[1])
        close(err[1])
        if let input { close(input[0]) }
        guard status == 0 else {
            close(out[0])
            close(err[0])
            if let input { close(input[1]) }
            throw SpawnError(operation: "posix_spawn \(request.executable)", code: status)
        }
        if let input { _ = fcntl(input[1], F_SETFL, fcntl(input[1], F_GETFL) | O_NONBLOCK) }
        return Spawned(pid: pid, stdout: out[0], stderr: err[0], stdin: input?[1])
    }
}

/// One output pipe and what came out of it.
private struct Stream {
    let fd: Int32
    var data = Data()
    private(set) var isClosed = false

    init(fd: Int32) {
        self.fd = fd
    }

    /// Reads what is there; closes at end of file or on an error.
    mutating func readAvailable() {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        let count = buffer.withUnsafeMutableBytes { Glue.read(fd, $0.baseAddress, $0.count) }
        if count > 0 {
            data.append(contentsOf: buffer[0..<count])
        } else if count == 0 || errno != EINTR {
            close()
        }
    }

    mutating func close() {
        guard !isClosed else { return }
        isClosed = true
        _ = Glue.close(fd)
    }
}

/// The process's stdin: written without blocking, then closed.
private struct InputStream {
    let fd: Int32
    let data: Data
    private var offset = 0
    private(set) var isClosed = false

    init(fd: Int32, data: Data) {
        self.fd = fd
        self.data = data
        if data.isEmpty { close() }
    }

    mutating func writeAvailable() {
        let written = data.withUnsafeBytes { Glue.write(fd, $0.baseAddress! + offset, $0.count - offset) }
        if written > 0 {
            offset += written
            if offset == data.count { close() }
        } else if written < 0 && errno != EINTR && errno != EAGAIN {
            close()  // the process closed its stdin, or exited
        }
    }

    mutating func close() {
        guard !isClosed else { return }
        isClosed = true
        _ = Glue.close(fd)
    }
}

/// Set from the cancellation handler, read by the run's thread.
private final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

/// The C calls whose names the types above also use, and the one constant Glibc doesn't import.
private enum Glue {
    #if canImport(Darwin)
        static let spawnSetSID = Int32(POSIX_SPAWN_SETSID)
    #else
        /// glibc's value (spawn.h, since 2.26); Swift's Glibc module doesn't import it.
        static let spawnSetSID: Int32 = 0x80
    #endif

    static func poll(_ fds: UnsafeMutablePointer<pollfd>?, _ count: nfds_t, _ timeout: Int32) -> Int32 {
        #if canImport(Darwin)
            Darwin.poll(fds, count, timeout)
        #else
            Glibc.poll(fds, count, timeout)
        #endif
    }
    static func read(_ fd: Int32, _ buffer: UnsafeMutableRawPointer?, _ count: Int) -> Int {
        #if canImport(Darwin)
            Darwin.read(fd, buffer, count)
        #else
            Glibc.read(fd, buffer, count)
        #endif
    }
    static func write(_ fd: Int32, _ buffer: UnsafeRawPointer, _ count: Int) -> Int {
        #if canImport(Darwin)
            Darwin.write(fd, buffer, count)
        #else
            Glibc.write(fd, buffer, count)
        #endif
    }
    static func close(_ fd: Int32) -> Int32 {
        #if canImport(Darwin)
            Darwin.close(fd)
        #else
            Glibc.close(fd)
        #endif
    }
}

/// Calls `body` with `strings` as a NULL-terminated array of C strings.
private func withCStrings<Result>(
    _ strings: [String], _ body: (UnsafePointer<UnsafeMutablePointer<CChar>?>) -> Result
) -> Result {
    let pointers = strings.map { strdup($0) } + [nil]
    defer {
        for pointer in pointers { free(pointer) }
    }
    return pointers.withUnsafeBufferPointer { body($0.baseAddress!) }
}
