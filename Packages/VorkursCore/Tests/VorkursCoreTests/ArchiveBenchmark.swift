import Foundation
import Testing
import Darwin
@testable import VorkursCore

@Test(.enabled(if: ProcessInfo.processInfo.environment["VORKURS_BENCHMARK"] == "1"))
func archiveAtTwoHundredThousandRecords() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VorkursBenchmark-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try ArchiveStore(directory: folder)
    let box = MailboxInfo(accountID:"fixture",path:["Archive"],count:200_000)
    try await store.saveMailboxes([box])
    let start = Date()
    for batch in 0..<2000 {
        let rows = (0..<100).map { offset in
            let id = batch * 100 + offset
            return MailMetadata(localID:Int64(id),rfcID:"fixture-\(id)",subject:"Bauhaus workshop \(id)",sender:"fixture@example.test",recipients:"",sentAt:Double(id),receivedAt:Double(id),isRead:true,isFlagged:false)
        }
        try await store.ingest(rows,mailbox:box,generation:"benchmark",nextOffset:(batch+1)*100+1)
    }
    let ingestion = Date().timeIntervalSince(start)
    let latencies = try await withThrowingTaskGroup(of: [Double].self) { group in
        group.addTask {
            for batch in 0..<100 {
                let rows = (0..<100).map { offset in
                    let id = 200_000 + batch * 100 + offset
                    return MailMetadata(localID: Int64(id), rfcID: "fixture-\(id)", subject: "Bauhaus workshop \(id)", sender: "fixture@example.test", recipients: "", sentAt: Double(id), receivedAt: Double(id), isRead: true, isFlagged: false)
                }
                try await store.ingest(rows, mailbox: box, generation: "concurrent", nextOffset: 200_001 + (batch + 1) * 100)
            }
            return []
        }
        group.addTask {
            var results: [Double] = []
            var query = SearchOptions(); query.query = "workshop"
            for _ in 0..<20 {
                let t = Date(); let page = try await store.search(query); #expect(page.hits.count == 25)
                results.append(Date().timeIntervalSince(t))
            }
            return results
        }
        var results: [Double] = []
        for try await values in group { results += values }
        return results.sorted()
    }
    var usage = rusage(); _ = getrusage(RUSAGE_SELF, &usage)
    print("Synthetic archive benchmark: initialRecords=200000 ingestSeconds=\(ingestion) concurrentWrites=10000 searchP95Seconds=\(latencies[18]) processPeakBytes=\(usage.ru_maxrss)")
    #expect(try await store.status().messages == 210_000)
}
