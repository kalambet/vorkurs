import Foundation
import Darwin

/// Held for the app's lifetime so two installed/debug copies cannot run
/// independent coordinators against the same archive and credentials.
public final class ApplicationLock: Sendable {
    private let descriptor: Int32
    public init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let descriptor = open(directory.appendingPathComponent("application.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw VorkursError.message("Cannot acquire Vorkurs application lock") }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            throw VorkursError.message("Vorkurs is already running. Use the existing app instance.")
        }
        self.descriptor = descriptor
    }
    deinit { close(descriptor) }
}
