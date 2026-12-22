import Foundation

/// What RoomPlan found in one room, for the "room captured" prompt and VoiceOver.
public struct RoomCaptureSummary: Equatable, Sendable {
    public var wallCount: Int
    public var doorCount: Int
    public var windowCount: Int
    public var openingCount: Int
    public var objectCount: Int
    /// RoomPlan's (user-facing) error when it ended the room early; the room then holds what
    /// was scanned up to that point. `nil` for a room that ended normally.
    public var earlyEndMessage: String?

    public init(
        wallCount: Int,
        doorCount: Int,
        windowCount: Int,
        openingCount: Int,
        objectCount: Int,
        earlyEndMessage: String? = nil
    ) {
        self.wallCount = wallCount
        self.doorCount = doorCount
        self.windowCount = windowCount
        self.openingCount = openingCount
        self.objectCount = objectCount
        self.earlyEndMessage = earlyEndMessage
    }

    /// e.g. "4 walls, 1 door, 2 windows, 3 objects". Kinds with a count of 0 are left
    /// out, except walls.
    public var text: String {
        var parts = [Self.counted(wallCount, "wall", "walls")]
        if doorCount > 0 { parts.append(Self.counted(doorCount, "door", "doors")) }
        if windowCount > 0 { parts.append(Self.counted(windowCount, "window", "windows")) }
        if openingCount > 0 { parts.append(Self.counted(openingCount, "opening", "openings")) }
        if objectCount > 0 { parts.append(Self.counted(objectCount, "object", "objects")) }
        return parts.joined(separator: ", ")
    }

    private static func counted(_ count: Int, _ singular: String, _ plural: String) -> String {
        "\(count) \(count == 1 ? singular : plural)"
    }
}

/// Platform-neutral mirror of `RoomCaptureSession.Instruction`: RoomPlan's live advice
/// while a room is being scanned.
public enum RoomCaptureInstruction: String, CaseIterable, Sendable {
    /// Nothing to fix.
    case normal
    case moveCloseToWall
    case moveAwayFromWall
    case slowDown
    case turnOnLight
    /// The surfaces in view have too little visual detail to track.
    case lowTexture

    /// What the overlay shows; `nil` for `.normal`.
    public var message: String? {
        switch self {
        case .normal: nil
        case .moveCloseToWall: "Move closer to the wall"
        case .moveAwayFromWall: "Move further from the wall"
        case .slowDown: "Slow down"
        case .turnOnLight: "Turn on more lights"
        case .lowTexture: "Not enough detail here. Point at furniture or wall edges"
        }
    }
}

/// Why scanning paused while a room was in progress.
public enum RoomCaptureInterruptionReason: Equatable, Sendable {
    /// The app went to the background; the camera stopped. The AR session keeps its
    /// world map, so the room can continue once the phone sees a part it already scanned.
    case appInBackground
    /// RoomPlan ended the room with this error while scanning was paused (user-facing
    /// message). Continuing scans the room again in the same AR session.
    /// `RoomCaptureViewModel` sets it when `.roomFailed` arrives during a pause.
    case sessionError(String)
}

/// Events emitted by a `RoomCaptureControlling` session.
public enum RoomCaptureEvent: Equatable, Sendable {
    /// RoomPlan finished processing the room that was being scanned; it is now part of
    /// the controller's list of captured rooms.
    case roomCaptured(RoomCaptureSummary)
    /// The room being scanned could not be captured or processed (user-facing message).
    /// Rooms captured earlier are kept. Can arrive while scanning (the session
    /// failed) or after `finishRoom()`.
    case roomFailed(String)
    /// RoomPlan's live advice changed (`RoomCaptureSessionDelegate.captureSession(_:didProvide:)`).
    case instructionChanged(RoomCaptureInstruction)
    /// What RoomPlan has found so far in the room being scanned (throttled to about two
    /// updates per second by the live controller).
    case liveSummaryChanged(RoomCaptureSummary)
    /// Scanning of the current room paused (e.g. the app went to the background).
    case interrupted(reason: RoomCaptureInterruptionReason)
    /// Scanning of the current room continues after an interruption.
    case resumed
}

