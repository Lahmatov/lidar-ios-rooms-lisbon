import Foundation

/// How well the current scan pass is covered, judged by its photo count.
public enum ObjectCaptureCoverage: Equatable, Sendable {
    /// Fewer photos than `ObjectCaptureGuidance.recommendedImagesPerPass`.
    case building
    /// Inside the recommended range.
    case good
    /// More than the recommended range.
    case plenty
}

/// The one hint the Object Capture overlay shows in its hint slot.
public enum ObjectCaptureHint: Equatable, Sendable {
    /// The camera lost track of its position.
    case trackingLost
    /// A hint from the session (light, speed, distance, framing, over-capturing).
    case feedback(ObjectCaptureFeedback)
    /// The session's photo limit is close.
    case nearImageLimit
    /// Advice for the current pass when nothing is wrong.
    case coverage(ObjectCaptureCoverage)

    public var message: String {
        switch self {
        case .trackingLost:
            "Tracking lost. Point the camera back at the object and the surface around it."
        case .feedback(let feedback):
            feedback.message
        case .nearImageLimit:
            "Almost at the photo limit. Finish soon."
        case .coverage(.building):
            "Move a hand-width between shots and keep the whole object in view."
        case .coverage(.good):
            "Good coverage for this pass. Complete the circle."
        case .coverage(.plenty):
            "Plenty of photos for this pass. Complete the circle, then flip or finish."
        }
    }

    /// `true` for problems the user should fix (shown with a warning icon); `false` for
    /// plain coverage advice.
    public var isWarning: Bool {
        switch self {
        case .trackingLost, .feedback, .nearImageLimit: true
        case .coverage: false
        }
    }
}

/// Photo counts of a running Object Capture session.
public struct ObjectCaptureProgress: Equatable, Sendable {
    /// Photos taken in the whole session.
    public var imageCount: Int
    /// The session's limit, when it reports one.
    public var maximumImageCount: Int?
    /// Photos taken since the current pass started.
    public var imagesThisPass: Int
    /// 1-based number of the current pass.
    public var scanPass: Int
    public var maxScanPasses: Int

    public init(imageCount: Int, maximumImageCount: Int?, imagesThisPass: Int, scanPass: Int, maxScanPasses: Int) {
        self.imageCount = Swift.max(0, imageCount)
        self.maximumImageCount = maximumImageCount.flatMap { $0 > 0 ? $0 : nil }
        self.imagesThisPass = Swift.max(0, imagesThisPass)
        self.scanPass = Swift.max(1, scanPass)
        self.maxScanPasses = Swift.max(1, maxScanPasses)
    }
}

/// Pure guidance policy for Object Capture: which hint to show, the coverage text and
/// whether finishing now is advisable. Never blocks an action; it only advises.
///
/// Numbers follow Apple's Object Capture guidance: 20-30 photos per pass around the
/// object, neighbouring photos overlapping by about 70%.
public enum ObjectCaptureGuidance {
    public static let recommendedImagesPerPass: ClosedRange<Int> = 20...30
    /// Below this many photos the Finish button shows a warning (it still works).
    public static let finishWarningImageCount = 20
    public static let recommendedOverlapPercent = 70
    /// From this share of the session's photo limit on, the hint suggests finishing.
    public static let nearLimitFraction = 0.9

    /// Session feedback in priority order, after "tracking lost": too dark, too fast,
    /// distance, out of view, then over-capturing (coverage advice).
    /// `objectNotFlippable` is not a live hint; the pass prompt shows it.
    public static let feedbackPriority: [ObjectCaptureFeedback] = [
        .environmentTooDark,
        .environmentLowLight,
        .movingTooFast,
        .objectTooClose,
        .objectTooFar,
        .outOfFieldOfView,
        .objectNotDetected,
        .overCapturing,
    ]

    /// The single hint to show, or `nil`.
    ///
    /// - Parameters:
    ///   - isCapturing: coverage advice and the photo-limit hint only apply while photos
    ///     are being taken; problems (tracking, light, speed, …) are shown before too.
    public static func primaryHint(
        progress: ObjectCaptureProgress,
        feedback: Set<ObjectCaptureFeedback>,
        isTrackingNormal: Bool,
        isCapturing: Bool
    ) -> ObjectCaptureHint? {
        if !isTrackingNormal {
            return .trackingLost
        }
        if let first = feedbackPriority.first(where: { feedback.contains($0) }) {
            return .feedback(first)
        }
        guard isCapturing else { return nil }
        if isNearImageLimit(progress) {
            return .nearImageLimit
        }
        return .coverage(coverage(forImagesThisPass: progress.imagesThisPass))
    }

    public static func coverage(forImagesThisPass count: Int) -> ObjectCaptureCoverage {
        if count < recommendedImagesPerPass.lowerBound { return .building }
        if count > recommendedImagesPerPass.upperBound { return .plenty }
        return .good
    }

    public static func isNearImageLimit(_ progress: ObjectCaptureProgress) -> Bool {
        guard let maximum = progress.maximumImageCount else { return false }
        let taken = Double(progress.imageCount)
        let limit = Double(maximum) * nearLimitFraction
        return taken >= limit
    }

    /// e.g. "24 photos, pass 1 of 3. Aim for 20-30 per pass with about 70% overlap between
    /// neighbours: move a hand-width between shots." From pass 2 on the photos of the
    /// current pass are added: "50 photos (26 in this pass), pass 2 of 3. …".
    public static func coverageText(for progress: ObjectCaptureProgress) -> String {
        var count = photos(progress.imageCount)
        if progress.scanPass > 1 {
            count += " (\(progress.imagesThisPass) in this pass)"
        }
        let range = recommendedImagesPerPass
        return "\(count), pass \(progress.scanPass) of \(progress.maxScanPasses). "
            + "Aim for \(range.lowerBound)-\(range.upperBound) per pass with about \(recommendedOverlapPercent)% overlap "
            + "between neighbours: move a hand-width between shots."
    }

    /// "24 photos", or "24 of 200 photos" when the session reports its limit.
    public static func imageCountText(for progress: ObjectCaptureProgress) -> String {
        guard let maximum = progress.maximumImageCount else { return photos(progress.imageCount) }
        return "\(progress.imageCount) of \(maximum) photos"
    }

    /// `false` below `finishWarningImageCount` photos. Finish stays available either way.
    public static func isFinishAdvisable(imageCount: Int) -> Bool {
        imageCount >= finishWarningImageCount
    }

    /// Shown next to Finish when finishing now is not advisable; `nil` otherwise.
    public static func finishWarning(imageCount: Int) -> String? {
        guard !isFinishAdvisable(imageCount: imageCount) else { return nil }
        return "Only \(photos(Swift.max(0, imageCount))) so far. At least \(finishWarningImageCount) usually give a "
            + "usable model, but you can finish now."
    }

    private static func photos(_ count: Int) -> String {
        count == 1 ? "1 photo" : "\(count) photos"
    }
}
