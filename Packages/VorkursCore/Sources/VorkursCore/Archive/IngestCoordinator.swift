import Foundation

public actor IngestCoordinator {
    private let store: ArchiveStore
    private let mail: any MailReading
    private let reserveBytes: Int64
    private let policy: MailAutomationPolicy
    private var task: Task<Void, Never>?
    private var sweeping = false
    private var sourcesRetryAt = Date.distantPast
    public private(set) var runState: SyncRunState = .paused
    public private(set) var state = "Paused"
    public private(set) var lastError = ""
    public init(store: ArchiveStore, mail: any MailReading, reserveBytes: Int64 = 2_147_483_648, maximumConcurrentOperations: Int = 2) {
        var policy = MailAutomationPolicy(); policy.maximumConcurrentOperations = min(2, max(1, maximumConcurrentOperations))
        self.init(store: store, mail: mail, reserveBytes: reserveBytes, policy: policy)
    }
    init(store: ArchiveStore, mail: any MailReading, reserveBytes: Int64 = 2_147_483_648,
         policy: MailAutomationPolicy) {
        self.store = store; self.mail = mail; self.reserveBytes = reserveBytes; self.policy = policy
    }
    public func start() {
        guard task == nil else { return }
        runState = .running
        task = Task {
            while !Task.isCancelled {
                do {
                    try await sweep()
                    runState = .waiting; state = "Waiting for next sync"
                    try await Task.sleep(for: .seconds(policy.cycleInterval))
                } catch is CancellationError { break }
                catch {
                    lastError = error.localizedDescription
                    runState = .recovering; state = "Waiting for Mail to recover"
                    do { try await Task.sleep(for: .seconds(policy.recoveryRest)) } catch { break }
                }
            }
            task = nil; runState = .paused; state = "Paused"
        }
    }
    public func stop() async { let running = task; if running != nil { runState = .pausing; state = "Pausing…" }; running?.cancel(); await running?.value }
    public func pause() { runState = .pausing; state = "Pausing…"; task?.cancel() }
    public func sweep() async throws {
        guard !sweeping else { return }
        sweeping = true
        defer { sweeping = false }
        try Task.checkCancellation(); try checkSpace()
        try await store.recoverSyncClaims()
        do {
            if try await store.roundDue(interval: policy.reconciliationInterval) {
                runState = .discovering; state = "Discovering mailboxes…"
                let boxes: [MailboxInfo]
                do { boxes = try await mail.inventory() }
                catch is CancellationError { throw CancellationError() }
                catch {
                    await store.recordDiagnostic(IndexingDiagnostic(operation: "inventory", error: error, outcome: "recovering"))
                    throw error
                }
                try Task.checkCancellation()
                try await store.beginRound(boxes, reconciliationInterval: 0, requiredPasses: 2)
                try await refreshArrivalSources(force: true)
            }
            while try await store.hasPendingMetadata() {
                runState = .running; state = "Collecting headers and attachment information"
                try await withThrowingTaskGroup(of: Void.self) { group in
                    for _ in 0..<max(1, policy.maximumConcurrentOperations) {
                        group.addTask { try await self.metadataStep() }
                    }
                    for try await _ in group {}
                }
                if try await store.hasPendingMetadata() { try await arrivalSlice() }
            }
            if try await store.roundPhase() == .metadata {
                try Task.checkCancellation()
                let boxes = try await store.completedRoundMailboxes()
                if let candidate = try await store.missingCandidate(in: boxes) {
                    let presence = try await mail.presence(job: candidate)
                    try await store.recordPresence(presence, job: candidate)
                }
                try await store.reconcileArrivalHints()
                try await store.enterContentPhase()
            }
            repeat {
                try await arrivalSlice()
                runState = .running; state = "Caching message content"
                // A finite group refills up to ten operations, then drains before metadata.
                try await withThrowingTaskGroup(of: Bool.self) { group in
                    let slots = max(1, policy.maximumConcurrentOperations)
                    var submitted = slots
                    for _ in 0..<slots { group.addTask { try await self.bodyStep() } }
                    for try await worked in group {
                        if worked && submitted < 10 {
                            submitted += 1
                            group.addTask { try await self.bodyStep() }
                        }
                    }
                }
                try Task.checkCancellation()
                if try await !store.hasPendingRoundBodies() {
                    try await store.completeRound(interval: policy.reconciliationInterval)
                }
                // Do not start a second full round inside this sweep; yield to the loop.
                if try await store.roundDue(interval: policy.reconciliationInterval) { break }
            } while try await store.hasReadyBodies()
        } catch {
            try await store.recoverSyncClaims()
            throw error
        }
    }
    private func refreshArrivalSources(force: Bool = false) async throws {
        guard let arrivals = mail as? any ArrivalReading, Date() >= sourcesRetryAt else { return }
        if !force, try await store.hasArrivalSources() { return }
        sourcesRetryAt = Date().addingTimeInterval(policy.recoveryRest)
        do {
            let boxes = try await arrivals.inboxes()
            let accounts = try await arrivals.accounts()
            try await store.saveArrivalSources(boxes, accounts: accounts)
        } catch is CancellationError { throw CancellationError() }
        catch {
            await store.recordDiagnostic(IndexingDiagnostic(operation: "arrivalSources", error: error, outcome: "recovering"))
            throw error
        }
    }
    private func arrivalSlice() async throws {
        try Task.checkCancellation()
        guard let arrivals = mail as? any ArrivalReading,
              try await store.hasPendingArrivals() else { return }
        try await refreshArrivalSources()
        guard let batch = try await store.beginArrivalBatch() else { return }
        for _ in 0..<16 {
            guard try await store.remainingArrivalOperations(in: batch) > 0, let job = try await store.claimArrival(in: batch) else { break }
            guard ArrivalIdentity.messageID(job.hint.messageID) != nil,
                  let mailbox = try await store.arrivalCandidate(job) else {
                try await store.deferArrival(job, reason: "No confirmed lookup scope or usable Message-ID; awaiting reconciliation", retry: false)
                continue
            }
            do {
                try Task.checkCancellation()
                try await store.recordArrivalOperation(in: batch)
                switch try await arrivals.resolveArrival(job.hint, in: mailbox) {
                case .confirmed(let source, let metadata):
                    guard source.id == mailbox.id else { throw VorkursError.message("Arrival lookup returned a different mailbox") }
                    try await store.saveArrival(job, mailbox: source, metadata: metadata)
                case .notVisibleYet:
                    try await store.deferArrival(job, reason: "Not visible in the checked inbox", retry: true)
                case .ambiguous, .unavailable:
                    try await store.deferArrival(job, reason: "Identity or membership is unresolved; awaiting reconciliation", retry: false)
                }
            } catch is CancellationError { throw CancellationError() }
            catch {
                await store.recordDiagnostic(IndexingDiagnostic(operation: "resolveArrival", error: error, mailbox: mailbox,
                    outcome: (error as? MailWorkerFailure)?.isNotStarted == true ? "notStarted" : "retryOrDeferred"))
                lastError = error.localizedDescription
                if let failure = error as? MailWorkerFailure, failure.isNotStarted { throw failure }
                try await store.deferArrival(job, reason: error.localizedDescription, retry: true)
                if let failure = error as? MailWorkerFailure, failure.isTimeout {
                    try await store.finishArrivalBatch(batch)
                    throw failure
                }
            }
        }
        try await store.finishArrivalBatch(batch)
    }
    private func metadataStep() async throws {
        try Task.checkCancellation(); try checkSpace()
        guard let job = try await store.claimMailbox() else { return }
        var attempt = IndexingDiagnostic(operation: "metadataBatch", error: VorkursError.message(""), mailbox: job.mailbox, outcome: "deferred")
        do { try await scan(job, attempt: &attempt) }
        catch is CancellationError { throw CancellationError() }
        catch {
            var event = IndexingDiagnostic(operation: "metadataBatch", error: error, mailbox: job.mailbox,
                outcome: (error as? MailWorkerFailure)?.isNotStarted == true ? "notStarted" : "deferred")
            event.offset = attempt.offset; event.requestedCount = attempt.requestedCount
            event.pass = attempt.pass; event.expectedCount = attempt.expectedCount
            await store.recordDiagnostic(event)
            lastError = error.localizedDescription
            if let failure = error as? MailWorkerFailure, failure.isNotStarted { throw failure }
            try await store.finishMailbox(job.mailbox.id, error: error.localizedDescription)
            if let failure = error as? MailWorkerFailure, failure.isTimeout { throw failure }
        }
    }
    private func scan(_ job: RoundMailbox, attempt: inout IndexingDiagnostic) async throws {
        let box = job.mailbox
        guard var checkpoint = try await store.checkpoint(for: box, reconciliationInterval: 0) else {
            try await store.finishMailbox(box.id); return
        }
        checkpoint.observed = job.bound
        if checkpoint.nextOffset <= job.bound {
            try Task.checkCancellation(); try checkSpace()
            checkpoint.batchSize = max(1, min(policy.metadataMaximum, checkpoint.batchSize))
            attempt.offset = checkpoint.nextOffset
            attempt.requestedCount = min(checkpoint.batchSize, job.bound - checkpoint.nextOffset + 1)
            attempt.pass = checkpoint.pass; attempt.expectedCount = job.bound
            let observed: Int, records: [MailMetadata]
            do {
                (observed, records) = try await mail.metadata(mailbox: box, first: checkpoint.nextOffset,
                    count: min(checkpoint.batchSize, job.bound - checkpoint.nextOffset + 1))
            } catch let failure as MailWorkerFailure where failure.isTimeout {
                checkpoint.batchSize = max(1, checkpoint.batchSize / 2)
                try await store.saveCheckpoint(checkpoint)
                throw failure
            }
            checkpoint.lastObservedCount = observed
            if observed != job.bound { checkpoint.unstable = true }
            if records.isEmpty {
                guard checkpoint.nextOffset > observed else { throw VorkursError.message("Mailbox returned no metadata before its observed end") }
                checkpoint.unstable = true; checkpoint.nextOffset = job.bound + 1
                try await store.saveCheckpoint(checkpoint)
            }
            checkpoint.nextOffset += records.count
            try await store.ingest(records, mailbox: box, generation: checkpoint.generation, nextOffset: checkpoint.nextOffset, checkpoint: checkpoint)
        }
        guard checkpoint.nextOffset > job.bound else { try await store.yieldMailbox(box.id); return }
        let needsSecondPass = try await store.roundRequiredPasses() == 2 && checkpoint.pass == 0 && !checkpoint.unstable
        try await store.completePass(checkpoint, mailbox: box, finishRoundMailbox: !needsSecondPass)
        if needsSecondPass { try await store.yieldMailbox(box.id) }
    }
    private func bodyStep() async throws -> Bool {
        try Task.checkCancellation(); try checkSpace()
        guard let job = try await store.claimRoundBody() else { return false }
        do {
            let body = try await mail.body(mailbox: job.mailbox, id: job.localID)
            try await store.saveBody(body, job: job, finishRound: true)
        } catch is CancellationError { throw CancellationError() }
        catch {
            var event = IndexingDiagnostic(operation: "readBody", error: error, mailbox: job.mailbox,
                outcome: (error as? MailWorkerFailure)?.isNotStarted == true ? "notStarted" : "retryOrDeferred")
            event.localMessageID = job.localID
            await store.recordDiagnostic(event)
            lastError = error.localizedDescription
            if let failure = error as? MailWorkerFailure, failure.isNotStarted { throw failure }
            let timeout = (error as? MailWorkerFailure)?.isTimeout == true
            try await store.deferBody(job.id, error: error.localizedDescription, countAttempt: !timeout)
            if timeout { throw error }
        }
        return true
    }
    private func checkSpace() throws {
        let attrs = try FileManager.default.attributesOfFileSystem(forPath: store.directory.path)
        if let bytes = attrs[.systemFreeSize] as? NSNumber, bytes.int64Value < reserveBytes { throw VorkursError.message("Indexing paused: free disk space is below the configured reserve") }
    }
}
