# 0002. Procedural furniture models, a live-pose editor and a layered 3D scene

- Status: Accepted (Phase 6)
- Date: 2026-12-02

## Context

Feedback from the iPhone 17 Pro after Phase 5: the layout screen is slow, furniture is drawn as plain boxes, and
scans need tuning. Reading the code shows why:

- Only items with an attached model have a shape. The 44 IKEA starter items and the 11 generic ones are boxes in
  3D and rectangles in 2D. The original spec forbids scraping IKEA or bulk-downloading its 3D assets.
- Every drag tick replaces `LayoutEditorViewModel.layout`, `resolution` and `priceSummary`. `RoomDetailScreen`
  reads all three, so the whole form, the static floor plan (`PlanLayout.make` plus its `Canvas`) and the 3D
  solids are recomputed up to 120 times a second.
- Catalog models are parsed with `SCNScene(url:)` on the main actor; the 3D scene has default lighting and
  opaque walls that hide the furniture.
- RoomPlan walls are a few degrees and centimetres off, which shows in the plan and trips the validator.

Phase 7 will add wall and floor finishes, replanning (editable walls) and AR try-on, so the 3D scene must not
need a rewrite then.

## Decision

1. **Procedural models as data.** `ParametricModelBuilding` turns a `ParametricModelRequest` (category, name,
   size, colour, front) into a `ParametricModel`: parts with a primitive, a material role and a pose in item
   space. It is pure Swift in `ScanSpaceKit`, deterministic, and every part stays inside the item's box, so
   layout maths and the validator keep using the box. The request is `Hashable` and is the cache key for
   geometry, thumbnails and plan symbols. An attached model (`modelPath`) still wins.
2. **One description, three views.** `App/` builds SceneKit nodes from the parts (physically based materials,
   roughness per role), renders catalog thumbnails from the same nodes, and the 2D plan symbol is the top-view
   projection of the same parts (plus a few plan-only lines), so 2D and 3D cannot disagree and the footprint
   stays exact.
3. **Committed layout versus live pose.** A gesture writes only to `LayoutInteractionState` (the moving item's
   pose, snap guides, wall distances, overlapping items), a separate `@Observable` object read by the moving-item
   overlay and the 3D view. The layout changes once, when the gesture ends; that is also the one save and the
   one undo step. During a drag only item-versus-room, wall and item overlap is checked; the full validator runs
   off the main actor after each finished edit.
4. **Undo as immutable snapshots.** `FurnitureLayout` is a small value type, so undo keeps whole layouts (50
   steps) instead of inverse operations.
5. **A layered 3D scene keyed by plan element ids.** Floors, walls (one parent node per wall id holding its
   pieces), doors, windows, scanned objects and placed furniture are separate layers, updated by diffing ids.
   Appearance comes from a value that maps a surface reference (wall id, room id) to a finish. Phase 7 adds
   finishes by filling that map and editable walls by rebuilding one wall node; nothing else changes.
6. **Clean-up after mapping, never during capture.** `FloorPlanPostProcessing` straightens walls within 3°,
   closes corner gaps under 5 cm and merges collinear segments, moves nothing more than 5 cm, and runs on the
   `FloorPlan` after `FloorPlanMapper`. `room.usdz` and `room.json` keep RoomPlan's raw result.

## Alternatives considered

- **Download or scrape IKEA models.** Forbidden by the spec and legally unclear. Rejected.
- **Bundle a library of hand-made USDZ models.** Looks best, but it is many megabytes, a fixed set of sizes
  (a 150 cm and a 200 cm wardrobe need different door counts) and nothing for custom items. Rejected for now;
  an attached model still takes precedence, so it can be added per item.
- **Build meshes in the package (vertices and triangles).** Renderer-independent too, but far more code to get
  rounded edges and normals right, and no benefit over the renderer's own primitives. Rejected.
- **Keep mutating the layout during a drag and make the views cheaper.** Needs equality checks in every view
  and still re-resolves the catalog and prices per tick. The live pose removes the cause. Rejected.
- **Command-based undo.** Smaller memory, more code and more ways to get out of sync. Layout snapshots are a
  few kilobytes. Rejected.
- **RealityKit for the layout scene.** Better lighting, and needed for AR in Phase 7, but the viewer, the
  thumbnails and the model import are SceneKit today. The parts description is renderer-agnostic, so a
  RealityKit builder can be added for AR without touching the package. Deferred.
- **Snap walls inside `FloorPlanMapper`.** Mixes two jobs and makes the mapper's tests depend on tolerances.
  A separate, switchable step is easier to test and to turn off. Rejected.

## Consequences

- Catalog items look like furniture without any downloaded asset; a new kind is one builder function plus tests.
- Tests that read `layout` in the middle of a drag must read `interaction.livePose` (or
  `displayedPlacement(id:)`) instead.
- `FurniturePlacement` gains `isLocked`, stored only when `true`; older layout files still open and the schema
  version stays 1.
- Procedural models are approximations of a category, not of a product. The item detail screen says so, and an
  attached model replaces them.
- SceneKit stays for another phase. It is soft-deprecated in the iOS 26 SDK; the AR work in Phase 7 is the
  point to add a RealityKit builder.
