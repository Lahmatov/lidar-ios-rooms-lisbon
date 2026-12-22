import Foundation

/// Timing constants shared by the Object Capture and RoomPlan guidance.
public enum CaptureGuidanceTiming {
    /// A live hint stays on screen at least this long, so guidance that changes several
    /// times per second (camera feedback, RoomPlan instructions) does not flicker.
    public static let hintHoldSeconds: TimeInterval = 1
    /// Minimum time between two VoiceOver announcements of live hints.
    public static let announcementIntervalSeconds: TimeInterval = 2
}

/// Keeps a live hint on screen for at least `minimumHold` seconds. Pure value type with
/// the time passed in, so it is unit-tested without waiting.
///
/// - The first value is shown at once.
/// - A different candidate (including `nil`, "no hint") replaces the shown value only
///   once that value has been visible for `minimumHold`. Until then the candidate is
///   remembered in `latest`.
/// - `remainingHold(at:)` says how long until `latest` may be shown; the owner proposes
///   `latest` again after that time (see `ObjectCaptureViewModel`).
public struct CaptureHintHold<Value: Equatable & Sendable>: Sendable {
    public let minimumHold: TimeInterval
    /// What the UI shows.
    public private(set) var displayed: Value?
    /// The most recent candidate (what would be shown without the hold).
    public private(set) var latest: Value?
    private var displayedSince: Date?

    public init(minimumHold: TimeInterval = CaptureGuidanceTiming.hintHoldSeconds) {
        self.minimumHold = minimumHold.isFinite ? Swift.max(0, minimumHold) : CaptureGuidanceTiming.hintHoldSeconds
    }

    /// Offers `candidate` at `now` and returns the value to show.
    @discardableResult
    public mutating func propose(_ candidate: Value?, at now: Date) -> Value? {
        latest = candidate
        guard candidate != displayed else { return displayed }
        if let displayedSince {
            let shownFor = now.timeIntervalSince(displayedSince)
            // A clock that went backwards (`shownFor < 0`) counts as "not long enough".
            if shownFor < minimumHold {
                return displayed
            }
        }
        displayed = candidate
        displayedSince = now
        return displayed
    }

    /// Seconds until `latest` may replace `displayed`; `nil` when nothing is waiting.
    public func remainingHold(at now: Date) -> TimeInterval? {
        guard latest != displayed else { return nil }
        guard let displayedSince else { return 0 }
        let shownFor = now.timeIntervalSince(displayedSince)
        guard shownFor >= 0 else { return minimumHold }
        return Swift.max(0, minimumHold - shownFor)
    }

    /// Forgets everything; the next proposal is shown at once.
    public mutating func reset() {
        displayed = nil
        latest = nil
        displayedSince = nil
    }
}

/// Lets an action through at most once per `minimumInterval`. Pure value type with the
/// time passed in.
public struct CaptureThrottle: Sendable {
    public let minimumInterval: TimeInterval
    private var lastAllowed: Date?

    public init(minimumInterval: TimeInterval) {
        self.minimumInterval = minimumInterval.isFinite ? Swift.max(0, minimumInterval) : 0
    }

    /// `true` (and remembers `now`) when at least `minimumInterval` has passed since the
    /// last allowed call. A clock that went backwards starts over.
    public mutating func allows(at now: Date) -> Bool {
        if let lastAllowed {
            let elapsed = now.timeIntervalSince(lastAllowed)
            if elapsed >= 0, elapsed < minimumInterval {
                return false
            }
        }
        lastAllowed = now
        return true
    }
}

/// Decides which live hint changes VoiceOver announces: each new message once, and no
/// more than one announcement per `CaptureGuidanceTiming.announcementIntervalSeconds`.
/// A message that comes back after the hint was cleared is announced again.
public struct CaptureAnnouncementGate: Sendable {
    private var throttle: CaptureThrottle
    private var lastAnnounced: String?

    public init(minimumInterval: TimeInterval = CaptureGuidanceTiming.announcementIntervalSeconds) {
        throttle = CaptureThrottle(minimumInterval: minimumInterval)
    }

    /// The text to announce for the hint now on screen, or `nil` to stay quiet.
    public mutating func announcement(for message: String?, at now: Date) -> String? {
        guard let message, !message.isEmpty else {
            lastAnnounced = nil
            return nil
        }
        guard message != lastAnnounced, throttle.allows(at: now) else { return nil }
        lastAnnounced = message
        return message
    }
}
