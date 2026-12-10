import MailKit

nonisolated final class MailExtension: NSObject, MEExtension {
    private let handler = ArrivalHandler()
    nonisolated func handlerForMessageActions() -> any MEMessageActionHandler { handler }
}
