import Foundation

/// Keeps the Mac from falling asleep while it has to watch a print. The display may still turn off.
@MainActor
final class SleepBlocker {
    private var activity: NSObjectProtocol?

    func set(_ isActive: Bool, reason: String) {
        if isActive, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: reason)
        } else if !isActive, let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }
}
