import Foundation

enum AutomationTarget: String, Codable, Sendable {
    case notes, things

    var resourceName: String {
        switch self {
        case .notes: "Notes"
        case .things: "Things"
        }
    }

    var bundleIdentifier: String {
        switch self {
        case .notes: "com.apple.Notes"
        case .things: "com.culturedcode.ThingsMac"
        }
    }
}

struct AutomationRequest: Codable, Sendable {
    let target: AutomationTarget
    let operation: String
    let arguments: [String]
}

struct AutomationReply: Codable, Sendable {
    enum Stage: String, Codable, Sendable {
        case input, permission, compile, execute, output
    }

    var values: [String] = []
    var failedStage: Stage?
    var errorCode: Int?
}
