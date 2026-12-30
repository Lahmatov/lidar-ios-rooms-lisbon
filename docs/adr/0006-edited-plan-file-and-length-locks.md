# 0006. The edited plan in its own file; a lock is a check, not a constraint

- Status: Accepted (Phase 9)
- Date: 2026-12-30

## Context

Phase 9 lets the user correct a scanned plan (type a measured wall length and lock it) and replan the flat (move, add
and delete walls, doors, windows and openings). The layouts, the 3D view, the finishes and the estimate must follow.
Five questions had to be settled before the work could be split:

1. Where the edited plan is stored. A room scan has `floorplan.json` (the scan, schema version checked by
   `FloorPlanCodec`), `finishes.json`, layouts and a layout draft. The scan must survive every edit, rooms from
   before Phase 9 must open unchanged, and a damaged file must not block the room.
2. Who decides which plan is current. The 2D plan, the 3D view, the layout validator, the assistant, the finishes,
   the estimate and the exports all take a `FloorPlan`. If two of them picked differently, the estimate could be
   made from another plan than the one on screen.
3. What a locked length means. Users of other plan editors complain that locked walls move when something else is
   edited (`docs/research/renovation-materials-research.md`, section 2). A general constraint solver is out of scope.
4. How an edit keeps finishes and layouts attached. They refer to rooms and walls by id (ADR 0005).
5. What counts as building work for the before/after view and the list of wall works.

## Decision

1. **A separate file with the whole edited plan.** The edited plan is stored as `plan-edit.json` in the scan folder
   (`RoomScanLayout.planEditFileName`, `PlanEditDocument`, `PlanEditCodec`, `PlanEditStoring`). It holds a complete
   `FloorPlan`, the locked lengths and a fingerprint of the scan the edits were made on. `floorplan.json` is never
   written by the editor. "Reset to scan" deletes the file after the user confirmed it. A state equal to the scan
   without locks is not stored at all.
2. **One resolver.** `CurrentPlanResolver.resolve(scanned:edit:)` is the only code that chooses: the edited plan
   when a usable `plan-edit.json` exists, else the scan. `RoomDetailViewModel` reads the two files itself (so each
   read has its own performance span), calls the resolver, holds the result (`CurrentFloorPlan`) and hands
   `current.plan` to everything else. `CurrentFloorPlanLoader` is the same read-then-resolve sequence for callers
   that need no spans; it decides nothing itself. No other code reads `plan-edit.json` to decide what to show.
3. **Strict on load, never overwritten silently, never blocking.** The file has its own `schemaVersion`, the size
   and count limits of the plan codec and range checks for the locks. A file that fails is rejected as a whole:
   the room opens with the scan and a notice (`PlanEditNotice`), and editing stays off, so no autosave can replace
   the file. Only after the user confirmed it is the file moved to `plan-edit.unreadable.json` and editing starts
   again from the scan. A file from a newer app version is treated the same way and is left alone.
4. **Re-processing and schema changes.** The fingerprint (`PlanFingerprint`, FNV-1a over ids and numbers, not over
   JSON text) tells whether `floorplan.json` is still the scan the edits were made on. When it is not (the scan was
   processed again), the edited plan stays current, because the user's work is never dropped by a background step,
   and the room says so; "Reset to scan" switches to the new scan. The embedded plan keeps the `FloorPlan` schema
   version it was written with: a later `FloorPlan` version must still read version 1 plans (as `FloorPlanCodec`
   already promises), so an old edit file stays readable; an embedded plan newer than the app counts as a file
   from a newer version.
5. **A pure engine with one gate.** Every edit is a value (`PlanEditOperation`) applied by `PlanEditEngine` to a
   `PlanEditState` (plan and locks). It returns a new state or a typed `PlanEditFailure` with a message. Wall edits
   are worked out by `PlanWallEditor`, door, window and opening edits by `PlanFeatureEditor`; the engine then runs
   `PlanEditInvariants` on every result: finite numbers near the plan, no wall shorter than 5 cm, every changed room
   outline a simple polygon with area, every door, window and opening inside its wall and not overlapping an
   edited one, the locks, and no new `FloorPlanValidator` issue. Problems a scan already had do not block editing.
