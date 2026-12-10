import Foundation

struct MailAutomationPolicy: Sendable {
    var maximumConcurrentOperations = 2
    var recoveryRest: TimeInterval = 60
    var admissionTimeout: TimeInterval = 120
    var maximumPending = 4
    var metadataMaximum = 5
    var reconciliationInterval: TimeInterval = 1_800
    var cycleInterval: TimeInterval = 2
}
