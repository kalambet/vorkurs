import Foundation
import Darwin
import Synchronization

/// Scheduling state belongs exclusively to control; each call protects its own cancellation.
final class MailWorkerClient: @unchecked Sendable {
    private let control = DispatchQueue(label: "com.kalambet.vorkurs.mail-scheduler", qos: .utility)
    private let execution = DispatchQueue(label: "com.kalambet.vorkurs.mail-workers", qos: .utility, attributes: .concurrent)
    private let executable: URL
    private let timeout: TimeInterval
    private let policy: MailAutomationPolicy
    private struct Pending: Sendable {
        let input: Data
        let call: WorkerCall
        let exclusive: Bool
        let deadline: TimeInterval
        let permits: [DispatchPermit]
    }
    private var pending: [Pending] = []
    private var active = 0
    private var writeActive = false
    private var recoveryUntil: TimeInterval = 0
    private var recoveryWake: DispatchWorkItem?

    init(executable: URL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/VorkursMailWorker"), timeout: TimeInterval = 45,
         policy: MailAutomationPolicy = .init()) {
        self.executable = executable; self.timeout = timeout; self.policy = policy
    }
    func call(_ request: MailRequest) async throws -> MailValue {
        try Task.checkCancellation()
        let input = try JSONEncoder().encode(request)
        guard input.count <= 2_097_152 else { throw VorkursError.message("Mail request exceeds size limit") }
        let call = WorkerCall()
        let item = Pending(input: input, call: call, exclusive: request.name == "compose",
                           deadline: ProcessInfo.processInfo.systemUptime + policy.admissionTimeout,
                           permits: DispatchAccess.permits)
        do { return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                call.install(continuation)
                control.async {
                    self.drain()
                    let canStart = self.pending.isEmpty && !self.writeActive &&
                        self.active < max(1, self.policy.maximumConcurrentOperations) &&
                        (!item.exclusive || self.active == 0) &&
                        ProcessInfo.processInfo.systemUptime >= self.recoveryUntil
                    guard canStart || self.pending.count < self.policy.maximumPending else {
                        call.finish(.failure(MailWorkerFailure.busy)); return
                    }
                    self.pending.append(item)
                    self.drain()
                }
                control.asyncAfter(deadline: .now() + policy.admissionTimeout) { [weak self, weak call] in
                    call?.expireAdmission(); self?.drain()
                }
            }
        } onCancel: {
            call.cancel()
            self.control.async { self.drain() }
        } } catch is CancellationError { throw CancellationError() }
        catch {
            if let failure = error as? MailWorkerFailure, failure.context != nil { throw failure }
            throw MailWorkerFailure.contextual(error as? MailWorkerFailure ?? .transport(diagnosticText(error.localizedDescription)),
                WorkerFailureContext(operation: request.name, occurredAt: Date().timeIntervalSince1970,
                    elapsedMilliseconds: nil, deadlineSeconds: timeout, detail: nil))
        }
    }
    private func drain() {
        pending.removeAll { item in
            if ProcessInfo.processInfo.systemUptime >= item.deadline { item.call.expireAdmission() }
            return item.call.isFinished
        }
        guard !pending.isEmpty else { return }
        let delay = recoveryUntil - ProcessInfo.processInfo.systemUptime
        if delay > 0 {
            if recoveryWake == nil {
                let wake = DispatchWorkItem { [weak self] in
                    self?.recoveryWake = nil; self?.drain()
                }
                recoveryWake = wake
                control.asyncAfter(deadline: .now() + delay, execute: wake)
            }
            return
        }
        while !pending.isEmpty && !writeActive && active < max(1, policy.maximumConcurrentOperations) {
            if pending[0].exclusive && active > 0 { return }
            let item = pending.removeFirst()
            do { try item.call.begin() } catch { item.call.finish(.failure(error)); continue }
            active += 1
            if item.exclusive { writeActive = true }
            execution.async {
                let result = Result { try self.run(item.input, call: item.call, permits: item.permits) }
                self.control.async {
                    self.active -= 1
                    if item.exclusive { self.writeActive = false }
                    let timedOut: Bool
                    if case .failure(let failure as MailWorkerFailure) = result { timedOut = failure.isTimeout }
                    else { timedOut = false }
                    if timedOut || (item.call.wasDispatched && item.call.isCancelled) {
                        self.recoveryUntil = max(self.recoveryUntil, ProcessInfo.processInfo.systemUptime + self.policy.recoveryRest)
                    }
                    item.call.finish(result)
                    self.drain()
                }
            }
        }
    }
    private func run(_ input: Data, call: WorkerCall, permits: [DispatchPermit]) throws -> MailValue {
        do { return try execute(input, call: call, permits: permits) }
        catch is CancellationError { throw CancellationError() }
        catch {
            let failure = error as? MailWorkerFailure ?? .transport(diagnosticText(error.localizedDescription))
            let request = try? JSONDecoder().decode(MailRequest.self, from: input)
            throw MailWorkerFailure.contextual(failure, WorkerFailureContext(
                operation: request?.name ?? "unknown", occurredAt: Date().timeIntervalSince1970,
                elapsedMilliseconds: call.dispatchedAt.map { (ProcessInfo.processInfo.systemUptime - $0) * 1000 },
                deadlineSeconds: timeout, detail: failure.context?.detail))
        }
    }
    private func execute(_ input: Data, call: WorkerCall, permits: [DispatchPermit]) throws -> MailValue {
        try call.check()
        try DispatchAccess.check(permits)
        let process = Process(), incoming = Pipe(), outgoing = Pipe()
        process.executableURL = executable
        process.standardInput = incoming; process.standardOutput = outgoing
        process.standardError = FileHandle.nullDevice
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        do { try process.run() }
        catch {
            let e = error as NSError
            throw MailWorkerFailure.contextual(.launchFailed, WorkerFailureContext(operation: "launch",
                occurredAt: Date().timeIntervalSince1970, elapsedMilliseconds: nil, deadlineSeconds: timeout,
                detail: MailErrorDetail(stage: "launch", message: diagnosticText(e.localizedDescription), domain: diagnosticText(e.domain), code: e.code)))
        }
        call.markDispatched()
        let writer = incoming.fileHandleForWriting, reader = outgoing.fileHandleForReading
        try? incoming.fileHandleForReading.close(); try? outgoing.fileHandleForWriting.close()
        defer {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
            try? writer.close(); try? reader.close()
        }
        let w = writer.fileDescriptor, r = reader.fileDescriptor
        guard fcntl(w, F_SETFL, O_NONBLOCK) != -1, fcntl(r, F_SETFL, O_NONBLOCK) != -1,
              fcntl(w, F_SETNOSIGPIPE, 1) != -1 else { throw VorkursError.message("Mail pipe setup failed") }
        var offset = 0, output = Data(), eof = false, closedInput = false
        var buffer = [UInt8](repeating: 0, count: 65536)
        while !eof || process.isRunning {
            try call.check()
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw MailWorkerFailure.deadline }
            if offset < input.count {
                try DispatchAccess.check(permits)
                let written = input.withUnsafeBytes { bytes in Darwin.write(w, bytes.baseAddress!.advanced(by: offset), input.count - offset) }
                if written > 0 { offset += written }
                else if written < 0 && errno != EAGAIN && errno != EINTR { throw VorkursError.message("Mail worker input failed") }
            } else if !closedInput { try writer.close(); closedInput = true }
            let count = Darwin.read(r, &buffer, buffer.count)
            if count > 0 {
                guard output.count + count <= 33_554_432 else { throw VorkursError.message("Mail response exceeds size limit") }
                output.append(contentsOf: buffer.prefix(count))
            } else if count == 0 { eof = true }
            else if errno != EAGAIN && errno != EINTR { throw VorkursError.message("Mail worker output failed") }
            if count <= 0 { Thread.sleep(forTimeInterval: 0.01) }
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw VorkursError.message("Mail worker exited with status \(process.terminationStatus)") }
        guard let reply = try? JSONDecoder().decode(MailReply.self, from: output) else { throw VorkursError.message("Malformed Mail worker response") }
        if let code = reply.errorCode {
            throw MailWorkerFailure.contextual(.appleEvent(code), WorkerFailureContext(operation: "execute",
                occurredAt: Date().timeIntervalSince1970, elapsedMilliseconds: nil, deadlineSeconds: timeout, detail: reply.errorDetail))
        }
        guard let value = reply.value else { throw VorkursError.message("Empty Mail worker response") }
        return value
    }
}
private final class WorkerCall: Sendable {
    private struct State {
        var continuation: CheckedContinuation<MailValue, Error>?
        var result: Result<MailValue, Error>?
        var started = false
        var dispatched = false
        var dispatchedAt: Double?
        var cancelled = false
        mutating func finish(_ value: Result<MailValue, Error>) {
            guard result == nil else { return }
            result = value
            continuation?.resume(with: value)
            continuation = nil
        }
    }
    private let state = Mutex(State())
    var isFinished: Bool { state.withLock { $0.result != nil } }
    var wasDispatched: Bool { state.withLock { $0.dispatched } }
    var dispatchedAt: Double? { state.withLock { $0.dispatchedAt } }
    func markDispatched() { state.withLock { $0.dispatched = true; $0.dispatchedAt = ProcessInfo.processInfo.systemUptime } }
    var isCancelled: Bool { state.withLock { $0.cancelled } }
    func install(_ continuation: CheckedContinuation<MailValue, Error>) {
        state.withLock {
            if let result = $0.result { continuation.resume(with: result) }
            else { $0.continuation = continuation }
        }
    }
    func check() throws {
        try state.withLock {
            if $0.cancelled { throw CancellationError() }
            if let result = $0.result { _ = try result.get() }
        }
    }
    func begin() throws {
        try state.withLock {
            if $0.cancelled { throw CancellationError() }
            if let result = $0.result { _ = try result.get() }
            $0.started = true
        }
    }
    func expireAdmission() {
        state.withLock { if !$0.started { $0.finish(.failure(MailWorkerFailure.queueExpired)) } }
    }
    func finish(_ result: Result<MailValue, Error>) { state.withLock { $0.finish(result) } }
    func cancel() {
        state.withLock {
            $0.cancelled = true
            // Active calls finish only after the worker has been killed and reaped.
            if !$0.started { $0.finish(.failure(CancellationError())) }
        }
    }
}

