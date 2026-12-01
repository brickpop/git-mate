import Foundation
import Testing

@testable import GitMateCore

/// One git process per repo, user actions first (§4.3).
@MainActor
@Suite struct RepoQueueTests {
    /// Records what ran, in order.
    @MainActor final class Log {
        var lines: [String] = []
    }

    @Test func jobsRunOneAtATimeInOrder() async {
        let queue = RepoQueue(slots: BackgroundSlots())
        let log = Log()
        for name in ["a", "b", "c"] {
            queue.add(.action(.commit), user: true) {
                log.lines.append("start \(name)")
                try? await Task.sleep(for: .milliseconds(10))
                log.lines.append("end \(name)")
            }
        }
        await queue.idle()
        #expect(log.lines == ["start a", "end a", "start b", "end b", "start c", "end c"])
    }

    @Test func userJobsGoAheadOfWaitingBackgroundJobs() async {
        let queue = RepoQueue(slots: BackgroundSlots())
        let log = Log()
        queue.add(.refresh, user: false) {
            log.lines.append("refresh 1")
            try? await Task.sleep(for: .milliseconds(20))
        }
        queue.add(.action(.fetch), user: false) { log.lines.append("fetch") }
        queue.add(.action(.commit), user: true) { log.lines.append("commit") }
        await queue.idle()
        #expect(log.lines == ["refresh 1", "commit", "fetch"])
    }

    @Test func aRefreshAlreadyWaitingIsntQueuedTwice() async {
        let queue = RepoQueue(slots: BackgroundSlots())
        let log = Log()
        queue.add(.action(.commit), user: true) { try? await Task.sleep(for: .milliseconds(20)) }
        for _ in 0..<5 { queue.add(.refresh, user: false) { log.lines.append("refresh") } }
        await queue.idle()
        #expect(log.lines == ["refresh"])
    }

    @Test func aUserJobCancelsARunningInterruptibleBackgroundJob() async {
        let queue = RepoQueue(slots: BackgroundSlots())
        let log = Log()
        let started = Gate()
        queue.add(.action(.fetch), user: false, interruptible: true) {
            started.open()
            do {
                // The commit is added while this runs, so only cancellation ends it early. Without
                // it, the test fails after a minute instead of hanging.
                try await Task.sleep(for: .seconds(60))
                log.lines.append("fetch finished")
            } catch {
                log.lines.append("fetch cancelled")
            }
        }
        await started.wait()
        queue.add(.action(.commit), user: true) { log.lines.append("commit") }
        await queue.idle()
        #expect(log.lines == ["fetch cancelled", "commit"])
    }

    @Test func atMostFourBackgroundJobsRunAcrossRepos() async {
        let slots = BackgroundSlots()
        let queues = (0..<10).map { _ in RepoQueue(slots: slots) }
        let fourRunning = Gate()
        let finish = Gate()
        var running = 0
        var most = 0
        for queue in queues {
            queue.add(.refresh, user: false) {
                running += 1
                most = max(most, running)
                if running == 4 { fourRunning.open() }
                await finish.wait()
                running -= 1
            }
        }
        await fourRunning.wait()
        // A user job doesn't wait for a slot: it runs while all four are taken.
        let userQueue = RepoQueue(slots: slots)
        var userRanWhileFull = false
        userQueue.add(.action(.commit), user: true) {
            userRanWhileFull = running == 4
            finish.open()
        }
        for queue in queues + [userQueue] { await queue.idle() }
        #expect(most == 4)
        #expect(userRanWhileFull)
    }
}
