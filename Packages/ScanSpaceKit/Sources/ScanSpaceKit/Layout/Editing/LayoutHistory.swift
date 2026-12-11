import Foundation

/// Undo and redo as stacks of immutable snapshots (ADR 0002, decision 4).
///
/// A snapshot is a whole value (for the editor a `FurnitureLayout`, a few kilobytes), so
/// there are no inverse operations that could get out of sync. Rules:
/// - `record(_:)` pushes the state *before* a finished edit, drops the oldest step beyond
///   `limit` and clears redo (a new edit starts a new branch);
/// - `undo(current:)` returns the last recorded state and keeps `current` for redo;
/// - `redo(current:)` is the mirror image.
public struct LayoutHistory<Snapshot: Sendable>: Sendable {
    /// Most undo steps kept; 0 keeps none.
    public let limit: Int
    /// Oldest first; the last element is restored by the next `undo`.
    public private(set) var undoStack: [Snapshot] = []
    /// Oldest first; the last element is restored by the next `redo`.
    public private(set) var redoStack: [Snapshot] = []

    public init(limit: Int) {
        self.limit = Swift.max(0, limit)
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Records the state before a finished edit and clears redo.
    public mutating func record(_ before: Snapshot) {
        redoStack.removeAll()
        guard limit > 0 else { return }
        undoStack.append(before)
        let overflow = undoStack.count - limit
        if overflow > 0 { undoStack.removeFirst(overflow) }
    }

    /// The state before the last recorded edit; `current` becomes the next redo.
    /// `nil` (and nothing changes) when there is nothing to undo.
    public mutating func undo(current: Snapshot) -> Snapshot? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        return previous
    }

    /// The state the last `undo` replaced; `current` becomes the next undo step.
    /// `nil` (and nothing changes) when there is nothing to redo.
    public mutating func redo(current: Snapshot) -> Snapshot? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        let overflow = undoStack.count - limit
        if overflow > 0 { undoStack.removeFirst(overflow) }
        return next
    }

    /// Forgets every step (another layout was opened).
    public mutating func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
    }
}

extension LayoutHistory: Equatable where Snapshot: Equatable {}
