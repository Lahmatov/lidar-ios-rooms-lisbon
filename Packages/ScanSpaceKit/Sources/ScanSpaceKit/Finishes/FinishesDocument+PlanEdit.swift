import Foundation

// Finishes follow the rooms by id when the plan is edited (docs/adr/0006, decision 9).
// The migration only adds: no entry is ever removed, so undoing a plan edit brings a
// room back with its finishes.

extension FinishesDocument {
    /// A copy that follows room splits and merges, in order. Applying the same changes
    /// again changes nothing. A copy that would exceed `FinishesLimits` is left out.
    public func applying(_ changes: [PlanEditFinishChange]) -> FinishesDocument {
        changes.reduce(self) { document, change in
            let changed = document.applying(change)
            guard changed != document else { return document }
            // Also refuses a document that would no longer fit the file size limit.
            return (try? FinishesCodec.encode(changed)) == nil ? document : changed
        }
    }

    private func applying(_ change: PlanEditFinishChange) -> FinishesDocument {
        switch change {
        case .roomSplit(let roomID, let newRoomID):
            return copyingFinishes(from: roomID, toNewRoom: newRoomID)
        case .roomsMerged(let roomID, let removedRoomID):
            return fillingFinishes(of: roomID, from: removedRoomID)
        }
    }

    /// The new room of a split starts with a copy, unless it already has an entry.
    private func copyingFinishes(from roomID: UUID, toNewRoom newRoomID: UUID) -> FinishesDocument {
        guard var copy = room(id: roomID), room(id: newRoomID) == nil else { return self }
        copy.roomID = newRoomID
        return replacing(copy)
    }

    /// The kept room takes what it has no finish for from the removed room.
    private func fillingFinishes(of roomID: UUID, from removedRoomID: UUID) -> FinishesDocument {
        guard let removed = room(id: removedRoomID) else { return self }
        var kept = finishes(forRoom: roomID)
        kept.wallDefault = kept.wallDefault ?? removed.wallDefault
        kept.floor = kept.floor ?? removed.floor
        kept.ceiling = kept.ceiling ?? removed.ceiling
        kept.skirting = kept.skirting ?? removed.skirting
        var faces = Set(kept.wallOverrides.map(\.face))
        for override in removed.wallOverrides {
            guard kept.wallOverrides.count < FinishesLimits.maxWallOverridesPerRoom else { break }
            if faces.insert(override.face).inserted {
                kept.wallOverrides.append(override)
            }
        }
        return replacing(kept)
    }
}
