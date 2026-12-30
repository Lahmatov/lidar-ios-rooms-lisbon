# 0008. AR try-on: manual two-point alignment, one pose mapping for 3D and AR, no saved world map

- Status: Accepted (Phase 10)
- Date: 2026-12-30

## Context

Phase 10 replaces the "Preview in AR (coming later)" row with a real try-on: one item placed on the floor at true
size, or the whole open layout laid over the real room. The plan lives in its own frame (`FloorPlan`: metres, +Y up,
floor at 0). An ARKit session has another: gravity aligned, but with its origin and heading wherever the phone was
when the session started. Facts read from Apple's documentation, with their limits, are in
`docs/research/renovation-materials-research.md`, section 5. Questions to settle:

1. How the plan is aligned with the room, for every scan that exists today.
2. Whether to save an `ARWorldMap` at scan time for automatic alignment.
3. How the furniture is drawn so that the AR view and the existing 3D view agree.
4. Which code may touch ARKit and RealityKit.
5. What may happen to camera images.

## Decision

1. **Manual alignment from two marks, solved by a pure function.** The user marks two floor corners in the room
   that the app highlights on a small plan (suggested: the two ends of the longest wall of the room,
   `PlanAlignmentCorners.suggestedPair`), or one corner and a second point along a wall that leaves it.
   `PlanAlignmentSolver` returns a `PlanAlignment`: a turn about the vertical axis, a shift on the floor and the
   floor's height. There is no scale: real size is the point. With two corners the turn follows the line between the
   marks and the shift puts the middle of the plan corners on the middle of the marks, so an error in length is
   split between both ends; with a corner and a direction the corner is pinned.
2. **The mismatch is shown, with a named limit.** With two corners the solver returns the plan distance and the
   measured distance. Above `PlanAlignmentSolver.mismatchWarningMeters` (10 cm), or when the two marks differ in
   height by more than `heightWarningMeters`, the screen warns and offers to mark again. Corners closer than
   `minimumBaselineMeters` (0.5 m), in the plan or in the room, and non-finite values are refused with a sentence.
   Every distance on the screen is worded as approximate.
3. **Fine adjustment without gestures.** After the solve, buttons nudge the whole layout (`PlanAlignment.nudged`,
   relative to where the camera looks) and turn it about the phone's position (`turned(byRadians:aroundWorld:)`).
   The same goes for single items (`FurniturePose3D.moved`, `turned`), so every drag and two-finger turn has a
   button alternative.
4. **No saved world map in this phase.** Saving an `ARWorldMap` during the RoomPlan capture was considered and left
   out: RoomPlan owns the session's delegate in the existing capture flow, relocalisation is documented as
   unreliable once furniture or light changes (which is exactly when a try-on is used), existing scans would not
   have one, and a failed relocalisation would need the manual path anyway. Manual alignment is therefore the only
   path; a world map can later be added as a shortcut that falls back to it, without changing `PlanAlignment`.
5. **One mapping from a placement to a pose.** `FurniturePose3D` (package, tested) turns a `PlacedFurnitureSolid`
   or a live gesture pose into a position and a yaw, and `inWorld(_:)` carries it through the alignment. The
   SceneKit 3D view takes its node transform from it (`FloorPlanSceneBuilder.applyPose`), and the AR view takes its
   entity transform from the same value, so the two cannot drift apart. Models follow the catalog's rule in both:
   an attached model fitted to the item's size, else the procedural model, else a box; metres, +Y up, standing on
   the floor.
6. **ARKit and RealityKit stay in `App/Platform/AR`, behind `ARTryOnSessionControlling`.** The protocol speaks only
   in package values (`ARTryOnItem`, `FurniturePose3D`, `ARFloorHit`, `ARTrackingQuality`, events). The session
   handles drags and turns itself and reports only the end of a gesture, like the layout editor's live pose
   (ADR 0002). The view model that drives the screen is tested with a fake session. In the Simulator and on devices
   without world tracking the session is not created and the screen shows a clear "not available" state.
7. **Session rules.** `ARWorldTrackingConfiguration` with gravity alignment and horizontal plane detection; scene
   reconstruction and occlusion only where the device supports them, behind a switch, and both are dropped from
   thermal state "serious" on (`ARTryOnSessionOptions.effective`). The screen is a full-screen cover, as the RoomPlan
   and Object Capture flows are, so the three can never run together; the session pauses when the app is not active
   and stops for good when the cover closes; the screen stays awake while it runs. Camera permission uses the
   existing `CameraAuthorizing` gate.
8. **Moved items are written back only on request.** In "Whole layout" mode an item the user moved in AR stays moved
   on screen. "Apply to layout" converts the poses back through the alignment and calls
   `LayoutEditorViewModel.applyMovedPlacements`, which is one ordinary finished edit: one undo step, one save, one
   validation. Leaving the screen without applying changes nothing.
9. **Camera images stay in the session.** No frame is stored, logged or sent anywhere, and nothing from the try-on
   goes to the AI. A photo of the view is made only when the user taps the photo button, is held in memory, and
   leaves the app only through the share sheet. The sheet offers "Save Image", which needs the add-only
   `NSPhotoLibraryAddUsageDescription` key (without it iOS ends the app); the app never reads the photo library.

## Alternatives considered

- **AR Quick Look.** No code for tracking, but one model at a time, the user can scale it unless disabled, no
  layout, no alignment and no control over occlusion.
- **An `ARWorldMap` saved with each scan.** See decision 4.
- **Aligning by detecting walls or matching the scene mesh to the plan.** Automatic, but a research project of its
  own, and wrong silently in rooms with several similar corners.
- **One mark plus the compass.** The heading indoors is off by tens of degrees near steel and appliances.
- **Solving scale as well (a similarity transform).** Would hide a scan or marking error by resizing furniture.
- **Reusing the SceneKit scene with `ARSCNView`.** Shares node code with the 3D view, but has no scene-mesh
  occlusion of the kind RealityKit offers and is the older path.
- **Reporting every gesture tick to the view model.** Simple to reason about, but puts main-actor observation work
  on the camera's frame path.

## Consequences

- Alignment quality depends on how well the user hits the two corners; the screen shows the mismatch, lets the user
  mark again and offers nudges. Corners hidden behind furniture make this harder; any two outline corners at least
  half a metre apart can be chosen.
- Marking the corners in the wrong order turns the layout by half a turn; the numbered marks on the small plan and
  on the floor are the guard, and "Mark again" the fix.
- Each try-on starts with an alignment; nothing is remembered between sessions.
- RealityKit gets its own small builders for the procedural models and the fitted USDZ models next to the SceneKit
  ones; the shared part is the package data (`ParametricModel`, `ParametricMergedMesh`, `FurniturePose3D`).
- Device-only behaviour (tracking, occlusion, thermal reduction, relocalising after an interruption) cannot be
  tested in CI; the README has a device checklist.
