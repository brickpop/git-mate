import Foundation

// The clock and the timers the model uses (§2). Tests and previews use `ManualClock` and
// `ManualScheduler`.

/// The wall clock.
@MainActor
public protocol Clock: AnyObject, Sendable {
    var now: Date { get }
}

/// Runs work at a wall-clock date: late after the Mac sleeps, never early.
@MainActor
public protocol Scheduler: AnyObject, Sendable {
    /// Runs `work` on the main actor at `date`, unless the returned handle is cancelled first.
    func schedule(at date: Date, _ work: @escaping @MainActor () -> Void) -> ScheduledWork
}

/// A pending `Scheduler` job.
@MainActor
public protocol ScheduledWork: AnyObject {
    func cancel()
}

/// The real wall clock.
@MainActor
public final class SystemClock: Clock {
    public nonisolated init() {}
    public var now: Date { Date() }
}

/// Runs work at a wall-clock date on the main actor. The wait counts on while the Mac sleeps
/// (`Task.sleep` uses the continuous clock), so a date that passed during sleep runs right after
/// wake. GitMate's timers may be minutes late (App Nap, with the window closed), so the
/// scheduler doesn't keep the app awake for them.
@MainActor
public final class SystemScheduler: Scheduler {
    public nonisolated init() {}

    public func schedule(at date: Date, _ work: @escaping @MainActor () -> Void) -> ScheduledWork {
        Job(
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(max(date.timeIntervalSinceNow, 0)))
                if !Task.isCancelled { work() }
            })
    }

    private final class Job: ScheduledWork {
        let task: Task<Void, Never>

        init(_ task: Task<Void, Never>) {
            self.task = task
        }

        func cancel() { task.cancel() }
    }
}

/// A clock that only moves when told to.
@MainActor
public final class ManualClock: Clock {
    public var now: Date

    public init(now: Date = Date(timeIntervalSince1970: 1_800_000_000)) {
        self.now = now
    }

    public func advance(by seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
    }
}

/// A scheduler whose jobs run when `advance(by:)` moves its clock past their date.
@MainActor
public final class ManualScheduler: Scheduler {
    private let clock: ManualClock
    private var jobs: [(date: Date, handle: Handle, work: @MainActor () -> Void)] = []

    public init(clock: ManualClock) {
        self.clock = clock
    }

    public func schedule(at date: Date, _ work: @escaping @MainActor () -> Void) -> ScheduledWork {
        let handle = Handle()
        jobs.append((date, handle, work))
        return handle
    }

    /// Moves the clock forward and runs every job that is due, in date order.
    public func advance(by seconds: TimeInterval) {
        clock.advance(by: seconds)
        let due = jobs.filter { $0.date <= clock.now }.sorted { $0.date < $1.date }
        jobs.removeAll { $0.date <= clock.now }
        for job in due where !job.handle.isCancelled {
            job.work()
        }
    }

    /// Jobs scheduled and not cancelled yet.
    public var pendingCount: Int { jobs.filter { !$0.handle.isCancelled }.count }

    private final class Handle: ScheduledWork {
        var isCancelled = false
        func cancel() { isCancelled = true }
    }
}
