import UIKit

/// Asks iOS to let the app finish a save when the user leaves it or locks the phone.
/// `begin` and `end` may be called repeatedly; one background task is held at a time.
@MainActor
final class BackgroundTimeHolder {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    func begin(_ name: String) {
        guard identifier == .invalid else { return }
        // The handler keeps `self` alive on purpose: iOS kills an app that does not end an
        // expired background task, also after the screen that started it is gone.
        // UIKit runs the handler on the main thread; the task must end before it returns.
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) {
            MainActor.assumeIsolated { self.end() }
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        let ended = identifier
        identifier = .invalid
        UIApplication.shared.endBackgroundTask(ended)
    }
}
