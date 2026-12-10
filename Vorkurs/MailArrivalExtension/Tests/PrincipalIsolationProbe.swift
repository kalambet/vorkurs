import Foundation
import MailKit

/// Reproduce Mail's Objective-C construction and factory invocation off the main queue.
@main
struct PrincipalIsolationProbe {
    static func main() {
        let completed = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            precondition(!Thread.isMainThread)
            let principalType: NSObject.Type = MailExtension.self
            let principal = principalType.init()
            let selector = NSSelectorFromString("handlerForMessageActions")
            precondition(principal.responds(to: selector))
            guard let result = principal.perform(selector)?.takeUnretainedValue(),
                  result is any MEMessageActionHandler else { fatalError("No message action handler") }
            print("Background Objective-C initialization and handler factory passed")
            completed.signal()
        }
        precondition(completed.wait(timeout: .now() + 10) == .success)
    }
}