extension RoomCaptureEvent {
    /// How a processed room is reported. RoomPlan delivers what it scanned so far together
    /// with an error (room too large, tracking lost, device too hot), so a room with walls is
    /// kept, with the reason attached; only a room without any wall failed.
    public static func roomEnded(with summary: RoomCaptureSummary, errorMessage: String?) -> RoomCaptureEvent {
        guard let errorMessage else { return .roomCaptured(summary) }
        guard summary.wallCount > 0 else { return .roomFailed(errorMessage) }
        var partial = summary
        partial.earlyEndMessage = errorMessage
        return .roomCaptured(partial)
    }
}

public enum RoomCaptureError: Error, Equatable, Sendable, LocalizedError {
    case notSupported
    /// `exportStructure` was called before any room was captured.
    case noRooms
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notSupported: UnsupportedCaptureMessage.body(for: .room)
        case .noRooms: "No room has been scanned yet."
        case .failed(let message): "Room scanning failed: \(message)"
        }
    }
}

/// Abstraction over RoomPlan's capture session, so the room capture flow is testable
/// with a fake. The live implementation lives in `App/Platform` and also owns the
/// `RoomCaptureView` shown on screen.
///
/// Flow for an apartment:
/// `startRoom()` → the user walks the room (`.instructionChanged`, `.liveSummaryChanged`;
/// possibly `.interrupted` → `resumeRoom()`) → `finishRoom()` → `.roomCaptured` →
/// (`startRoom()` → `finishRoom()` → `.roomCaptured`)* → `exportStructure(toScanFolder:)`.
/// All rooms of one controller are scanned in the same AR session, so their
/// coordinates line up and can be merged into one structure.
@MainActor
public protocol RoomCaptureControlling: AnyObject {
    /// A stream of session events. Call once, before the first `startRoom()`; there is
    /// one consumer. The stream finishes after `cancel()`.
    func events() -> AsyncStream<RoomCaptureEvent>

    /// Number of rooms captured so far (rooms that reported `.roomCaptured`).
    var capturedRoomCount: Int { get }

    /// Starts scanning one more room. The first call starts the AR session; later
    /// calls continue it, keeping the rooms captured so far.
    /// - Throws: `RoomCaptureError.notSupported`.
    func startRoom() throws

    /// The user is done with the current room. The session stops scanning and RoomPlan
    /// processes the room; `.roomCaptured` or `.roomFailed` follows.
    func finishRoom()

    /// Continues after `.interrupted`. If RoomPlan is still scanning the room, scanning
    /// simply goes on (ARKit relocalises once the phone sees a part it already scanned).
    /// If RoomPlan ended the room meanwhile, the room is started again on the same AR
    /// session, so it still lines up with the rooms captured before.
    /// - Throws: `RoomCaptureError.notSupported`.
    func resumeRoom() throws

    /// Drops the room captured last, so it can be scanned again. Does nothing without rooms.
    func discardLastRoom()

    /// The rooms captured so far as plain DTOs, not merged (they share one coordinate
    /// system). Used to save each room as soon as it is captured.
    func capturedStructure() -> CapturedStructureDTO

    /// Ends the capture session, merges all captured rooms into one structure and writes
    /// RoomPlan's files into `folder`: `RoomScanLayout.modelURL` (USDZ, parametric export)
    /// and `RoomScanLayout.capturedDataURL` (JSON). Rooms that RoomPlan cannot merge are
    /// written unmerged, one USDZ per room. Neither `floorplan.json` nor `meta.json` is
    /// touched. Heavy work runs off the main actor.
    ///
    /// The captured rooms are kept, so a failed export can be tried again.
    ///
    /// - Returns: the exported rooms as plain DTOs, for `FloorPlanMapper`.
    /// - Throws: `RoomCaptureError.noRooms` or `.failed`; `CancellationError` when the
    ///   calling task is cancelled. On any error no partial `room.usdz` is left behind.
    func exportStructure(toScanFolder folder: URL) async throws -> CapturedStructureDTO

    /// Stops the session and drops all captured rooms. Nothing is written.
    func cancel()
}
