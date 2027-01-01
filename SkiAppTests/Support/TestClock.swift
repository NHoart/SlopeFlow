import Foundation

@testable import SkiApp

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var seconds: Double = 0
    private let pair = AsyncStream<Void>.makeStream()
    func now() -> Date { lock.withLock { SkiFixtures.t0.addingTimeInterval(seconds) } }
    func ticks() -> AsyncStream<Void> { pair.stream }
    func advance(to value: Double) {
        lock.withLock { seconds = value }
        pair.continuation.yield(())
    }
}