struct WorkerFailureContext: Codable, Sendable {
    var operation: String
    var occurredAt: Double
    var elapsedMilliseconds: Double?
    var deadlineSeconds: Double
    var detail: MailErrorDetail?
}
indirect enum MailWorkerFailure: LocalizedError, Sendable {
    case deadline, appleEvent(Int), busy, queueExpired, launchFailed
    case transport(String)
    case contextual(MailWorkerFailure, WorkerFailureContext)
    var context: WorkerFailureContext? { if case .contextual(_, let context) = self { context } else { nil } }
    var numericCode: Int? { switch self { case .appleEvent(let code): code; case .contextual(let cause, _): cause.numericCode; default: nil } }
    var isNotStarted: Bool { switch self { case .contextual(let cause, _): cause.isNotStarted; case .busy, .queueExpired, .launchFailed: true; default: false } }
    var isTimeout: Bool { switch self { case .contextual(let cause, _): cause.isTimeout; case .deadline, .appleEvent(-1712): true; default: false } }
    var errorDescription: String? {
        switch self {
        case .contextual(let cause, let context):
            (cause.errorDescription ?? "Mail failure") + (context.operation == "compose" && !cause.isNotStarted ? " Interrupted writes have uncertain outcomes." : "")
        case .transport(let message): message
        case .busy: "Mail automation queue is full; request did not start."
        case .queueExpired: "Mail automation admission expired; request did not start."
        case .launchFailed: "Mail worker could not launch; request did not start."
        case .deadline: "Mail worker exceeded its deadline."
        case .appleEvent(let code): "Mail automation failed (\(code)). Check Mail access and availability."
        }
    }
}
