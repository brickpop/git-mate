import Foundation

/// A runner that answers from a closure instead of starting processes, for tests and previews.
/// It records every request, in order.
public final class FakeRunner: ProcessRunner, @unchecked Sendable {
    public typealias Answer = @Sendable (GitRequest) async -> GitResult

    private let answer: Answer
    private let lock = NSLock()
    private var recorded: [GitRequest] = []

    public init(_ answer: @escaping Answer) {
        self.answer = answer
    }

    /// Every request run so far, in order.
    public var requests: [GitRequest] { lock.withLock { recorded } }

    public func run(_ request: GitRequest) async -> GitResult {
        lock.withLock { recorded.append(request) }
        return await answer(request)
    }
}
