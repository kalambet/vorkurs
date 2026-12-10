import Darwin
import Foundation

enum AutomationFailure: LocalizedError, Sendable {
    case unavailable
    case busy
    case deadline
    case transport
    case authorization
    case worker(AutomationReply.Stage, Int?)

    var beforeDispatch: Bool {
        switch self {
        case .unavailable, .busy, .authorization, .worker(.input, _), .worker(.compile, _), .worker(.permission, _): true
        default: false
        }
    }

    var errorDescription: String? {
        switch self {
        case .unavailable: "The bundled automation helper is unavailable."
        case .busy: "The automation queue is busy."
        case .deadline: "The automation helper did not finish in time."
        case .transport: "The automation helper returned an invalid response."
        case .authorization: "The credential no longer has access to this integration."
        case .worker(.permission, _): "Open the source app and check its Automation permission in Vorkurs."
        case .worker(_, -1743): "Grant the integration's Automation permission in Vorkurs."
        case .worker(let stage, let code):
            "Automation failed during \(stage.rawValue) (\(code.map(String.init) ?? "no error code"))."
        }
    }
}

actor AutomationWorkerClient {
    private let executable: URL
    private var waiting: [UUID] = []
    private var active = false

    init(executable: URL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/VorkursAutomationWorker")) {
        self.executable = executable
    }

    // Each integration owns a separate instance and runs at most one worker.
    func call(_ request: AutomationRequest, authorize: @Sendable () async throws -> Void = {}) async throws -> [String] {
        let input = try JSONEncoder().encode(request)
        guard input.count <= 1_048_576 else { throw AutomationFailure.transport }
        guard waiting.count < 4 else { throw AutomationFailure.busy }
        let ticket = UUID()
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(15))
        waiting.append(ticket)
        defer { waiting.removeAll { $0 == ticket } }

        while active || waiting.first != ticket {
            try Task.checkCancellation()
            guard clock.now < deadline else { throw AutomationFailure.busy }
            try await Task.sleep(for: .milliseconds(50))
        }
        try DispatchAccess.check()
        guard clock.now < deadline else { throw AutomationFailure.busy }
        waiting.removeFirst()
        active = true
        defer { active = false }
        do { try await authorize() } catch { throw AutomationFailure.authorization }
        try DispatchAccess.check()

        let processURL = executable
        let permits = DispatchAccess.permits
        let work = Task.detached(priority: .utility) { try Self.execute(processURL, input: input, permits: permits) }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    private static func execute(_ executable: URL, input: Data, permits: [DispatchPermit]) throws -> [String] {
        try DispatchAccess.check(permits)
        let process = Process()
        let inputPipe = Pipe()
        let outputPipe = Pipe()
        process.executableURL = executable
        process.standardInput = inputPipe
        process.standardOutput = outputPipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw AutomationFailure.unavailable }

        let writer = inputPipe.fileHandleForWriting
        let reader = outputPipe.fileHandleForReading
        try? inputPipe.fileHandleForReading.close()
        try? outputPipe.fileHandleForWriting.close()
        defer {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
            try? writer.close()
            try? reader.close()
        }

        let writeFD = writer.fileDescriptor
        let readFD = reader.fileDescriptor
        guard fcntl(writeFD, F_SETFL, O_NONBLOCK) != -1,
              fcntl(readFD, F_SETFL, O_NONBLOCK) != -1,
              fcntl(writeFD, F_SETNOSIGPIPE, 1) != -1 else { throw AutomationFailure.transport }

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(30))
        var sent = 0
        var output = Data()
        var inputClosed = false
        var outputClosed = false
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while !outputClosed || process.isRunning {
            try Task.checkCancellation()
            guard clock.now < deadline else { throw AutomationFailure.deadline }
            if sent < input.count {
                try DispatchAccess.check(permits)
                let count = input.withUnsafeBytes { bytes in
                    guard let base = bytes.baseAddress else { return 0 }
                    return Darwin.write(writeFD, base.advanced(by: sent), input.count - sent)
                }
                if count > 0 { sent += count }
                else if count < 0 && errno != EAGAIN && errno != EINTR { throw AutomationFailure.transport }
            } else if !inputClosed {
                try writer.close()
                inputClosed = true
            }
            if !outputClosed {
                let count = Darwin.read(readFD, &buffer, buffer.count)
                if count > 0 {
                    guard output.count + count <= 4_194_304 else { throw AutomationFailure.transport }
                    output.append(contentsOf: buffer.prefix(count))
                } else if count == 0 { outputClosed = true }
                else if errno != EAGAIN && errno != EINTR { throw AutomationFailure.transport }
            }
            if !outputClosed || process.isRunning { Thread.sleep(forTimeInterval: 0.01) }
        }

        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let reply = try? JSONDecoder().decode(AutomationReply.self, from: output) else {
            throw AutomationFailure.transport
        }
        if let stage = reply.failedStage { throw AutomationFailure.worker(stage, reply.errorCode) }
        return reply.values
    }
}
