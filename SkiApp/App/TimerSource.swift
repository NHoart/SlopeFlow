import Foundation

#if DEBUG
    @MainActor final class TimerSource: LocationSource {
        // No sensor access or synthetic samples.
        let access = Access.undetermined
        func requestAccess() async -> Access { access }
        private var continuation: AsyncStream<SourceEvent>.Continuation?

        func start() throws -> AsyncStream<SourceEvent> {
            let pair = AsyncStream<SourceEvent>.makeStream()
            continuation = pair.continuation
            return pair.stream
        }

        func stop() {
            continuation?.finish()
            continuation = nil
        }
    }
#endif

enum RecordingClock {
    static func ticks() -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { output in
            let task = Task {
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(1))
                    output.yield(())
                }
            }
            output.onTermination = { _ in task.cancel() }
        }
    }
}
