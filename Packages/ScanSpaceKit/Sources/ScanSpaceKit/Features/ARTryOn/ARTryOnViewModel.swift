import Foundation
import Observation
import simd

/// Drives the AR furniture try-on (Phase 10, docs/adr/0008): one item placed on the floor
/// at real size, or the whole open layout laid over the room after the user marked two
/// corners.
///
/// Flow: `start()` → camera permission → `.findingFloor` → `.ready`. The session handles
/// drags and turns itself and reports only their end; every gesture has a method here
/// that a button calls (`placeAtScreenCenter`, `markAtScreenCenter`, `nudgeSelected`, …).
///
/// Rules:
/// - Nothing is ever scaled: an item always has its catalog size.
/// - The layout is never written here. `movedPlacementPoses()` hands the moved items to
///   the screen, which applies them only when the user asks for it.
/// - A photo is held in memory (`pendingPhoto`) and nowhere else.
///
/// Permission, events, options and the photo are in `+Session.swift`, corners and the
/// alignment in `+Alignment.swift`, modes, items and moving in `+Items.swift`; every text
/// of the screen is in `ARTryOnTexts`.
@MainActor
@Observable
public final class ARTryOnViewModel {
    // MARK: Types

    public enum Phase: Equatable, Sendable {
        /// Asking for the camera, before the session starts.
        case checking
        /// No session: the Simulator or a device without world tracking.
        case unsupported
        case cameraDenied
        /// The camera runs, no floor found yet.
        case findingFloor
        case ready
        /// The camera stopped for a moment; everything placed is kept.
        case interrupted
        /// The session stopped for good (user-facing message).
        case failed(String)
    }

    /// Where "Whole layout" is in laying the plan over the room.
    public enum AlignmentStep: Equatable, Sendable {
        case notStarted
        case markFirst
        /// The second corner, or a point along the wall (`usesWallDirection`).
        case markSecond
        /// What the marks gave. Later fine adjustments change `alignment`, not this.
        case aligned(PlanAlignmentSolution)
        case failed(PlanAlignmentFailure)
    }

    /// Which of the two corners a choice on the small plan sets.
    public enum CornerSlot: Int, CaseIterable, Identifiable, Sendable {
        case first = 1
        case second = 2

        public var id: Int { rawValue }
    }

    /// A short message about the last action ("No floor in the middle of the screen.").
    /// The id makes the same message, given twice, two different values, so it is
    /// announced again.
    public struct Notice: Equatable, Sendable {
        public var id: Int
        public var text: String

        public init(id: Int, text: String) {
            self.id = id
            self.text = text
        }
    }

    /// The wall the second mark goes along, in the plan.
    public struct WallSegment: Equatable, Sendable {
        public var start: PlanPoint
        public var end: PlanPoint

        public init(start: PlanPoint, end: PlanPoint) {
            self.start = start
            self.end = end
        }
    }

    // MARK: Constants

    /// One press of a button that shifts the whole plan, in metres.
    public static let alignmentNudgeStepMeters: Double = 0.02
    /// One press of a button that turns the whole plan, in degrees.
    public static let alignmentTurnStepDegrees: Double = 1
    /// One press of a button that raises or lowers the whole plan, in metres.
    public static let alignmentRaiseStepMeters: Double = 0.01
    /// One press of a button that moves the selected item, in metres.
    public static let itemNudgeStepMeters: Double = 0.05
    /// One press of a button that turns the selected item, in degrees.
    public static let itemTurnStepDegrees: Double = 5

    // MARK: State

    public internal(set) var phase: Phase = .checking
    public internal(set) var tracking: ARTrackingQuality = .limited(.initializing)
    public internal(set) var thermal: ARThermalLevel = .nominal
    /// The user's switch. What really runs is `isOcclusionOn`.
    public internal(set) var wantsOcclusion = true
    /// The session is running (or paused): from the start until close or failure.
    public internal(set) var isRunning = false
    public internal(set) var notice: Notice?

    public internal(set) var mode: ARTryOnMode

