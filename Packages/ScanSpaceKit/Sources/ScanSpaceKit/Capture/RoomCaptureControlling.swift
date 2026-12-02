import Foundation

/// What RoomPlan found in one room, for the "room captured" prompt and VoiceOver.
public struct RoomCaptureSummary: Equatable, Sendable {
    public var wallCount: Int
    public var doorCount: Int
    public var windowCount: Int
    public var openingCount: Int
    public var objectCount: Int

    public init(wallCount: Int, doorCount: Int, windowCount: Int, openingCount: Int, objectCount: Int) {
        self.wallCount = wallCount
        self.doorCount = doorCount
        self.windowCount = windowCount
        self.openingCount = openingCount
        self.objectCount = objectCount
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

/// Events emitted by a `RoomCaptureControlling` session.
public enum RoomCaptureEvent: Equatable, Sendable {
    /// RoomPlan finished processing the room that was being scanned; it is now part of
    /// the controller's list of captured rooms.
    case roomCaptured(RoomCaptureSummary)
    /// The room being scanned could not be captured or processed (user-facing message).
    /// Rooms captured earlier are kept. Can arrive while scanning (the session
    /// failed) or after `finishRoom()`.
    case roomFailed(String)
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
/// `startRoom()` → the user walks the room → `finishRoom()` → `.roomCaptured` →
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

    /// Merges all captured rooms into one structure and writes RoomPlan's files into
    /// `folder`: `RoomScanLayout.modelURL` (USDZ, parametric export) and
    /// `RoomScanLayout.capturedDataURL` (JSON). Neither `floorplan.json` nor
    /// `meta.json` is touched. Heavy work runs off the main actor.
    ///
    /// The captured rooms are kept, so a failed export can be tried again.
    ///
    /// - Returns: the merged structure as plain DTOs, for `FloorPlanMapper`.
    /// - Throws: `RoomCaptureError.noRooms` or `.failed`; `CancellationError` when the
    ///   calling task is cancelled. On any error no partial `room.usdz` is left behind.
    func exportStructure(toScanFolder folder: URL) async throws -> CapturedStructureDTO

    /// Stops the session and drops all captured rooms. Nothing is written.
    func cancel()
}