6. **Ids are stable; new ids come from the caller.** An edit never changes the id of a wall, room, door, window or
   opening. A split room keeps its id for the larger part, and the new part gets an id passed in with the
   operation; a merge keeps the id of the larger room. The engine therefore has no source of randomness, and undo,
   redo and tests are repeatable.
7. **A lock is a check, not a constraint.** A locked length is stored as wall id plus the typed length. An operation
   is worked out as if there were no locks; it is refused, with a message that names the wall, when afterwards a
   locked wall is gone or its length differs from the locked length by more than 0.5 mm. Only operations that name
   the wall on purpose (`setLength`, `setLock`, `deleteWall`) may change its length or its lock. Nothing is solved
   or redistributed: the user unlocks the wall or edits something else.
8. **Walls move by a fixed, simple rule.** A typed length moves one end along the wall's own line; the user chooses
   which. Walls joined at the moving end are carried along without turning, and the walls at their far ends stretch,
   so a right-angled room stays right-angled. Dragging a wall moves it along its normal and stretches its
   neighbours. The two copies of a partition that was scanned from both sides move, resize and are deleted
   together, and a door stored on one copy keeps cutting both.
9. **Finishes follow by id; migrations only add.** The engine reports room splits and merges
   (`PlanEditFinishChange`). A split copies the room's finishes to the new room; a merge fills the surfaces the kept
   room has no finish for from the removed room. Entries are never deleted, so undo brings a room back with its
   finishes, and dangling entries are ignored as before (ADR 0005). Furniture is never moved by a plan edit; the
   layout validator runs on the new plan and the editor shows how many items no longer fit.
10. **The same id is the same wall.** For the before/after view, the PDF plan sheet and the wall works
    (`PlanChangeSet`), a scanned wall that is gone is demolished, a wall the scan does not have is new, and a wall
    in both plans that was moved or resized was corrected. Corrections are not building work. To plan moving a wall,
    the user deletes it and adds a new one. The wall works list quantities only (metres and square metres), no
    prices, and every place that shows them carries the note about load-bearing walls and permits.
11. **The edited plan stays on the device unless the assistant is used.** The assistant sends the current plan, as
    it sent the scan before, under the existing consent (ADR 0004). The scanned plan, the locks and the change list
    are not sent.

## Alternatives considered

- **Editing `floorplan.json` in place.** One file and no resolver, but the scan would be gone after the first edit,
  "Reset to scan" would need a hidden copy anyway, and a bug in the editor could destroy the only plan.
- **Storing a list of operations instead of a plan.** Small files and a free history, but every load would replay
  the list through the engine, any change of an engine rule would change old plans, and re-processing the scan would
  make the list point at walls that no longer exist.
- **A new schema version of `floorplan.json` with both plans.** Older app versions would refuse the whole room.
- **Dropping the edit when the scan is processed again.** Simple, but it destroys the user's work without asking.
- **A constraint solver for locks.** Could keep a locked wall's length by moving something else, but which wall
  moves instead is exactly what users report as "walls move by themselves". A refusal is predictable.
- **Counting a moved wall as demolished and rebuilt.** Closer to building reality for a relocated partition, but
  every corrected measurement would then show up as building work. A distance threshold would be arbitrary.
- **Skipping invalid entries of a damaged edit file.** The next autosave would silently drop what was skipped
  (the same reasoning as for finishes in ADR 0005).

## Consequences

- Rooms from before Phase 9 have no `plan-edit.json` and open as before; the file appears with the first edit and
  is listed in the scan's file list. Deleting a scan deletes it with the folder.
- Every consumer of the plan keeps taking a `FloorPlan` and needs no change to follow an edit; only
  `RoomDetailViewModel` knows about the two files.
- A refused edit is common and must be cheap and well worded: the UI shows the failure's message as it is.
- Some edits are refused that a solver could do (a locked wall between two moving corners). The message says which
  wall to unlock.
- The invariants run on every drag tick; they are linear in the plan for typical edits and must stay so.
- A wall the user wants to relocate has to be deleted and added again to show up as wall works; the editor says so
  next to the list.
- After a split or merge that is undone, the finishes file can hold entries for rooms that do not exist. They cost
  only file size and are bounded by the finishes limits.
- When the scan was processed again, the user sees the old edited plan with a notice until they reset. There is no
  automatic re-application of edits to a new scan.
