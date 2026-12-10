import Foundation
import Carbon

public enum MailPermission {
    @MainActor public static func status(prompt: Bool) -> Int32 {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.mail")
        return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, prompt)
    }
}
