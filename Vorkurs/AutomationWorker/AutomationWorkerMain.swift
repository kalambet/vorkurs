import Carbon
import Foundation

@main
struct AutomationWorkerMain {
    static func main() {
        let reply = run()
        guard let data = try? JSONEncoder().encode(reply), data.count <= 4_194_304 else {
            FileHandle.standardOutput.write(Data(#"{"values":[],"failedStage":"output"}"#.utf8))
            return
        }
        FileHandle.standardOutput.write(data)
    }

    private static func run() -> AutomationReply {
        precondition(Thread.isMainThread)
        let inputLimit = 1_048_576
        var input = Data()
        do {
            while let chunk = try FileHandle.standardInput.read(upToCount: 65_536), !chunk.isEmpty {
                guard input.count + chunk.count <= inputLimit else {
                    return .init(failedStage: .input)
                }
                input.append(chunk)
            }
        } catch {
            return .init(failedStage: .input, errorCode: (error as NSError).code)
        }
        guard let request = try? JSONDecoder().decode(AutomationRequest.self, from: input),
              accepts(request) else { return .init(failedStage: .input) }
        #if !INTEGRATION_FIXTURES
        if request.operation != "readiness" {
            let target = NSAppleEventDescriptor(bundleIdentifier: request.target.bundleIdentifier)
            let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, false)
            guard status == noErr else { return .init(failedStage: .permission, errorCode: Int(status)) }
        }
        #endif

        let resources = Bundle.main.executableURL?.deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources")
        guard let scriptURL = resources?.appendingPathComponent(request.target.resourceName + ".applescript"),
              let source = try? String(contentsOf: scriptURL, encoding: .utf8),
              let script = NSAppleScript(source: source) else { return .init(failedStage: .compile) }
        var error: NSDictionary?
        guard script.compileAndReturnError(&error) else {
            return .init(failedStage: .compile, errorCode: error?[NSAppleScript.errorNumber] as? Int)
        }

        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kASAppleScriptSuite),
            eventID: AEEventID(kASSubroutineEvent),
            targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        event.setParam(.init(string: request.operation), forKeyword: AEKeyword(keyASSubroutineName))
        let arguments = NSAppleEventDescriptor.list()
        for (index, value) in request.arguments.enumerated() {
            arguments.insert(.init(string: value), at: index + 1)
        }
        event.setParam(arguments, forKeyword: AEKeyword(keyDirectObject))
        let result = script.executeAppleEvent(event, error: &error)
        if let error {
            return .init(failedStage: .execute, errorCode: error[NSAppleScript.errorNumber] as? Int)
        }
        guard result.descriptorType == typeAEList, result.numberOfItems <= 1_000 else {
            return .init(failedStage: .output)
        }
        let values = (0..<result.numberOfItems).compactMap { result.atIndex($0 + 1)?.stringValue }
        guard values.count == result.numberOfItems else { return .init(failedStage: .output) }
        return .init(values: values)
    }

    private static func accepts(_ request: AutomationRequest) -> Bool {
        switch (request.target, request.operation) {
        case (_, "readiness"):
            request.arguments.isEmpty
        case (.notes, "listaccounts"), (.things, "listcontainers"), (.things, "listtags"):
            request.arguments.isEmpty
        case (.notes, "listfolders"), (.notes, "getnote"), (.things, "getitem"):
            request.arguments.count == 2
        case (.notes, "createnote"), (.things, "createproject"):
            request.arguments.count == 3
        case (.notes, "searchnotes"), (.things, "createtask"):
            request.arguments.count == 4
        case (.things, "searchitems"):
            request.arguments.count == 5
        #if INTEGRATION_FIXTURES
        case (_, "writetest"):
            request.arguments.count == 1 && request.arguments[0].hasPrefix("Vorkurs Integration Tests ")
        case (.things, "resumetest"), (.notes, "richfixture"), (.notes, "captureverify"):
            request.arguments.count == 2
        case (_, "capturefixture"):
            request.arguments.count == 1
        case (.notes, "richsnapshot"), (.notes, "shownativefixture"), (.things, "repeatsnapshot"), (.notes, "pdfsameinstant"):
            request.arguments.count == 2
        case (.notes, "pdfsnapshot"), (.notes, "pdfburstsnapshot"):
            request.arguments.count == 3
        #endif
        default:
            false
        }
    }
}
