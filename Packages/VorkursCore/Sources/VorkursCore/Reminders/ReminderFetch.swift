import Foundation
import Synchronization

final class ReminderFetch: Sendable {
    enum Finish: Sendable {
        case delivered(ReminderPage)
        case unavailable
        case timeout
        case cancelled

        func value() throws -> ReminderPage {
            switch self {
            case .delivered(let page): page
            case .unavailable: throw VorkursError.message("The reminder fetch returned no result.")
            case .timeout: throw VorkursError.message("The reminder fetch timed out. Narrow the search.")
            case .cancelled: throw CancellationError()
            }
        }
    }

    private struct State {
        var continuation: CheckedContinuation<Finish, Never>?
        var finished: Finish?
    }

    private let state = Mutex(State())

    func install(_ continuation: CheckedContinuation<Finish, Never>) -> Bool {
        let result = state.withLock { state -> Finish? in
            if let finished = state.finished { return finished }
            state.continuation = continuation
            return nil
        }
        if let result { continuation.resume(returning: result); return false }
        return true
    }

    @discardableResult
    func finish(_ result: Finish) -> Bool {
        let (won, waiter) = state.withLock { state -> (Bool, CheckedContinuation<Finish, Never>?) in
            guard state.finished == nil else { return (false, nil) }
            state.finished = result
            let saved = state.continuation
            state.continuation = nil
            return (true, saved)
        }
        waiter?.resume(returning: result)
        return won
    }
}
