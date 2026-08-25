import Foundation

// MARK: - Waiting for asynchronous state to settle
//
// Several suites drive a view model, let its `Task`s run, then assert. They
// did that with a fixed number of yields:
//
//     for _ in 0..<8 { await Task.yield() }
//
// Eight yields is plenty when a suite runs alone and nothing else is
// competing for the main actor. Swift Testing runs the whole suite
// concurrently in one process, so under full-suite load the work being waited
// on can still be queued behind several hundred other tests' continuations
// when the eighth yield returns. The result is a test that passes in
// isolation and fails in the full run — which reads exactly like a real
// regression and costs real time to chase.
//
// `settle(until:)` waits for the CONDITION rather than for a fixed number of
// scheduler hops: it returns as soon as the expectation holds, and gives up
// after a bound so a genuine failure still fails fast rather than hanging.

/// Yields until `condition` holds, or `maxYields` is exhausted.
///
/// Returns whether the condition was met, so a caller can assert on it and
/// get a clear failure instead of a timeout.
@MainActor
@discardableResult
func settle(
    maxYields: Int = 500,
    until condition: () -> Bool
) async -> Bool {
    for _ in 0..<maxYields {
        if condition() { return true }
        await Task.yield()
    }
    return condition()
}

/// Unconditional drain, for the cases where there is no single predicate to
/// wait on. Still far more generous than the original eight, because the
/// cost of over-yielding is microseconds and the cost of under-yielding is a
/// phantom failure.
@MainActor
func drainMainActor(yields: Int = 200) async {
    for _ in 0..<yields { await Task.yield() }
}
