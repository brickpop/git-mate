/// Runs one repo's git work one job at a time, so GitMate never races itself on `index.lock`
/// (§4.3).
///
/// - User jobs go ahead of queued background jobs. A running background job marked
///   `interruptible` (an automatic fetch) is cancelled when a user job arrives.
/// - A background job of a kind already waiting isn't queued twice.
/// - Background jobs also take one of the `BackgroundSlots` shared by every repo.
@MainActor
final class RepoQueue {
    enum Kind: Equatable {
        case refresh
        /// An automatic fetch (§5.2).
        case fetch
        /// The branch list, for the menu (§5.7).
        case branches
        case action(RepoAction)
    }

    private struct Job {
        let kind: Kind
        let isUser: Bool
        let interruptible: Bool
        let work: @MainActor () async -> Void
    }

    private let slots: BackgroundSlots
    private var waiting: [Job] = []
    private var running: (job: Job, task: Task<Void, Never>)?
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []

    init(slots: BackgroundSlots) {
        self.slots = slots
    }

    var isIdle: Bool { running == nil && waiting.isEmpty }

    func add(
        _ kind: Kind, user: Bool, interruptible: Bool = false, _ work: @escaping @MainActor () async -> Void
    ) {
        let job = Job(kind: kind, isUser: user, interruptible: interruptible, work: work)
        if user {
            let firstBackground = waiting.firstIndex { !$0.isUser } ?? waiting.endIndex
            waiting.insert(job, at: firstBackground)
            if let running, !running.job.isUser, running.job.interruptible { running.task.cancel() }
        } else {
            guard !waiting.contains(where: { !$0.isUser && $0.kind == kind }) else { return }
            waiting.append(job)
        }
        startNext()
    }

    /// Returns once nothing waits or runs: for tests.
    func idle() async {
        guard !isIdle else { return }
        await withCheckedContinuation { idleWaiters.append($0) }
    }

    private func startNext() {
        guard running == nil else { return }
        guard !waiting.isEmpty else {
            let waiters = idleWaiters
            idleWaiters = []
            for waiter in waiters { waiter.resume() }
            return
        }
        let job = waiting.removeFirst()
        let slots = self.slots
        let task = Task { @MainActor [weak self] in
            if !job.isUser { await slots.acquire() }
            await job.work()
            if !job.isUser { slots.release() }
            self?.running = nil
            self?.startNext()
        }
        running = (job, task)
    }
}

/// At most `limit` background jobs run at once, across every repo (§4.3). User jobs don't take a slot.
@MainActor
final class BackgroundSlots {
    static let limit = 4

    private var used = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if used < Self.limit {
            used += 1
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if waiters.isEmpty {
            used -= 1
        } else {
            waiters.removeFirst().resume()  // the slot passes straight to the next one
        }
    }
}
