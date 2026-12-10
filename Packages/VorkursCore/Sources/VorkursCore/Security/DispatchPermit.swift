import Foundation
import Synchronization

final class DispatchPermit: Sendable {
    private let valid = Mutex(true)

    func invalidate() { valid.withLock { $0 = false } }

    func check() throws {
        guard valid.withLock({ $0 }) else {
            throw VorkursError.message("The client or integration access changed before dispatch.")
        }
    }
}

enum DispatchAccess {
    @TaskLocal static var permits: [DispatchPermit] = []

    static func check() throws { try check(permits) }

    static func check(_ permits: [DispatchPermit]) throws {
        for permit in permits { try permit.check() }
        try Task.checkCancellation()
    }
}
