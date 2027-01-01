import Foundation

/// Runs a request and gives up on it after `seconds`. On a dead connection one
/// holds for a whole minute, and the page with it. Nobody waits that long to
/// be told to try again.
nonisolated func within<Answer: Sendable>(
    seconds: Double,
    _ request: @escaping @Sendable () async throws -> Answer
) async throws -> Answer {
    try await withThrowingTaskGroup(of: Answer.self) { group in
        group.addTask { try await request() }
        group.addTask {
            try await Task.sleep(for: .seconds(seconds))
            throw URLError(.timedOut)
        }
        defer { group.cancelAll() }
        guard let first = try await group.next() else { throw URLError(.unknown) }
        return first
    }
}
