import Foundation

/// One run of git (or of the login shell, once at launch).
public struct GitRequest: Sendable, Equatable {
    /// The program, by absolute path: the git found at launch (`GitSetup`).
    public let executable: String
    /// The arguments after the program's name. Never a shell line.
    public let arguments: [String]
    /// The folder it runs in, set by the spawn: never by `cd` or `-C`.
    public let directory: String
    /// The whole environment the process gets.
    public let environment: [String: String]
    /// Written to the process's stdin, then closed. Nil gives it /dev/null.
    public let stdin: Data?
    public let timeout: Duration
    /// Work the user didn't start just now (§4.4). It must never change the repo.
    public let background: Bool

    public init(
        executable: String, arguments: [String], directory: String, environment: [String: String],
        stdin: Data? = nil, timeout: Duration, background: Bool
    ) {
        self.executable = executable
        self.arguments = arguments
        self.directory = directory
        self.environment = environment
        self.stdin = stdin
        self.timeout = timeout
        self.background = background
    }

    /// The git command it runs ("status"): the first argument that isn't an option, skipping
    /// the value of each `-c`. Nil when there is none (`git --version`).
    public var subcommand: String? {
        var skipNext = false
        for argument in arguments {
            if skipNext {
                skipNext = false
            } else if argument == "-c" {
                skipNext = true
            } else if !argument.hasPrefix("-") {
                return argument
            }
        }
        return nil
    }
}

/// How a process ended.
public enum ProcessExit: Equatable, Sendable {
    case code(Int32)
    case signal(Int32)
}

/// Why a run stopped, besides the process ending on its own.
public enum Ending: Equatable, Sendable {
    case normal
    /// It ran longer than the request's timeout, and was killed.
    case timedOut
    /// stdout or stderr went over `POSIXProcessRunner.outputLimit`, and it was killed.
    case tooMuchOutput
    /// The task that ran it was cancelled, and it was killed.
    case cancelled
}

public struct GitResult: Sendable, Equatable {
    public let exit: ProcessExit
    public let stdout: Data
    public let stderr: Data
    public let ending: Ending

    public init(exit: ProcessExit, stdout: Data = Data(), stderr: Data = Data(), ending: Ending = .normal) {
        self.exit = exit
        self.stdout = stdout
        self.stderr = stderr
        self.ending = ending
    }

    /// It ran to the end and exited with 0.
    public var succeeded: Bool { ending == .normal && exit == .code(0) }

    /// The process couldn't start; `reason` says why, as the result's stderr.
    public static func notStarted(_ reason: String) -> GitResult {
        GitResult(exit: notStartedExit, stderr: Data(reason.utf8))
    }

    /// The exit of a process that couldn't start, as a shell reports it.
    public static let notStartedExit = ProcessExit.code(127)
}

/// Runs processes. Cancelling the task that awaits `run` kills the process.
public protocol ProcessRunner: Sendable {
    func run(_ request: GitRequest) async -> GitResult
}
