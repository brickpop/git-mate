import Foundation

// The clock the model's fetch rules use (§2, §5.2). Tests and previews use `ManualClock`.

/// The wall clock.
@MainActor
public protocol Clock: AnyObject, Sendable {
    var now: Date { get }
}

/// The real wall clock.
@MainActor
public final class SystemClock: Clock {
    public nonisolated init() {}
    public var now: Date { Date() }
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
