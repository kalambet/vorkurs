import Foundation
import Carbon

@main
struct MailWorkerMain {
    static func main() {
        // Synchronous entry point: NSAppleScript and all descriptors stay on the main thread.
        precondition(Thread.isMainThread)
        do {
            var input = Data()
            while let chunk = try FileHandle.standardInput.read(upToCount: 65536), !chunk.isEmpty {
                guard input.count + chunk.count <= 2_097_152 else { throw MailWireError.invalid }
                input.append(chunk)
            }
            let request = try JSONDecoder().decode(MailRequest.self, from: input)
            guard ["ping", "listAccounts", "inventory", "mailboxCount", "locateMessage", "metadataBatch", "listInboxes", "resolveArrival", "readBody", "compose"].contains(request.name) else { throw MailWireError.invalid }
            let executable = URL(fileURLWithPath: CommandLine.arguments[0])
            let resource = executable.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Mail.applescript")
            guard let script = NSAppleScript(source: try String(contentsOf: resource, encoding: .utf8)) else { throw MailWireError.invalid }
            var issue: NSDictionary?
            guard script.compileAndReturnError(&issue) else { replyFailure(issue, stage: "compile"); return }
            let event = NSAppleEventDescriptor(eventClass: AEEventClass(kASAppleScriptSuite), eventID: AEEventID(kASSubroutineEvent), targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
            event.setParam(.init(string: request.name.lowercased()), forKeyword: AEKeyword(keyASSubroutineName))
            let args = NSAppleEventDescriptor.list()
            for (i, argument) in request.parameters.enumerated() { args.insert(descriptor(argument), at: i + 1) }
            event.setParam(args, forKeyword: AEKeyword(keyDirectObject))
            let result = script.executeAppleEvent(event, error: &issue)
            if let issue { replyFailure(issue, stage: "execute") }
            else { reply(MailReply(value: try value(result), errorCode: nil)) }
        } catch {
            let failure = error as NSError
            reply(MailReply(value: nil, errorCode: failure.code, errorDetail: MailErrorDetail(
                stage: "worker", message: diagnosticText(failure.localizedDescription),
                domain: diagnosticText(failure.domain), code: failure.code)))
        }
    }
    static func replyFailure(_ issue: NSDictionary?, stage: String) {
        let range = (issue?[NSAppleScript.errorRange] as? NSValue)?.rangeValue
        reply(MailReply(value: nil, errorCode: issue?[NSAppleScript.errorNumber] as? Int ?? -1,
            errorDetail: MailErrorDetail(stage: stage,
                message: (issue?[NSAppleScript.errorMessage] as? String).map { diagnosticText($0) },
                briefMessage: (issue?[NSAppleScript.errorBriefMessage] as? String).map { diagnosticText($0) },
                rangeLocation: range?.location, rangeLength: range?.length)))
    }
    static func reply(_ reply: MailReply) {
        guard let data = try? JSONEncoder().encode(reply), data.count <= 33_554_432 else {
            try? FileHandle.standardOutput.write(contentsOf: Data("{\"errorCode\":-2}".utf8)); return
        }
        try? FileHandle.standardOutput.write(contentsOf: data)
    }
    static func descriptor(_ argument: MailArgument) -> NSAppleEventDescriptor {
        switch argument {
        case .text(let s): return .init(string: s)
        case .integer(let n): return .init(int32: Int32(clamping: n))
        case .boolean(let b): return .init(boolean: b)
        case .strings(let strings):
            let list = NSAppleEventDescriptor.list()
            for (i, s) in strings.enumerated() { list.insert(.init(string: s), at: i + 1) }
            return list
        }
    }
    static func value(_ d: NSAppleEventDescriptor) throws -> MailValue {
        if d.descriptorType == typeAEList {
            return MailValue(list: try (0..<d.numberOfItems).map {
                guard let item = d.atIndex($0 + 1) else { throw MailWireError.invalid }
                return try value(item)
            })
        }
        if d.descriptorType == typeLongDateTime { return MailValue(date: d.dateValue?.timeIntervalSince1970) }
        return MailValue(stringValue: d.stringValue, int32Value: d.int32Value, booleanValue: d.booleanValue)
    }
}
