# 0005. Finishes in their own file; packs are rounded after aggregation

- Status: Accepted (Phase 8)
- Date: 2026-12-30

## Context

Phase 8 lets the user choose finishes (paint, wallpaper, tile, plank flooring, skirting) for the rooms of a saved
scan, shows them in the 3D view and turns them into a material estimate with optional prices. Three questions had to
be settled before the work could be split:

1. Where the choices are stored. A room scan already has `floorplan.json` (schema version checked by
   `FloorPlanCodec`), layouts in `layouts/` and a hidden layout draft. Rooms scanned before Phase 8 must open
   unchanged, and an older app version must still open a scan that a newer version has edited.
2. How quantities become packs. A paint need of 2.3 L in one room and 1.9 L in another can be bought as 2.5 L + 2.5 L
   (rounded per room) or as one 5 L can (rounded after adding up). The first inflates every shopping list.
3. How the 3D view shows a finish. `Scene3DAppearance` exists, but changing it rebuilds every plan element, which is
   too slow for picking a colour and loses the user's camera position on slow devices.

Formulas, defaults and their confidence are in `docs/research/renovation-materials-research.md`.

## Decision

1. **A separate file.** Finishes are stored as `finishes.json` in the scan folder (`RoomScanLayout.finishesFileName`,
   `FinishesDocument`, `FinishesCodec`, `FinishesStoring`). `floorplan.json` and its schema version are not touched.
   The document refers to the plan only by room id and wall id plus side (`WallFaceRef`); ids that match nothing are
   kept in the file and ignored by the estimate and the scene, so re-processing a scan cannot make the file
   unreadable.
2. **Strict on load, never overwritten silently.** The file has its own `schemaVersion`, a size limit and count
   limits; every number is checked to be finite and inside its range, and a file that fails is rejected as a whole.
   A save refuses to replace a file this app version cannot read (damaged or newer). Only a reset the user confirmed
   may replace it, and the old file is first moved to `finishes.unreadable.json`. Writes are atomic and never create
   the scan folder.
3. **Metric values, display units at the edges.** The document stores metres, square metres, litres and kilograms.
   The app has no imperial unit; lengths follow the existing `LengthUnit` setting (cm or mm) where they are edited.
4. **Aggregate, then round.** Per-room rows show the unrounded need (net quantity and waste separately). The
   shopping list adds up the needs of identical products across rooms (`FinishProductKey`: kind, name, colour, price
   and the numbers that define a pack) and only then rounds up to whole packs. Wallpaper is added up as strips, not
   metres: a roll is cut into whole strips, so rolls are counted by packing the strips of all rooms. The output states
   the rule (`FinishEstimateText.aggregationNote`).
5. **Two kinds of money figures.** Room subtotals price the unrounded need; the totals price the shopping list (whole
   packs), so they are what the user pays and can be higher than the sum of the room subtotals. Money is `Decimal`,
   totals are kept per currency and never converted, and a missing price is counted as missing (the total is marked
   incomplete), never as zero.
6. **What a unit price means.** Paint is priced per litre (one purchase can mix can sizes); wallpaper per roll, tile
   per box, plank flooring per pack, skirting per board, grout per kilogram.
7. **Finishes are scene data of their own.** `Scene3DFinishes` (looks by wall face, floor and ceiling) is passed
   next to `Scene3DAppearance`. The scene applies a change by swapping cached materials on existing nodes; geometry,
   camera, wall fading and lighting stay as they are. Patterns are drawn procedurally (no texture files, no
   third-party assets) and reduced to plain colours in Fast mode.
8. **Estimates are labelled.** Constants the research marks as low confidence or unverified (wallpaper offset match,
   grout density, can sizes, skirting waste, the small-opening threshold, the assumed wall height for rooms without
   walls) are editable and called estimates in code comments and in the UI. Every screen and export carries the
   "approximate, check on site" note.
9. **Finishes stay on the device.** They are not part of any request to the AI provider.

## Alternatives considered

- **Finishes inside `floorplan.json`.** One file, but it needs a schema bump (older app versions would refuse the
  whole plan), mixes derived scan data with user choices, and makes every colour change rewrite the plan.
- **Finishes inside a layout file.** Layouts are alternatives for furniture; a wall colour does not change with the
  furniture arrangement, and a room without layouts could have no finishes.
- **Rounding per room.** Simpler rows ("2 cans for the kitchen"), but systematically over-buys, and the per-room
  numbers would not add up to anything a shop sells either.
- **Skipping invalid entries on load instead of rejecting the file.** Keeps more of a damaged file, but the next
  autosave would then silently drop what was skipped. Rejecting keeps the file intact until the user decides.
- **Finishes as part of `Scene3DAppearance`.** No new type, but every edit would rebuild the scene.

## Consequences

- Rooms from before Phase 8 have no `finishes.json` and open as before; the file appears with the first edit.
- Deleting a scan deletes its finishes with the folder; nothing else has to know about the file. The file is listed
  in the scan's file list after the first save.
- The room rows and the shopping list answer different questions and can differ; the note explains why. Tests must
  cover both paths with hand-computed values.
- Renaming or re-pricing a product in one room makes it a different product in the shopping list. That is intended:
  the list groups what can be bought as one item.
- A dangling wall or room id costs nothing but file size; the limits bound it.
- The plan's wall ids must stay stable for finishes to keep pointing at the same walls. Features that edit walls
  (out of scope here) will have to migrate or drop affected entries.
- Imperial display is not available until the app gets an imperial unit setting; values are stored in metric so
  adding one later does not need a migration.