    // Place an item
    /// The catalog item chosen last.
    public internal(set) var itemToPlace: FurnitureItem?
    /// The next floor tap puts `itemToPlace` down.
    public internal(set) var isPlacing = false
    public internal(set) var placedItem: ARTryOnItem?

    // Whole layout
    public internal(set) var alignmentStep: AlignmentStep = .notStarted
    /// The alignment in use, fine adjustments included; `nil` until aligned.
    public internal(set) var alignment: PlanAlignment?
    /// The room whose corners are offered; `nil` offers every room's.
    public internal(set) var alignmentRoomID: UUID?
    public internal(set) var corners: [PlanAlignmentCorner]
    public internal(set) var firstCorner: PlanAlignmentCorner?
    public internal(set) var secondCorner: PlanAlignmentCorner?
    /// The second mark is a point along the wall that leaves the first corner.
    public internal(set) var usesWallDirection = false
    /// The layout's items in the room; empty until aligned.
    public internal(set) var layoutItems: [ARTryOnItem] = []
    /// Placements the user moved since the start or the last `didApplyToLayout()`.
    public internal(set) var movedItemIDs: Set<UUID> = []

    public internal(set) var selectedItemID: UUID?

    /// A photo the user just took (JPEG), until it is discarded or the screen closes.
    public internal(set) var pendingPhoto: Data?
    public internal(set) var isTakingPhoto = false

    // MARK: Fixed input

    public let support: ARTryOnSupport
    public let plan: FloorPlan
    /// Rooms with at least one usable corner, in plan order.
    public let alignmentRooms: [FloorPlan.Room]

    @ObservationIgnored let session: (any ARTryOnSessionControlling)?
    @ObservationIgnored let cameraAuthorizer: any CameraAuthorizing
    @ObservationIgnored let solids: [PlacedFurnitureSolid]
    @ObservationIgnored let placementNames: [UUID: String]
    @ObservationIgnored let lockedPlacementIDs: Set<UUID>
    @ObservationIgnored let performance: any PerformanceRecording
    @ObservationIgnored let now: () -> Date

    // MARK: Internal bookkeeping

    /// Where each placement stands in the plan frame: the layout's pose, or where the
    /// user moved it. World poses are always derived from these, so a change of the
    /// alignment keeps a moved item where the user put it in the plan.
    @ObservationIgnored var planPoses: [UUID: FurniturePose3D]
    @ObservationIgnored var firstMark: PlanAlignmentMark?
    @ObservationIgnored var layoutMarkers: [ARTryOnMarker] = []
    /// Consumes `session.events()`.
    @ObservationIgnored var eventsTask: Task<Void, Never>?
    @ObservationIgnored var didRequestStart = false
    @ObservationIgnored var didStop = false
    @ObservationIgnored var isClosed = false
    @ObservationIgnored var isPaused = false
    @ObservationIgnored var hasFoundFloor = false
    /// The options the session runs with.
    @ObservationIgnored var activeOptions: ARTryOnSessionOptions = .full
    /// The interaction the session was given last; `nil` before the first one.
    @ObservationIgnored var sentInteraction: ARTryOnInteraction?
    @ObservationIgnored var noticeCount = 0
    @ObservationIgnored var coachingGate = CaptureAnnouncementGate()
    @ObservationIgnored var lastAnnouncedStep: String?

    /// - Parameters:
    ///   - session: `nil` where AR does not work; the try-on is then `.unsupported`.
    ///   - solids: the open layout's items (`LayoutEditorViewModel.solids`).
    ///   - placementNames: what each placement is called.
    ///   - lockedPlacementIDs: shown, but never moved.
    ///   - now: the clock that spaces the announcements of live hints.
    public init(
        session: (any ARTryOnSessionControlling)?,
        cameraAuthorizer: any CameraAuthorizing,
        plan: FloorPlan,
        solids: [PlacedFurnitureSolid],
        placementNames: [UUID: String],
        lockedPlacementIDs: Set<UUID>,
        performance: any PerformanceRecording = PerformanceMonitor.shared,
        now: @escaping () -> Date = { Date() }
    ) {
        let allCorners = PlanAlignmentCorners.corners(in: plan)
        let roomIDs = Set(allCorners.map(\.id.roomID))
        var poses: [UUID: FurniturePose3D] = [:]
        for solid in solids { poses[solid.id] = FurniturePose3D(solid: solid) }

        self.session = session
        self.support = session?.support ?? .unsupported
        self.cameraAuthorizer = cameraAuthorizer
        self.plan = plan
        self.alignmentRooms = plan.rooms.filter { roomIDs.contains($0.id) }
        self.solids = solids
        self.placementNames = placementNames
        self.lockedPlacementIDs = lockedPlacementIDs
        self.performance = performance
        self.now = now
        self.corners = allCorners
        self.planPoses = poses
        self.mode = solids.isEmpty ? .placeItem : .wholeLayout
    }

    // MARK: Derived state

    /// Auto-lock is off while this is `true`: the user walks around without touching the
    /// screen.
    public var keepsScreenAwake: Bool { isRunning }

    /// The layout has furniture to show.
    public var hasLayoutItems: Bool { !solids.isEmpty }

    /// What the current mode shows in the room.
    public var items: [ARTryOnItem] {
        switch mode {
        case .placeItem: [placedItem].compactMap { $0 }
        case .wholeLayout: layoutItems
        }
    }

    public var selectedItem: ARTryOnItem? {
        guard let id = selectedItemID else { return nil }
        return items.first { $0.id == id }
    }

    /// What a finger on the camera view does right now.
    public var interaction: ARTryOnInteraction {
        guard phase == .ready else { return .none }
        switch mode {
        case .placeItem:
            if isPlacing { return .markFloor }
            return placedItem == nil ? .none : .moveItems
        case .wholeLayout:
            switch alignmentStep {
            case .markFirst, .markSecond: return .markFloor
            case .aligned: return .moveItems
            case .notStarted, .failed: return .none
            }
        }
    }

    /// The reticle in the middle of the screen is where the buttons place and mark.
    public var showsReticle: Bool { interaction == .markFloor }

    /// Advice about the camera and tracking; `nil` when there is nothing to fix.
    public var coachingText: String? {
        switch phase {
        case .findingFloor: tracking.coachingText ?? ARTryOnTexts.findFloor
        case .ready: tracking.coachingText
        case .interrupted: ARTryOnTexts.interrupted
        case .checking, .unsupported, .cameraDenied, .failed: nil
        }
    }

    /// What to do next in the current mode; `nil` unless ready.
    public func stepText(unit: LengthUnit, locale: Locale = .current) -> String? {
        guard phase == .ready else { return nil }
        switch mode {
        case .placeItem:
            return ARTryOnTexts.placeText(itemName: itemToPlace?.name, isPlacing: isPlacing)
        case .wholeLayout:
            guard hasLayoutItems else { return ARTryOnTexts.emptyLayout }
            return ARTryOnTexts.stepText(
                alignmentStep, usesWallDirection: usesWallDirection, unit: unit, locale: locale
            )
        }
    }

    /// VoiceOver's value of the camera view.
    public var cameraAccessibilityValue: String {
        ARTryOnTexts.cameraValue(
            mode: mode, selectedName: selectedItem?.name, movedCount: movedItemCount, itemCount: items.count
        )
    }

    /// What VoiceOver should announce now, or `nil`. Call it when `coachingText` or
    /// `stepText` changed: advice goes first and is spaced in time, a step is said once,
    /// also when advice came and went in between.
    public func nextAnnouncement(unit: LengthUnit, locale: Locale = .current) -> String? {
        if let coaching = coachingText {
            return coachingGate.announcement(for: coaching, at: now())
        }
        // Advice that comes back later is new again.
        _ = coachingGate.announcement(for: nil, at: now())
        guard let step = stepText(unit: unit, locale: locale), step != lastAnnouncedStep else { return nil }
        let isFirst = lastAnnouncedStep == nil
        lastAnnouncedStep = step
        return isFirst ? "\(ARTryOnTexts.floorFound) \(step)" : step
    }

    // MARK: Notices

    func show(_ text: String) {
        noticeCount += 1
        notice = Notice(id: noticeCount, text: text)
    }

    func clearNotice() {
        if notice != nil { notice = nil }
    }
}
