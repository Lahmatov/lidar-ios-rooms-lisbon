# ScanSpace

A personal iOS app for the LiDAR iPhone: scan **objects** (Object Capture, export for 3D printing) and
**rooms** (RoomPlan, then plan furniture layouts with an AI assistant).

| Phase | Scope | Status |
|---|---|---|
| 1 | Project skeleton, tabs, `ScanStore`, Settings (Keychain API key, model, units) | ✅ |
| 2 | Object Capture → photogrammetry → viewer → STL/OBJ export | ✅ implemented (needs device verification) |
| 3 | RoomPlan capture, multi-room merge, `FloorPlan` domain model, 2D/3D viewers | ✅ implemented (needs device verification) |
| 4 | Furniture catalog (generic / IKEA / scanned / RoomPlan), manual layout | ✅ implemented (needs device verification) |
| 5 | AI layout assistant + geometry validator | ✅ implemented, CI green (needs device verification) |
| 6 | Quality and speed: parametric furniture models, fast layout editor, scanning tuning | ✅ implemented, CI green (needs device verification) |
| 7 | Performance overhaul (self-measuring app, cheap 3D by default, cached thumbnails), Windows 98 style design system, Release scheme | ✅ implemented, CI green (needs device verification) |
| 7.1 | Polish pass for performance and the retro UI | ✅ implemented, CI green (needs device verification) |
| 7.2 | App Store compliance: AI data-sharing consent, privacy policy link, approximate-measurement note, optional-AI wording | ✅ implemented, CI green (needs device verification) |
| 8 | Finishes and material estimate: paint, wallpaper, tile, plank flooring and skirting per room, finishes in the 3D view, quantities and prices, CSV and PDF export | ✅ implemented, CI green (needs device verification) |
| 9 | Plan correction and replanning: edit walls, doors and windows on a scanned plan (typed lengths, locks, moves, add and delete walls, split and merge rooms), stored beside the unchanged scan; 2D, 3D, layouts, finishes and estimate follow the edit; "wall works" in the estimate and the PDF plan sheet | ✅ implemented, CI green (needs device verification) |
| 10 | Backup through Files (one ZIP archive with all scans, layouts, finishes, edited plans, catalog and settings; Save to Files or Share; export of a single scan; checked, resumable import with Merge or Replace all) and AR furniture try-on (place one item, or align the saved plan with the room, move items and Apply to layout; photo of the view) | 🚧 implemented, awaiting CI (no Swift toolchain here; CI is the first build; needs device verification) |

---

## Requirements

- A Mac with **Xcode 16 or newer** (Swift 6, iOS 18 SDK). To run on an iPhone 17 Pro you need the Xcode version that
  supports the iOS version on your phone (Xcode 26 for iOS 26).
- [Homebrew](https://brew.sh) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).
- One third-party package, [GLTFKit2](https://github.com/warrenm/GLTFKit2) (GLB / glTF import, app target only);
  Xcode fetches it on the first build.

## Setup

```bash
brew install xcodegen
git clone <this repo> && cd lidar-ios-rooms-lisbon

# One-time: personal signing settings (gitignored, survive `xcodegen` re-runs)
cp Config/Local.xcconfig.example Config/Local.xcconfig
open -e Config/Local.xcconfig      # set DEVELOPMENT_TEAM and SCANSPACE_BUNDLE_ID_PREFIX

xcodegen                           # generates ScanSpace.xcodeproj from project.yml
open ScanSpace.xcodeproj
```

In Xcode select the **ScanSpace** scheme and your iPhone, then press **Run**.

> `ScanSpace.xcodeproj` is generated and gitignored. Run `xcodegen` again after pulling changes
> or after adding/removing files.

### Signing with a free Apple ID

1. Xcode → Settings → Accounts → **+** → Apple ID. This creates a "Personal Team".
2. Find your Team ID: select the team once in *Target → Signing & Capabilities*, then look at
   *Build Settings → Development Team* (10 characters, e.g. `ABCDE12345`). Put it into `Config/Local.xcconfig` as
   `DEVELOPMENT_TEAM`. If you only set the team in Xcode's UI, it is lost on the next `xcodegen` run.
3. Set `SCANSPACE_BUNDLE_ID_PREFIX` to something unique, e.g. `com.yourname`. With a free account the bundle ID
   must not be registered by anyone else; `com.example.scanspace` will probably fail.
4. On the iPhone: enable **Settings → Privacy & Security → Developer Mode** (needs a restart). After the first install,
   trust your certificate under **Settings → General → VPN & Device Management**.
5. **The app expires after 7 days** with a free account: it won't launch any more. Connect the phone and press Run
   in Xcode again to re-sign. Your data (Documents) is kept as long as you don't delete the app.
6. Free accounts allow at most 3 sideloaded apps per device and 10 App IDs per 7 days.

The app uses no capabilities that need the paid program: no iCloud, push, App Groups or keychain sharing.

## Running the tests

```bash
scripts/test.sh                       # xcodegen + xcodebuild test on "iPhone 17 Pro" (or the first available iPhone sim)
DESTINATION='platform=iOS Simulator,name=iPhone 16 Pro' scripts/test.sh
```

or manually:

```bash
xcodegen
xcodebuild test -project ScanSpace.xcodeproj -scheme ScanSpace \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

The `ScanSpace` scheme runs two test bundles:

- `ScanSpaceKitTests`: domain, persistence and view models. They also run without a simulator, in seconds:
  `swift test --package-path Packages/ScanSpaceKit`.
- `ScanSpaceTests`: tests that need the iOS runtime, e.g. the real Keychain. They are hosted in the app.

Tests use **Swift Testing** (`@Test`, parameterized arguments), run in random order and collect coverage.
CI (`.github/workflows/ci.yml`) runs both on every PR on a macOS runner.

## Architecture

```
project.yml                 XcodeGen spec: app, unit tests, local package, scheme
Config/                     Signing.xcconfig (+ your gitignored Local.xcconfig)
App/                        iOS app target: SwiftUI views + Apple-only framework adapters
  ScanSpaceApp.swift        @main
  AppDependencies.swift     Composition root (live + preview)
  DesignSystem/             Retro design system (Phase 7): theme, bevels, buttons, windows, containers,
                            controls, message boxes, navy navigation bar (Phase 7.1: RetroNavigationBar),
                            pixel icons (Phase 7.1: RetroPixelIconView)
  Platform/                 KeychainSecretStore, DeviceCaptureCapabilities (RealityKit/RoomPlan),
                            LiveObjectCaptureController, LivePhotogrammetryReconstructor,
                            ImageIOThumbnailGenerator
    AR/                     Phase 10: ARKit and RealityKit try-on session and camera view
    Performance/            PerformanceEnvironment (graphics quality), thumbnail pipeline and
                            performance probe (hitch watchdog, frame rate, signposts)
  Features/
    Root/                   RootTabView
    Scans/                  ScanListScreen, NewObjectScanFlow, CaptureAvailabilityView, ScanRow
    ObjectCapture/          ObjectCaptureScreen, ObjectCaptureOverlay
    Reconstruction/         ReconstructionScreen
    ObjectDetail/           ObjectDetailScreen, ModelViewer (SceneKit), ExportSheet
    Settings/               SettingsScreen
    Privacy/                AIConsentWindow, AIConsentDialog (Phase 7.2: consent window and its sheet)
    Backup/                 Phase 10: back up, export a scan, import
    ARTryOn/                Phase 10: AR try-on screen
  Resources/Assets.xcassets
AppTests/                   Hosted tests (Keychain, ImageIO thumbnails)
Packages/ScanSpaceKit/      Foundation-only Swift package: all logic that can be tested without a device
  Sources/ScanSpaceKit/
    Persistence/            ScanKind, ScanMeta, ScanStoring, ScanStore, ScanNameValidator, ObjectScanLayout
    Settings/               SecretStore (+ in-memory), AppSettings, SettingsStore,
                            LayoutEditorPreferences (Phase 7.1: snap settings)
    Layout/                 LayoutDraftStoring (Phase 7.1: hidden draft file, codec, stores)
    Privacy/                AIDataSharingConsent, AIConsentGate, AIDataSharingDisclosure, AppLinks (Phase 7.2, Foundation only)
    Units/                  LengthUnit
    Performance/            Span recording, PerformanceMonitor, report, hitch detector, GraphicsQuality (Phase 7)
    Caching/                LRUCache, ThumbnailCacheKey, DiskCachePolicy (Phase 7)
    Concurrency/            BlockingWork, Debouncer
    DesignTokens/           RetroPalette, RetroBevelGeometry, PixelAlignment, RetroClockFormat (Phase 7),
                            RetroPixelIcon (Phase 7.1: 16 x 16 icon grids)
    Capabilities/           CaptureCapabilityProviding
    Geometry/               Mesh, BoundingBox, MeshError, plane cut, polygon triangulation, transforms
    Export/                 ExportOptions, MeshExporter, STLWriter, OBJWriter, MeshIO protocols
    ModelIO/                ModelIOMeshLoader (MDLAsset, Apple platforms only)
    Capture/                ObjectCaptureControlling (protocol + events)
    Reconstruction/         PhotogrammetryReconstructing, UnsupportedReconstructor
    Backup/                 Phase 10: archive format, manifest, path rules, stored-ZIP writer and reader,
                            exporter and importer
    AR/                     Phase 10: plan alignment, furniture pose, alignment corners, try-on session protocol
    Features/               ScanListViewModel, SettingsViewModel,
                            ObjectCaptureViewModel, ReconstructionViewModel,
                            ObjectDetailViewModel, ExportViewModel (@Observable, @MainActor);
                            Layout editor: LayoutEditorViewModel, +Draft (autosave), +DraftRestore (restore prompt, Phase 7.1),
                            +MovedPlacements (Phase 10: AR "Apply to layout");
                            Backup/ and ARTryOn/ view models (Phase 10)
  Tests/ScanSpaceKitTests/  Fakes/ for every protocol boundary (no RealityKit needed)
```

Principles:

- **MVVM with a strict boundary.** View models live in `ScanSpaceKit` and import only Foundation and Observation.
  Anything that needs RealityKit, RoomPlan, ARKit or Security is behind a protocol (`SecretStore`,
  `CaptureCapabilityProviding`, and later the capture sessions), implemented in `App/Platform`.
- **Everything except capture runs in the Simulator.** Later phases add JSON fixtures (e.g. a sample `FloorPlan`)
  so layout features can be built without scanning.
- Swift 6 language mode with complete concurrency checking. View models run on the main actor. No force unwraps
  in production code.

### Data on disk

```
Documents/
  Objects/<UUID>/
    meta.json                 always
    Images/                   HEIC photos from Object Capture (the input for reconstruction)
    Checkpoint/               Object Capture checkpoint; deleted once the model is built (kept after a failed or cancelled build)
    model.usdz                reconstructed model (after "Create 3D model")
    thumbnail.jpg             list thumbnail
    exports/                  STL and OBJ files, named e.g. Mug-150pct-flat.obj
  Rooms/<UUID>/
    meta.json                 always
    room.usdz                 RoomPlan's parametric model (metres, +Y up); absent for the sample apartment
    room.json                 RoomPlan's `CapturedRoom` / `CapturedStructure` (RoomPlan's own format)
    floorplan.json            the app's `FloorPlan`; the only file the 2D and 3D viewers need
    finishes.json             Phase 8: chosen finishes per wall side, floor and ceiling, and the estimate settings; absent until the first edit
    plan-edit.json            Phase 9: plan corrections (walls, doors, windows, rooms) over the scanned floorplan.json; absent until the first saved edit
    room.partial.usdz         written while RoomPlan exports; removed on success or failure, never listed in meta.files
    layouts/                  furniture layouts (Phase 4): one `<name>.json` per layout, see below
    .layout-draft.json        unsaved AI or manual layout draft (Phase 7.1): hidden, see Phase 7.1 on-disk files
  Catalog/
    catalog.json              user furniture items and overrides of built-in items (schemaVersion 1)
    <UUID>/
      model.usdz              normalised 3D model of a user item (optional)
      thumbnail.jpg           thumbnail rendered from model.usdz (optional)
      .<UUID>.tmp             hidden copy in progress; removed on success or failure
```

Object folder names come from `ObjectScanLayout` (`Images`, `Checkpoint`, `model.usdz`, `thumbnail.jpg`, `exports`).
Room file names come from `RoomScanLayout` (`room.usdz`, `room.json`, `floorplan.json`).
The catalog folder and file names come from `CatalogLayout` (`Catalog`, `catalog.json`, `model.usdz`, `thumbnail.jpg`).

Built-in items are not stored in `catalog.json`. They come from code (generic items) and the bundled
`ikea_catalog.json`. Saving an edited built-in item writes an override with the same id. Deleting an override
("Reset to default") restores the built-in item.

Layout files (`Rooms/<UUID>/layouts/<name>.json`) are named from the layout name by `LayoutFileName`
(at most 200 bytes, `.json` extension). Each room can hold up to 100 layouts and 2,000 placements per layout.
The first saved layout adds `layouts` to the room's `meta.json`. Opening a room without layouts writes nothing.

`meta.json` example:

```json
{
  "createdAt" : "2026-12-01T21:40:00Z",
  "files" : [ "Checkpoint", "Images", "model.usdz", "thumbnail.jpg" ],
  "id" : "0F8E…",
  "kind" : "object",
  "modifiedAt" : "2026-12-01T21:45:12Z",
  "name" : "Coffee mug",
  "schemaVersion" : 1,
  "thumbnailFile" : "thumbnail.jpg"
}
```

Documents is exposed in the Files app (**On My iPhone → ScanSpace**) through `UIFileSharingEnabled` and
`LSSupportsOpeningDocumentsInPlace`. A folder with a missing or broken `meta.json` is skipped in the list,
so one damaged folder never hides the rest.

### Phase 2 flow: scan → reconstruction → viewer → export

1. **Capture.** Objects → **New scan** opens the full-screen capture flow (`ObjectCaptureScreen`). Walk around the
   object in up to three passes, flipping it between passes. Photos are saved as HEIC in `Images/`.
2. **Reconstruct.** **Finish** saves the images, then **Create 3D model** (`ReconstructionScreen`) runs
   photogrammetry at *Reduced* detail (the only level the iOS SDK offers on iPhone; *Medium* and higher are macOS-only). Output: `model.usdz` and `thumbnail.jpg` in the scan folder.
3. **View.** The object detail screen shows the model in a SceneKit viewer (rotate, zoom, pan). Dimensions use the
   unit set in Settings (cm or mm).
4. **Export.** The export sheet offers STL or OBJ at 50–200 % scale, with an optional flat base. Files go to `exports/`
   and are shared with **ShareLink**.

**Units.** `model.usdz` is in **metres** with **+Y up**. The export multiplies by 1000 so slicers read
**millimetres**, and converts to **+Z up** with the model resting on the bed. The printed size in the export sheet is
`PreparedExport.sizeMillimetres`, so it should match what the slicer reports.

**Not watertight.** Photogrammetry meshes often have small holes. The export sheet shows this warning:
*"Scanned models can have tiny holes that some printers reject. If your slicer reports an error, run its repair tool before printing."*
With a flat base, a cut through a hole can stay open. The sheet then warns about the open base.

### Phase 2 design decisions

- **Own STL and OBJ writers, ModelIO for loading.** The writers are small (binary STL, plain OBJ) and pure Swift, so they
  are unit-tested with `swift test` on the macOS host (no device or Simulator needed). Loading uses `MDLAsset` from
  ModelIO, which reads USDZ and OBJ without a third-party dependency. ModelIO is Apple-only and sits behind the `MeshLoading` protocol.
- **SceneKit viewer with `allowsCameraControl`.** It gives rotate, zoom and pan out of the box. The model is shown in
  metres, +Y up, as Object Capture produces it.
- **Export pipeline order:** cut (optional flat base) → scale → metres to millimetres (×1000) → Y-up to Z-up
  (`(x, y, z) → (x, -z, y)`) → drop to the print bed (min Z = 0, footprint centred on X/Y). Slicers expect Z up in
  millimetres; doing the conversion once in `MeshExporter.prepare` keeps every writer identical.
- **Flat base.** The cut is made before scaling, at a height in metres above the lowest point of the unscaled model.
  Open boundary loops are capped; a loop that cannot be capped is left open and reported (`FlatBaseResult.openLoops`).
- **Models are usually not watertight.** Photogrammetry output has holes and thin parts. Repair them in the slicer
  or in Meshmixer before printing.
- **Reconstruction detail.** On iPhone the iOS SDK offers only *Reduced* (*Medium* and higher are macOS-only). The
  photos stay in `Images/`, so you could rebuild a higher-detail model on a Mac later.
- **Checkpoint/** holds the reconstruction session's checkpoint data. It is deleted once the model is installed (it can be
  larger than the photos, and Documents is part of the device backup) and kept after a failed or cancelled build, so a
  retry can continue from it. The model is built from `Images/`.

### Phase 3 flow: room scan → merge → floor plan → viewers

1. **Capture.** Rooms → **New scan** opens the full-screen `RoomCaptureScreen` (RoomPlan on a LiDAR iPhone). Scan a room,
   tap **Done**, and the screen shows "Room N captured" with the object and opening counts. **Add another room** starts the
   next room in the same AR session. **Cancel** asks "Discard this scan?" once a room exists.
2. **Finish.** **Finish** shows "Saving room…" (or "Merging rooms…" with two or more rooms). The app creates the scan folder
   only at this point, exports `room.usdz` and `room.json`, maps them to a `FloorPlan` and writes `floorplan.json`, then
   closes the screen and the new scan appears in the list. If anything fails, the half-made folder is deleted and the alert
   offers **Try again** or **Discard**.
3. **Sample.** In DEBUG builds, the Rooms tab has **Load sample apartment** (toolbar and empty state). It creates a scan from
   the bundled `SampleApartment.json` (two rooms, doors, windows, furniture) with only `floorplan.json`, so the viewers can be
   tried in the Simulator.
4. **View.** Rooms → a room row opens `RoomDetailScreen`. A **2D plan / 3D** picker switches between `FloorPlan2DView`
   (fit-to-view, no gestures, room areas in m², door swings and window cut-outs) and `FloorPlan3DView` (SceneKit, orbit,
   zoom, reset, with a "Hide scanned furniture" toggle). The room list shows each room's area and a total when there is more
   than one room. If `room.usdz` exists, **View scanned model (USDZ)** opens the RoomPlan model.
5. **Units.** Labels follow the unit in Settings (cm or mm). Areas are always m².

### Phase 3 design decisions

- **Domain first, Apple adapters last.** `FloorPlan`, `FloorPlanCodec`, `FloorPlanFileStore`, `FloorPlanValidator`,
  `FloorPlanMapper`, `PlanLayout`, `PlanSolidBuilder` and the room view models are Foundation/simd-only in `ScanSpaceKit`.
  `RoomPlan` types are read only in `App/Platform` (`RoomPlanDTOConverter`, `LiveRoomCaptureController`), and they are
  turned into plain `CapturedRoomDTO` values before the package sees them.
- **Capture state machine.** `RoomCaptureViewModel` owns the phases (capturing, merging, saving, saved, failed, cancelled).
  The RoomPlan session is driven through `RoomCaptureControlling`. The export runs off the main actor.
- **Export is all or nothing.** The model is written to `room.partial.usdz` and moved into place only after RoomPlan finishes. On any error
  the model, the json and the scan folder are removed.
- **Shared geometry.** Walls are cut at every door and window edge, so overlapping openings merge and a door next to a
  window still cuts correctly. Object footprints drive both the 2D outline and the 3D boxes, so they stay in agreement.
- **Mapper fallbacks.** `FloorPlanMapper` builds each room outline in this order: a loop of the room's walls (joined
  corners, must close and cover all walls); then the room's first floor surface; then the bounding box of its wall
  endpoints; then an empty polygon. Features attach to their `parentID` wall, else to the nearest roughly parallel wall,
  else keep their own span.
- **Mapper tolerances** (named constants in `FloorPlanMapper`, listed in the code):

  | Constant | Value | Used for |
  |---|---|---|
  | `defaultWallThickness` | 0.1 m | walls with no measured depth (depth ≤ 1 cm) |
  | `minimumMeasuredThickness` | 0.01 m | smallest measured wall depth that is trusted |
  | `minimumWidth` | 1 mm | smaller elements are skipped |
  | `minimumHorizontalAxisShare` | 20 % | walls, doors and windows whose local X is nearly vertical are skipped |
  | `featureAttachDistance` | 0.3 m | how far a feature may be from a wall and still attach to it |
  | `parallelDotThreshold` | 0.9 | "roughly parallel" for attaching features |
  | `parallelCrossThreshold` | 0.1 | nearly parallel walls use the midpoint, not a line intersection |
  | `cornerJoinDistance` | 0.25 m | endpoints closer than this join into one corner |
  | `maximumCornerShift` | 0.5 m | a line intersection further from the endpoints is rejected |
  | `minimumRoomArea` | 0.01 m² | a wall loop with less area is rejected |

- **Validation.** `FloorPlanValidator` reports duplicate ids, non-positive or non-finite sizes, negative sills or elevations,
  degenerate room outlines, dangling `roomID` / `wallID` references, features off their wall (beyond a tolerance, 0.02 m by
  default) and features taller than the wall. The sample apartment is checked by tests.
- **Floor level.** The lowest wall bottom is the floor. Without walls, the lowest floor surface is used; otherwise 0.
  Elevations and sill heights are measured from it and clamped to 0 or above.
- **Sample apartment.** `SampleFloorPlan.apartment()` loads `SampleApartment.json` (bundled with `resources: [.process]`).
  It is a 20.0 m² living room and an 11.2 m² bedroom, with a shared partition, three doors, three windows and nine objects
  (including a rotated sofa and a television hung at 0.6 m).
- **Persistence.** `FloorPlanFileStore` reads and writes `floorplan.json`. `FloorPlanCodec` caps the element count, so a
  corrupt file cannot exhaust memory.
- **Dimensions and labels.** Dimension labels are dropped rather than shrunk when an element is too short on screen
  (`minimumLabelLength`). Room labels are dropped in rooms under 56 pt wide or deep. Labels scale with Dynamic Type.

### Phase 4 flow: catalog → furniture items → room layout

1. **Catalog tab.** Lists generic items (11), the bundled IKEA starter set (44 items, with a disclaimer), and your own
   items under **My furniture**. Search ignores case and diacritics and every word must match; digit-only words also
   match an IKEA article number without its dots. Filters and sections are in the same screen.
2. **Add an item.** **+** opens a new custom item (name, category, size, price, colour, front). **Add from IKEA**
   takes an ikea.com product link or a 8-digit article number, asks Claude to read the product page, and opens the
   editor pre-filled as an unverified draft. Missing dimensions are flagged, and **Enter manually** is always available.
   An IKEA import needs a Claude API key in Settings. Links are checked before any request: https, ikea.com only.
3. **Edit and override.** Editing a built-in item saves an override under the same id. **Reset to default** removes the
   override; **Delete** removes a user item.
4. **Attach a 3D model.** An item's detail screen offers **Attach 3D model** (or Replace). Pick a USDZ, OBJ, GLB or
   glTF from Files. The model is measured, turned with **Rotate upright** until its front matches the item, and stretched
   to the item's size. Models over about 100 k triangles are simplified to one colour (the screen says so). Draco-compressed
   glTF is refused with a message. Cancel stops the build and removes its temporary files.
5. **Use a scan as furniture.** On an object scan with a `model.usdz`, **Use as furniture** saves it as a scanned item
   under **My furniture**, with the size measured from the model.
6. **Detected furniture.** A room's RoomPlan objects appear in the room screen; **Add to my furniture** turns one into a
   catalog item (the row then shows a checkmark, so tapping twice does not duplicate it).
7. **Layout (room detail).** Rooms → a room → **Layout** section:
   - **Layout picker and manager.** Create, rename (case-only changes work), duplicate and delete layouts. Names are
     checked as you type; delete asks for confirmation. A room with no layout shows the plan unchanged.
   - **Add furniture** opens the catalog picker. The item is placed at a default position in the room.
   - **Arrange on the 2D plan.** Tap an item to select it (a 12 pt touch margin). Drag a selected item to move it; it stops at
     the plan edge plus 0.5 m. Two-finger rotation snaps to Free, 15° or 90° (**snap** picker in the controls).
   - **Controls.** Rotate left/right, four nudge buttons and delete. All are at least 44 pt and labelled for VoiceOver.
   - **Placed furniture** lists each item, its angle and its room. Missing items (deleted from the catalog) show
     **Remove** and **Remove all missing items**. The IKEA total shows one row per currency and a count of items without a price.
   - **3D view.** Placed items appear as their model (scaled to the catalog size, on the floor) or as a coloured box.
     Moving or rotating an item updates only that item, so the camera does not jump.
   - **Try in AR** shows the furniture in the real room (see *Phase 10 flow: AR try-on*).
8. **Accessibility.** Each placed item on the plan is a separate VoiceOver element: double-tap selects, swipe up or down
   rotates, and the custom actions move it or delete it.

### Phase 4 design decisions

- **Domain first.** `FurnitureItem`, `FurnitureCatalog`, `CatalogQuery`, `CatalogSections`, `FurnitureItemMapper`,
  `FurnitureLayout`, `LayoutMath` (footprints, hit tests, snapping, clamping) and `LayoutCodec` are Foundation/simd-only in
  `ScanSpaceKit`. Model loading, normalising and thumbnails are behind `FurnitureModelBuilding` and implemented in `App/Platform`.
- **Lossy, safe catalog files.** `CatalogCodec` skips an item that fails to decode or validate, keeps the first of a repeated id, and drops
  model or thumbnail paths that do not resolve inside the item folder. A broken `catalog.json` leaves the app with the built-in items.
- **Serial writes.** `CatalogFileStore` locks every read-modify-write of `catalog.json`. Layout writes run one after another, so an
  older save cannot overwrite a newer one. Writes are atomic.
- **Install is all or nothing.** A model is copied to a hidden temporary file in its item folder, then moved into place. An interrupted
  copy keeps the previous model.
- **Layouts are plain files.** `LayoutFileStore` keeps one JSON file per layout. A rename writes the new file before removing the
  old one. Viewing a room never writes a file.
- **Stale results are dropped.** Load, IKEA fetch and model attach each carry a generation counter, so a late result never replaces a newer one.

### Phase 5 flow: ask the assistant → validate → review → apply

1. **Open the assistant.** Rooms → a room → **Layout** section → **AI assistant**. It opens a chat sheet (medium and large
   detents). Needs a Claude API key in Settings; the model is the one set there.
2. **Ask.** Describe what you want in any language (for example Russian, which gets a Russian answer). **Send** asks Claude
   to propose a layout from the room outline, the doors, windows, fixed objects and your catalog. The progress line shows each
   step; **Cancel** stops the current request.
3. **Validation loop.** Claude proposes through a `propose_layout` tool. The app checks the proposal with `LayoutValidator`
   (room bounds, walls and fixed objects, overlaps, door swings and doorways, windows, clearance, reachability, bed access).
   Problems are sent back to Claude as a tool error, and it can try again, up to a few fix rounds and four proposals. The
   proposal with the fewest problems is kept; a proposal with no placements never beats one with placements.
4. **Review.** **Review proposal** opens the preview: a 2D or 3D view with problem regions highlighted (hatched overlaps,
   door sectors, access strips, the band across a too-narrow gap), the list of remaining problems, a reason per item,
   and the IKEA total. Problems are listed in plain words ("move it at least 0.50 m"), with positions as `(x, y)` in metres.
5. **Decide.**
   - **Accept** puts the proposal in the layout editor as an **unsaved AI layout**. If the layout already has items, a
     Replace dialog asks first; nothing changes until you tap Replace.
   - **Save as new…** asks for a name and creates a separate layout.
   - **Tweak manually** opens the editor with the proposal for hand editing.
   - **Reject** discards the proposal.
6. **Draft banner.** While a draft exists, the layout picker and manager are disabled and a banner offers **Save**,
   **Save as new…** and **Discard** (Save and Discard ask for confirmation when the stored layout has items). Autosave
   is off while a draft is open; the draft is written only when you save it.
7. **Critique my layout.** Asks Claude for a written review of the current layout. It changes nothing and does not use
   the validator's proposals.
8. **Failures.** Network, rate-limit, refusal and invalid-key errors show a failure bubble. For an invalid key the bubble
   says to open the Settings tab to check the key and model. Cancel removes a late result, so a stale proposal never appears.
9. **Validator settings.** Settings → **Layout checks** sets walking space, window height, window distance and access
   space (steppers in cm or mm), turns each check on or off, and **Reset to defaults** restores them. Changes apply to the
   next validation.

Validation runs off the main actor. The assistant only proposes; the validator never changes the layout.

### Phase 6 flow: quality and speed

Phase 6 covers three areas. Each one is implemented in the package and in the app layer, but none of it has been compiled
yet. CI on macOS is the first build.

1. **Furniture without a 3D model looks like furniture.** Catalog items with no attached model now get a procedural model
   that matches their kind: sofas with cushions and armrests, beds with a headboard, pillows and a duvet, wardrobes with
   doors and handles, chests with drawers, shelves, tables with legs, lamps, plants, TVs, appliances and bathroom fixtures.
   Door, drawer, cushion, shelf and pillow counts follow the item's size. The same shape is used in:
   - the 3D layout view (`FloorPlan3DView`);
   - catalog thumbnails and the item detail preview (orbitable, with a ground shadow). The detail screen says
     "Approximate shape for this category. Attach a 3D model for the real one."; without Metal it falls back to a plain box;
   - the 2D plan, as a top-view symbol (sofa back and armrests, bed pillows, cabinet doors, round tables, plants).
   The footprint outline and the front edge are always exact.
   - **Kind detection** uses the category, words in the name (English, accents ignored) and the proportions.
     Colour words in the name (white, black, black-brown, oak, birch, walnut, grey, beige, blue, green, red) tint the
     model unless the item already has a colour set. Procedural models are approximate; an attached model always replaces them.
2. **3D layout view.** Three camera buttons: **Top**, **Perspective** (the default) and **Walk-through** (eye at 1.6 m,
   inside the largest room). A **Walls** button cycles through cut-away (walls facing the camera fade), see-through and
   solid. Tap an item to select it; the selection is outlined. Lighting uses soft shadows when Graphics quality is **Nice** (Phase 7: **Fast** uses simple hard shadows). Attached models load in the
   background and show their procedural shape until they are ready, without moving the camera.
3. **Fast layout editor (2D).**
   - Dragging and turning follow the finger with no list or form flicker. Live changes are drawn by a separate layer; the
     layout is saved once, when the finger lifts.
   - **Snapping:** items snap flush to walls (within 10 cm, parallel within 5°) and line up with nearby furniture (within 1.5 m),
     with guide lines (walls solid, furniture dashed). Nudge buttons never snap.
   - **Distances** to the walls are shown while dragging; a side flush on a wall reads 0.
   - **Live overlap highlight:** overlapping or out-of-room items get a red dashed outline and a warning glyph while you drag.
     The full validation report still runs after every edit and updates the problems line under the plan.
   - **Undo and redo** (50 steps) cover drag, rotate, nudge, duplicate, lock and delete. Undo is off during a gesture.
     Switching layouts clears the history; undo inside an AI draft stays in memory.
   - **Duplicate** places a copy 30 cm away, unlocked.
   - **Lock** stops an item from being moved, turned or deleted. It can still be selected, unlocked and duplicated.
     Locked items show a lock glyph on the plan, "· Locked" in the list and ", locked" to VoiceOver.
   - Quick repeated nudge or rotate presses are written once, with the newest layout.
   - **Controls:** a toolbar above the plan (Undo, Redo, Duplicate, Lock/Unlock) and toggles for **Snap to walls**,
     **Snap to furniture** and **Show distances**. The toolbar reflows at large text sizes; buttons are at least 44 pt.
   - **VoiceOver:** the Actions rotor offers Duplicate and Lock/Unlock.
4. **Floor-plan clean-up after a room scan.** Scanned plans come out with straight walls, closed corners and merged wall
   segments. Nothing moves more than 5 cm. Doors and windows stay in their walls. Furniture against a wall is squared to it
   (within 10 cm and 5°), a door reported by two rooms appears once, and open-plan boundaries no longer leave thin strips
   of wall in 3D. The clean-up runs automatically as part of a room scan. Plans with more than 500 walls,
   or with only degenerate walls, are left unchanged.
5. **Scanning tuning.**
   - **Object capture:** a large photo count badge ("24 of 200 photos"); one hint slot that holds each hint for at
     least 1 s; a coverage line ("24 photos, pass 1 of 3. Aim for 20-30 per pass…"); a warning next to **Finish** below
     20 photos. **Finish** always works. Hints can say "Enough photos of this side" or "Can't find the object".
     VoiceOver announces hint changes at most once every 2 s.
   - **Reconstruction:** a **Low-texture object** switch for plain or white objects; the current step ("Aligning photos",
     "Building mesh", "Texturing") and "N photos could not be used". Detail stays *Reduced*, and the screen explains why.
   - **Rooms:** RoomPlan's own instruction banner (black on yellow) and coaching are on; live counts update at most twice
     a second; scanning tips show until the first wall is found. Backgrounding the app pauses the room with "Scanning
     paused"; **Continue** resumes it in the same session and **Finish** saves the rooms captured so far.
   - The guidance and limits are described in [docs/scanning-limits.md](docs/scanning-limits.md).

### Phase 6 design decisions

- **Procedural models are pure data first.** `ParametricFurnitureModelBuilder` (in `Furniture3D/`) turns a size, a kind
  and a palette into a list of parts. It runs in `ScanSpaceKit` (Foundation, simd and ModelIO only). The app turns the parts
  into SceneKit nodes in `App/Platform/ParametricSceneKitNodeBuilder`. A model has at most 80 parts. Every part is clamped
  into the item's box. If a build is empty, too big or not contained, the builder returns the plain rounded box
  (`ParametricModel.genericFallback`), so a builder bug shows up as a squashed part, never as one outside the footprint.
- **One classifier for all views.** `ParametricKindClassifier` decides the kind from category, name keywords and
  proportions, measured relative to the front. The 2D symbol (`PlanSymbolBuilder`) and the 3D model come from the same
  parts, so they agree.
- **Caches.** `ParametricNodeCache` (up to 128 models) is `@MainActor` and keeps only the least recently used entries.
  Procedural thumbnails are rendered one at a time and, in Phase 7, go through `ThumbnailPipeline` (a bounded memory cache
  and a disk cache; see Phase 7 on-disk files). `PlanSymbolCache` keeps 2D symbols per request. In Phase 7.1 the node cache
  also keeps merged low-detail and box prototypes in a second bounded cache (see Phase 7.1).
- **Layout editing is split by role.** `LayoutEditorViewModel` keeps the state. Gesture code lives in
  `LayoutEditorViewModel+Gestures.swift` and builds its snap, dimension and collision context once per gesture.
  `LayoutSnapEngine`, `LayoutDimensionProbe` and `LayoutLiveCollisionChecker` are pure logic in `Layout/Editing/`.
  The live pose goes into `interaction` only; `layout` changes on release, which makes one undo step and one save.
- **Live drawing.** In the 2D plan, `StaticPlacementsLayer` (Equatable, never reads `interaction`) is separate from
  `LivePlacementLayer`, which draws the moving item, guides and labels. `FloorPlanCanvas` is Equatable and cached by
  plan, size, unit and locale.
- **Save coalescing.** `LayoutSaveCoalescer` writes the newest layout once for presses inside a 400 ms window.
  `waitForPendingWrites()`, layout switches and other writes flush any pending save first.
- **Haptics.** One light tick when a snap guide first appears and one when a collision starts, not on every tick.

### Phase 6 on-disk files

Phase 6 adds no new files to `Documents/`. The changes are:

- **Procedural models and symbols** are generated in memory from the catalog data. Nothing is written to the item folder,
  and `thumbnail.jpg` is still written only for attached models.
- **Layouts and undo history.** Undo history is in memory only and is cleared when a layout is switched. Layout files
  keep the Phase 4 and 5 format and naming; the implementers did not report any new fields in them.
- **`floorplan.json`** and `room.json` keep their Phase 3 format. The clean-up changes the values written to
  `floorplan.json`, not its layout.
- **Object and room folders** keep their Phase 2 and 3 names and files. `docs/scanning-limits.md` is a repository document,
  not a file the app writes.

### Phase 5 design decisions

- **Pure logic in the package.** `LayoutValidator`, its check groups, `ValidatorGeometry` and `ValidatorOccupancyGrid`
  use only Foundation and simd. Prompt building, the proposal parser, the markdown splitter and the fix loop
  (`ClaudeLayoutAssistant`) are in `ScanSpaceKit`; the HTTP client and the Keychain key are in `App/Platform`.
- **Strict tool, append-only history.** The tool schema uses `strict: true` with `additionalProperties: false` and no
  min/max keywords. The fix loop never edits earlier messages, so the first request stays byte-identical and the
  prompt cache can hit from round 2 on.
- **Grid cap.** The reachability grid is capped at 250,000 cells; coarser cells are used for larger rooms.
- **Tolerances.** Doors, windows and openings may sit up to 0.15 m off the room outline. A wall counts as part of the
  outline when at least 80% of its length runs within 0.1 m of a parallel outline edge (a corner overshoot does not
  matter). Doors, openings and passable partitions stay free in the reachability grid; rugs (category other, up to
  3 cm high) never collide or block; a chair may stand partly under a table or desk at least 0.6 m high.
- **Doors nothing can fix are not reported.** A door is checked only if it is reachable with fixed objects and walls
  alone, so an empty layout is not flagged for a corner door.
- **Numbers from a helper.** Move distances in the text come from a distance-to-separate helper, not from the
  kernel's overlap depth, which can under-report across a thin wall band.
- **Disabled checks.** A check that is switched off is skipped; the rest still run.

### Phase 5 on-disk files

Nothing new is created in `Documents/` beyond what Phase 4 writes. Specifically:

- **Layouts.** An AI layout is written to `Documents/Rooms/<UUID>/layouts/<name>.json` only when you save it (Save or
  Save as new…). It uses the same format and naming rules as a manual layout, so `meta.json` lists `layouts` as before.
  Accept alone writes nothing. The draft is not saved to disk.
- **Validator settings.** Stored in `UserDefaults` (no secrets). Unknown check names are dropped and values are clamped
  to their ranges on load.
- **Claude API key.** Still only in the Keychain. Never written to files, UserDefaults or logs.
- **Chat.** The conversation lives in memory for the sheet. Nothing is written to disk. The room's plan, catalog items
  and layout are sent to the Claude API when you send a request (no UUIDs are sent).

### Phase 7 flow: what the user sees

Phase 7 keeps the features of Phases 1 to 6 and changes how they look and how fast they respond. The flow a user follows:

1. **Launch.** The first screen appears before the app reads the Keychain or creates folders. Folders are prepared in the
   background. The Settings API key state loads only when Settings appears, so launching never reads the key.
2. **Sections.** The bottom **retro taskbar** replaces the system tab bar. It has a **Menu** button (a list of the sections),
   one labelled button per section (or only the active label, or icons, when the text does not fit at the current Dynamic
   Type size), and a clock that changes at each minute. A section is built only the first time it is selected; after that it
   keeps its navigation path.
3. **Scans.** The Objects and Rooms lists show a busy box until the first load finishes, then fill in. Rows show a bucketed
   thumbnail, which appears after a swatch. The list refreshes when the app becomes active, on pull to refresh, after a capture
   and after a delete or rename. Files added or removed in the Files app appear on the next refresh. Pull-to-refresh always
   forces a full re-read that ignores the cache (`invalidate()`).
4. **Capture.** Object and room capture use the same panels in every lighting. Counts and hints are throttled. Reconstruction
   progress updates about four times a second and always shows 100 % at the end. Cancel and Stop ask first, in a message box.
5. **Object detail.** The model viewer opens and loads its mesh in the background. Leaving the screen during a load drops
   the result. **Export** runs off the main actor and the share sheet opens as before.
6. **Catalog.** Search commits after a short pause or on the keyboard's Search key. The list is sectioned and its
   measurements and prices are formatted once per item. Thumbnails swap in when a model is attached or removed.
7. **Room plan.** The 2D plan and layout lists keep the previous plan on screen while a resize is laid out. A drag is drawn
   by one live layer and saved once when the finger lifts.
8. **Assistant.** Messages are parsed once. Each new message scrolls to the bottom once; progress updates do not redraw the
   message list. Proposal preview shows 2D and 3D in tabs; decision buttons stack at large text sizes.
9. **Settings.** Five tabs: **General**, **AI** (the API key, masked, never shown or copied),
   **Layout checks**, **Diagnostics** (**Show performance overlay**, **Copy performance report**, and a note about the
   Release scheme) and **About** (with **Design gallery**). A status bar at the bottom confirms each action.
10. **Performance overlay.** Top-right, below the navigation bar. It takes touches only inside itself, and its close
    button turns the setting off. It updates once a second.

A `meta.json` that could not be read and is later repaired is seen on the next list refresh. Pull-to-refresh always forces
a re-read, so a repaired file never needs an app restart.

### Phase 7: what changed for speed

The device feedback after Phase 6 was "it works slowly and laggy". There is no profiler on the developers' side, so the cause
was found by reading the code first (the audit is in [ADR 0003](docs/adr/0003-performance-and-retro-design-system.md)), and
the app now measures itself. Nothing in this phase has been compiled or run on a device yet; CI on macOS is the first build.

What the audit found, and what changed:

| Finding | Fix |
|---|---|
| List rows read whole thumbnail files with `Data(contentsOf:)` and built full-size images on appear | Rows ask a thumbnail pipeline for a bucketed pixel size. Images are downsampled with ImageIO off the main actor and kept in a bounded in-memory LRU cache that is emptied on a memory warning. Procedural thumbnails are also cached in `Library/Caches`. |
| Lists reloaded synchronously on the main actor at every appear and foreground | `refresh()` lists and deletes off the main actor, the newest request wins, and `scans` is replaced only when the data changed |
| Every SceneKit view used 4x multisampling; the layout scene added soft shadows (2048 px, 8 samples) and ambient occlusion; rounded boxes used 3 chamfer segments, cylinders 24 | **Fast** (default) uses 2x, one hard shadow map, no ambient occlusion, 60 fps and low segment counts. **Nice** is the Phase 6 look. Scenes with many items draw simplified models. |
| Catalog rows formatted sizes and prices in `body`; every keystroke in the search field filtered the catalog | Row texts are built once (`CatalogRowText`). The search field is debounced by 250 ms. |
| Launch read the Keychain and created folders on the main actor before the first frame | The key state loads when Settings appears (`loadKeyState()`); blocking work runs through `BlockingWork` |
| Debug builds run with the debugger were the only way to run the app | A **ScanSpace Release** scheme (below) and a report that warns when it comes from a Debug build |

Rule for new code: record only operations a user can feel, never per frame or per gesture tick (the recorder takes a lock),
and add the span name to `PerformanceSpanName`.

### Running the Release scheme

Debug builds started from Xcode with the debugger attached are several times slower than Release for SwiftUI and SceneKit.
Judge speed only in a Release build.

1. Run `xcodegen`, open `ScanSpace.xcodeproj`, and select the scheme **ScanSpace Release** (next to the normal
   **ScanSpace** scheme, which stays the one for tests and CI).
2. Select your iPhone and press Run. The scheme builds the optimised `Release` configuration (`-O`, whole-module) and
   starts it **without the debugger**.
3. Signing is unchanged: a free Apple ID and `Config/Local.xcconfig` work as before, with the same seven-day expiry.

The Release configuration disables testability, so tests always run through the **ScanSpace** scheme (Debug). If Xcode
refuses to start the Release scheme, see the NOTE next to `debugEnabled` in `project.yml`. CI builds **ScanSpace Release** for
`generic/platform=iOS` with signing off, so the optimised configuration is compiled on every PR.

### Performance overlay and report

In **Settings > Diagnostics**, turn on **Show performance overlay** to draw a small panel at the top right, below the
navigation bar. It sits over every screen, takes touches only inside itself, and its close button turns the setting off.
VoiceOver reads it as one summary.

- **FPS** is the frame rate over the last second, with the lowest value seen. It is measured only while the overlay is on
  (a display link runs only then, and only while the scene is active).
- **Last hitch** is the most recent time the main thread did not run for at least 100 ms longer than expected (about six
  dropped frames at 60 Hz). The count and the worst hitch are in the report. Time spent in the background is not counted.
- **Slowest operations** lists the three slowest named operations (opening a room, loading the catalog, building the 3D scene, a Claude
  request, and so on), one line per name, with their duration in milliseconds, slowest first.

**Copy performance report** (in **Settings > Diagnostics**) puts a plain-text report on the clipboard: app version and build, Debug or Release, device model,
iOS version, graphics quality, frame rate, hitches, and per operation the count, the average, the maximum and the last
duration, plus the slowest recent operations. A Debug build adds a warning line. Paste it into a chat to say where the
app is slow.

The report contains no file contents, no scan, room or furniture names, no paths and no API key. By design, a measurement
holds only a code-constant name (letters, digits, `.`, `_`, `-`, at most 48 characters), a duration and an optional number
of items. There is no free-form text field, and a name that looks like an API key is replaced by "unnamed". A unit test
builds reports from path-like and key-like names and checks that none of it appears.

The same measurements are also sent to `os_signpost`, so Instruments shows them if you ever attach it.

### Graphics quality

Settings has a **Graphics quality** choice for the 3D views:

- **Fast** (default): 2x antialiasing, one hard-edged shadow, no ambient occlusion, 60 fps, simple rounded edges, and
  low-detail models for scenes with more than 24 items.
- **Nice**: 4x antialiasing, soft shadows, ambient occlusion, rounder models (the Phase 6 look). Low-detail models start
  above 60 items.

The setting applies to the 2D-to-3D layout view, the model viewer and the furniture previews, and is saved at once. If the
3D view stutters, start with **Fast**.

#### Detail levels (Phase 7.1)

Every scene picks one detail level per item count (`ParametricDetailLevel`: `full`, `low`, `box`):

| Level | Fast | Nice | What is drawn |
|---|---|---|---|
| `full` | up to 24 items | up to 60 items | The full parametric model, as in Phase 6. |
| `low` | 25 to 150 items | 61 to 300 items | Low-detail model: small parts (knobs, trims) dropped, at most 14 parts, chamfers removed, round shapes at low segment counts (cylinders 8 sides). |
| `box` | above 150 items | above 300 items | Plain boxes, the last resort for very large scenes. |

Low-detail models keep the shape that makes furniture recognisable. They share geometry and materials per shape, size and
colour, and each placed item is a clone of one merged node, so a room with 30 items in Fast still shows a table, a chair or
a sofa, not boxes. The box threshold is never below the simplified threshold (24 in Fast, 60 in Nice).

### Retro design system

The whole app uses an original Windows 98 style design: light-grey surfaces, square corners, one-point 3D bevels, a navy title
bar, a teal desktop where a screen has free space, and a taskbar-style clock. It is drawn in code (no bitmaps, no pixel
font) and uses no blur, materials, shadows or spring animations, which also helps the frame rate.

- **Code.** Values that can be unit-tested live in `Packages/ScanSpaceKit/Sources/ScanSpaceKit/DesignTokens` (palette and
  contrast maths, bevel geometry, pixel alignment, clock format). The SwiftUI components are in `App/DesignSystem`:
  `RetroTheme` (colours, metrics, fonts), `RetroBevel`, `RetroButtonStyle`, `RetroWindow`, `RetroContainers` (group box,
  toolbar, status bar, list box, empty state, busy view), `RetroControls` (checkbox, radio group, tab strip, stepper, slider,
  progress bar, text field), `RetroMessageBox` (message boxes and dialogs), `RetroDialogItem` (one dialog slot for several
  message boxes), `RetroTaskbar` (the bottom section bar with the clock), `RetroRows` (value rows and the drop-down that
  replaces menu pickers), `RetroAppearance` (the forced light colour scheme and navy tint), and, from Phase 7.1,
  `RetroPixelIcon` (the icon grids, in DesignTokens) drawn by `RetroPixelIconView`.
- **Design gallery.** **Settings > About > Design gallery** shows every component. Use it to check a change to the design
  system, and to see a component on a device.
- **Rules for screens.** The system navigation bar is restyled as a navy title bar (see Phase 7.1); `RetroWindow` is for
  sheets, dialogs and panels. Alerts and confirmations are retro message boxes, empty states use `RetroEmptyState`, forms are a
  scroll view of group boxes. Existing VoiceOver labels, hints and custom actions are kept word for word.
- **Accessibility rules.**
  - Text uses Dynamic Type styles and wraps instead of truncating; nothing has a fixed height that clips large text.
  - Every control has a hit area of at least 44 x 44 pt, even where the drawn bevel is smaller.
  - Body text reaches 4.5:1 contrast on its background and large bold text 3:1; a unit test checks every palette pair.
    The white title bar text reaches at least 4.7:1 across the gradient (Phase 7.1; the light end is `#1078C0`).
  - State is never shown by colour alone (checkboxes, radio buttons and selected rows have a mark, too).
  - With **Reduce Motion** on, nothing animates (the app uses no springs anyway).
  - **Light palette in both appearances.** The root view forces the light colour scheme: the bevel look has no dark
    variant, and the system sheets the app opens (share sheet, file picker) then match it. Turning on the system dark
    appearance therefore changes nothing in the app. This is deliberate (ADR 0003).

### Phase 7.1: polish for performance and the retro UI

Phase 7.1 finishes the Phase 7 look and adds navy title bars on every pushed screen, a layout draft that survives a
relaunch, low-detail furniture instead of boxes, pixel icons, and instant, focus-managed message boxes. Nothing in this phase has been compiled
or run on a device yet; CI on macOS is the first build. Decisions 9 to 13 are in [ADR 0003](docs/adr/0003-performance-and-retro-design-system.md).

- **Navy title bars.** The system navigation bar is restyled, not hidden: a navy gradient, a bold white title, and a
  code-drawn raised grey back button with a black arrow. Toolbar buttons are drawn grey buttons (`RetroBarButton`,
  `RetroBarLabel`) with a 44 pt target, so they do not depend on the navy tint. The title-bar gradient is set by
  `RetroNavigationBarAppearance` (`App/DesignSystem/RetroNavigationBar.swift`), installed once at launch. Swipe-back,
  the safe area under the Dynamic Island, toolbar placements and VoiceOver (the title is a heading, the back button
  reads "Back") are the system's and unchanged.
  - `project.yml` sets `UIDesignRequiresCompatibility` to `true`. Without it, iOS 26 draws its floating glass bars over the
    opaque navy chrome. The key is a stop-gap for this design; if a later iOS drops the key, the bars need a look again.
  - Every pushed screen keeps the navy tint for its content (`retroNavigationContainer()` on each `NavigationStack`
    tints the bar's own controls white). This covers the scan list, catalog, catalog picker, item editor, IKEA import,
    model attach, reconstruction, the assistant sheet, Settings and the previews.
  - Toolbar buttons are `RetroBarButton` (Cancel, Close, Attach, Save, New Scan) and toolbar menu labels are
    `RetroBarLabel` (Add Furniture, Filter). The editor's saving spinner uses the retro progress style.
  - While a layout draft is unsaved in the assistant flow, the back button is a custom `RetroBarButton` ("Back") and
    swipe-back is off.
- **Pixel icons.** Taskbar buttons, menu rows, the gallery and message boxes use 16 x 16 pixel icons drawn in code
  (`RetroPixelIcon`). Each section has one icon (`AppSection.pixelIcon`). Each icon is a 16 x 16 grid over a
  documented character palette; the labels around them are unchanged.
- **Title-bar contrast.** The gradient runs from navy to `#1078C0` at its light end. The white bold title reaches at
  least 4.7:1 across the whole bar (it was 4.0:1 in Phase 7). The pair is tested as body text in the palette tests.
- **Low-detail models.** See [Detail levels](#detail-levels-phase-71) under Graphics quality. The user-visible rule: above
  24 items (Fast) or 60 (Nice), furniture keeps its shape; plain boxes appear only above 150 (Fast) or 300 (Nice).
- **Draft autosave and restore.** While a room's layout draft is open, the editor saves it, coalesced, to
  `<scan>/.layout-draft.json`. The file holds the placements, the name of the base layout and a date. It never holds the
  API key, the chat or any request body. The file is hidden, so it is not in `meta.files`, is not a layout and does not
  show in the Files app. It is removed when the draft is saved, saved as a new layout, applied or discarded. Reopening the
  room with a stored draft shows the prompt **Restore unsaved AI proposal?** with **Restore** (brings the draft back) and
  **Discard** (removes it; the prompt does not return). Autosave failures are not shown; the next edit tries again.
  Leaving the room or the app writes a pending autosave at once; if the app is killed before that write ends, only the
  edits of the last autosave window (0.8 s) are missing from the restored draft.
  If the draft's base layout no longer exists, the draft is restored over the layout that is open; saving it then asks
  for the usual overwrite confirmation when that layout has placements. A stored draft that is damaged (not a draft at all)
  is deleted and not offered. One from a newer schema version, or one that could not be read at that moment, is kept
  and not offered; the next autosave replaces it. If you ignore the prompt and apply assistant placements,
  the draft file stays and the prompt comes back on the next launch.
- **Snap settings persist.** The editor's snapping choices are stored in `AppSettings.layoutEditor` (UserDefaults key
  `settings.layoutEditor`, JSON). They survive a relaunch, and the Settings screen and the editor do not overwrite each
  other's values. Unknown or out-of-range stored values fall back to the defaults.
- **Message boxes.** They appear and dismiss at once over a plain 50 % black dim, and the screen stays visible behind it.
  There is no blur, no material and no slide, so Reduce Motion needs no special case. The box is a modal VoiceOver
  element, and VoiceOver focus moves to its title when it appears; the focus stays inside the box.
- **Taskbar and keyboard.** The taskbar stays at the bottom when the keyboard opens (for example in the Settings API key
  field), and its face colour fills the area under the home indicator.
- **Wording.** Buttons and window titles use title case from Phase 7.1 on: Try Again, Create 3D Model, Use as Furniture,
  Rotate Upright, Attach 3D Model, Add to My Furniture, Review Proposal, Tweak Manually, Critique My Layout, Save As…
  (was "Save as new…"), Discard (was "Discard scan"), Delete Key and Save Key (Settings), Copy Performance Report,
  Reset to Defaults, View Scanned Model. Message-box questions keep sentence case ("Delete this scan?"). Where an
  older section above still shows the lower-case label, the Phase 7.1 label is the one that applies.
- **Cache repair.** A folder whose `meta.json` was broken is remembered while the list is cached (up to 64 skipped
  folders; above that the listing is not cached). When its `meta.json` is repaired, or a file appears or is removed,
  the next list shows it. Switching tabs is enough; pull-to-refresh still forces a full re-read.
- **Memory warning in the 2D plan.** The plan symbol cache and the plan layout cache are emptied on a memory warning
  and the plan redraws.
- **Scene performance spans.** The report records `scene3d.open` (from the view's creation to the end of the first plan
  update), `scene3d.update` (only when the plan or the furniture really changed, not on drag ticks) and
  `parametric.build` (building the procedural models).
- **Object and model viewers.** The mesh normals, USDZ parsing and the framing camera are built off the main actor and
  installed on the main actor. A new mesh keeps the previous one on screen until it is ready, so orientation controls
  do not blink.
- **Unverified until a device.** The merged floors and walls rely on `SCNNode.flattenedClone()`. In the simulator test
  run the merge came back empty (no primitives, empty bounding box), so an empty merge is never shown: the floors and
  walls are drawn as separate nodes instead (same picture, more draw calls). Low-detail furniture no longer uses
  `flattenedClone()`: `ParametricMergedMesh` (in the package) builds one triangle mesh per item with one element per
  material role. Whether a device merges the floors and walls or falls back is not known yet; SceneKit objects are created off the main actor
  in `ModelViewer`; and `@ScaledMetric` uses a `nonisolated static` constant. Where the code is unsure, it says so in a
  `// NOTE:` comment.
- **Known limits.** Procedural prototypes are still built and merged on the main actor, because the scene resource registry
  is main-actor only. They are cached and measured by `parametric.build`, but the first switch to low detail with many
  different items could still hitch. `ModelViewer` has no loading or error placeholder of its own; the screens that host
  it still need a retro panel while a model loads and after a failed load.
- **Dragging in the 2D editor.** Only the moved item's layer is redrawn during a drag (the active item is tracked by
  `LayoutInteractionState.activePlacementID`, which changes when a gesture starts or ends, not on each tick).
- **Performance report.** The header now lists the app version and build, Debug or Release, the graphics quality, the
  device model and the iOS version. When the counts are known, one line follows the Device line:
  `Items: 4 object scans, 2 room scans, 61 catalog items, 38 placed`. It holds counts only: no names, no paths, no
  API key. A count that is not known is left out.

#### Phase 7.1 on-disk files

- **`<scan>/.layout-draft.json`** (in `Documents/Rooms/<UUID>/`). A hidden JSON file with a schema version, the base layout's
  name (or none), the placements and the save date. Written atomically on the coalesced autosave; deleted on save, apply,
  discard and with the room. It is never listed in `meta.json`. A damaged file (not a draft) is deleted and no
  prompt appears. A file from a newer schema version, or one that could not be read at that moment, is kept without a
  prompt until the next autosave replaces it.
- **`UserDefaults` key `settings.layoutEditor`.** The editor's snap settings (JSON). Older installs without the key get
  the defaults.

### Privacy and App Store (Phase 7.2)

- **Nothing is sent to the AI provider before the user allows it.** This holds for the layout assistant and for
  "add product by link". The guard sits in `ClaudeClient` (`AIConsentGate`, see [ADR 0004](docs/adr/0004-ai-data-sharing-consent.md)),
  the only code that reaches the HTTP transport. Without a granted consent the request fails with `consentRequired`
  before the Keychain is read.
- **User flow.** The first **Send** in the layout assistant, **Critique my layout**, or a valid IKEA link or article
  number (Catalog > **+** > **Add IKEA Product by Link**) opens the consent window. It names Anthropic, lists what is
  sent, and offers **Allow** or **Not now**. The typed draft or link is kept. **Allow** stores the consent and
  continues the same action. **Not now** sends nothing, adds no chat message, and the next AI action asks again.
  Invalid input and **Enter manually** never ask. The window is a retro modal that shows over the assistant sheet
  and the IKEA sheet.
- **Settings status.** **Settings > AI > AI data sharing** shows the status with its date. **Review and Allow…** opens the
  window when consent is missing. The status refreshes when the AI tab appears or the tab changes.
- **Withdraw consent** in **Settings > AI > AI data sharing** (**Withdraw Permission**). Choosing "Not now" is
  stored as declined and nothing is sent. The window appears again when the user next starts an AI action, or
  from **Review and Allow…** in the same Settings group.
- **Privacy policy link.** It comes from the build setting `SCANSPACE_PRIVACY_POLICY_URL`. The default placeholder is in
  `Config/Signing.xcconfig`; override it in `Config/Local.xcconfig`, written as `https:/$()/your.site/privacy` because `//`
  starts a comment in an xcconfig. With the placeholder the app shows a bundled summary instead of a link.
- **Approximate measurements.** The note "Measurements are approximate" is in **Settings > About** and in the room's
  Rooms list.
- **Storage.** The consent is kept in `UserDefaults` under `settings.aiDataSharingConsent` (JSON, with the state, the
  text version and the date). It is not part of `AppSettings`. The API key is still only in the Keychain.

### Phase 7 design decisions

Full text: [ADR 0003](docs/adr/0003-performance-and-retro-design-system.md).

- **Measure first.** The app records spans, hitches and frame rate itself. A sample has no free-form text, for privacy.
- **Fast by default.** Rendering quality is a setting, mapped to renderer-agnostic values (`Scene3DRenderSettings`) that
  are unit-tested without a renderer.
- **Rows never decode full files.** Thumbnails are requested by a key (source, bucketed pixel size, model version);
  decoding and rendering happen off the main actor.
- **Package types take `performance: any PerformanceRecording = PerformanceMonitor.shared`.** Tests pass their own monitor
  with a fake clock.
- **One light palette.** No adaptive dark palette (it would double the bevel work for a look that never had one).
- **System navigation bar, restyled.** Hiding it would lose the back swipe and parts of VoiceOver navigation.
- **SceneKit stays.** It is soft-deprecated in the iOS 26 SDK, but the render settings are renderer-agnostic.

### Phase 7 on-disk files

Phase 7 adds one disk cache and two settings. Its other caches live in memory only and are not written anywhere:
the scan-list cache, the decoded catalog and layout files (a small LRU of four rooms), the layout symbol and plan-layout
caches, and the thumbnail memory cache. All of them are dropped on a memory warning or when the data changes.

- **`Library/Caches/` thumbnail cache.** Written atomically off the main actor and pruned once per launch. PNG files of off-screen rendered furniture thumbnails, named by a hash of the
  item's shape, colour and size and the pixel size (`<16 hex digits>-<pixels>.png`), so a name never contains text you typed.
  It is capped at 20 MB, 600 files and 90 days. It is safe to delete at any time (iOS may also clear it); thumbnails are
  rendered again when needed. Nothing in `Documents/` changes.
- **Two UserDefaults keys:** `settings.graphicsQuality` (`fast` or `nice`, default `fast`) and
  `settings.showsPerformanceOverlay` (default off). Older installs without the keys get the defaults. The API key is
  still only in the Keychain.

### Claude API

Design notes for the API client (Phases 4–5), checked against the current API with the `claude-api` skill:
[docs/claude-api-notes.md](docs/claude-api-notes.md). Key differences from the original spec: API version `2026-10-21`,
no forced `tool_choice` on the current models (use `auto` + `strict: true`), web search/fetch `_20260209`, and refusal /
`pause_turn` handling. The default model is `claude-sonnet-5-6` (`claude-opus-5-6` also works, but needs 30-day data
retention in the Anthropic organisation). `output_config.effort` is always sent (`medium` for layouts and critiques,
`low` for the IKEA import). The model is read once when a conversation starts and is not changed in the middle of it.
A turn that ends with `schema_enforcement_failed` is discarded and sent once more, then fails with "Claude's answer
didn't have the expected form"; any stop reason other than `tool_use`, `end_turn`, `stop_sequence` or `pause_turn` is an
error (its tool calls are never run). A request has 600 s; a timeout is not repeated (it was billed) and reads "Claude
took too long to answer". A 400 points to Settings (model name or organisation access). While the assistant or the IKEA
import works, the screen stays awake (a locked phone drops the connection). A model id already saved in Settings is kept
when the default changes; **Reset** returns to the default.

### API key handling

The Claude API key is stored only in the Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`: not synced,
not migrated). It is never written to UserDefaults, files or logs, and is not in the repo. A unit test checks that
saving settings never puts the key into UserDefaults. The UI only shows a masked form (`sk-ant-…WXYZ`).

### Phase 8 flow: finishes → 3D → material estimate → export

Phase 8 adds finishes to a saved room scan and turns them into a list of materials. It is implemented in the package
and the app and builds on CI. It has not been checked on a device yet.

1. **Choose finishes.** Rooms → a room → **Finishes** group → **Finishes…** opens `FinishesEditorScreen`. Each room lists
   its surfaces (wall sides, floor and, where it applies, ceiling) and the finish on each: paint, wallpaper, tile (with grout), plank flooring or
   skirting. A partition shared by two rooms appears once per room, on the side that faces that room. A wall that runs past
   several rooms appears in each of them, with the length that is beside that room.
2. **Save.** Changes are saved about 0.6 s after the last edit, and again when the app goes to the background or the
   screen closes. A failed save is shown and tried again on the next edit or flush. Typing in one field is one undo step.
   Can sizes are checkboxes, so comma decimals do not clash with list separators.
3. **See it in 3D.** The room's 3D view shows the chosen finishes at once, without moving the camera. Walls show their
   finish on the side facing their room. Ceilings sit above the room, are visible from below only and do not block taps.
   In **Fast** quality the finishes are plain colours. In **Nice** they are repeating patterns (tile, plank, wallpaper).
   Herringbone tile is drawn as brick bond, and herringbone plank as straight boards.
4. **Estimate.** Room → **Estimate…** (enabled once the finishes have loaded) opens `FinishEstimateScreen` with two tabs:
   - **By Room**: quantities per room and finish (m², metres, litres, rolls, tiles, boxes, packs), each with its basis.
   - **Shopping List**: what to buy, with packs rounded after the rooms are added up, and the cost per currency. A
     furniture switch (off by default) adds the furniture in the room to the list.
   Totals show an incomplete marker when a room or a price is missing. Assumptions and an approximate-measurement note are
   listed at the bottom.
5. **Export.** The estimate section exports a **CSV** (one table, 20 fixed columns, the first column says what each row is)
   and a **PDF** bill with a plan sheet at a true scale. A plan that does not fit one page is printed at a whole-number
   scale such as 1:229 ("fit to page"). Each export is written to its own temporary folder, and the share buttons stay
   until the estimate changes or the export is cancelled.
6. **Units.** Lengths follow the cm or mm setting. Areas are always m². Wallpaper strips and ceiling height follow the same setting.

### Phase 8 design decisions

Full text: [ADR 0005](docs/adr/0005-finishes-file-and-rounding-after-aggregation.md).

- **Own file.** Finishes live in `finishes.json`. `floorplan.json` and its schema are not changed, so rooms scanned before
  Phase 8 open unchanged. The file refers to the plan only by room id, wall id and side. Ids that match nothing are kept
  and ignored, so a re-processed scan cannot make the file unreadable.
- **Strict load, no silent overwrite.** A damaged file, or one written by a newer app version, blocks editing and saving.
  It is replaced only through the confirmed **Start Over…**, which keeps the old file aside.
- **Rounding after aggregation.** Packs are rounded once per product across all rooms, not once per room. Two rooms that
  each need 2.3 L and 1.9 L of the same paint are one shopping line, so the materials total can be higher than the sum of
  the room subtotals. Reserve rolls are not part of the product key; the largest reserve any room asks for is added once.
- **Pack choice.** The rule is: the smallest total volume that covers the need, with ties broken by fewer cans. Two
  examples in the brief disagree with this rule under the default can sizes (1 / 2.5 / 5 / 10 L), so the rule needs
  confirming before the release (see the checklist). Only `PaintCalculator.fewestCans` would change.
- **Speed.** Measuring surfaces and building the bill run off the main actor. Pairwise passes (twin walls, probes,
  feature matching) stop above 1,000,000 checks, and a face keeps at most 200 openings. Quantities above 1e9 and
  non-finite or negative sizes are rejected with a visible row, so nothing overflows.
- **Finishes in 3D without a rebuild.** `FloorPlanSceneGraph.apply(finishes:quality:)` swaps the materials of existing
  nodes. A plan update dresses the nodes it builds, so a finish change never rebuilds the plan or moves the camera.
- **Walls beside several rooms.** Each room gets the stretch of a wall side that is really beside it, with the openings cut
  to that stretch. In the sample apartment the 3.2 m deep bedroom gets 3.2 m of the 4 m partition. An end or gap of up to
  0.3 m without a room (the thickness of the next wall, scan drift) goes to its neighbours, and a stretch below 0.2 m is
  ignored. `finishes.json` is unchanged: the same wall side can have a different finish in each room.
- **Known limits.** These affect the numbers, so read them before trusting a quantity:
  - A 3D wall side has one material. When a side runs past several rooms, the 3D view shows the finish of the room beside
    its longest part (the first in plan order when equal). If that room has no finish, the side keeps its standard look.
    The estimate always uses each room's own finish.
  - Walls the scan missed are not invented. When more than 10 % of a room's outline has no wall, in gaps longer than
    0.6 m each, the editor, the estimate, the CSV and the PDF say how long that part is, and that the wall quantities are
    too low if there is a wall. The plan cannot tell a missed wall from an open-plan boundary, so both get this note.
  - Wall lengths use the wall's reference line, with no correction for thickness at corners.
  - A room without walls uses an assumed height (clamped to 1.5 to 6 m; 2.5 m when the value is not finite). The
    assumed-height note appears on its wall rows and in the bill.
  - Estimates are approximate. "(estimate)" marks the values that are still defaults with low confidence.

### Phase 8 on-disk files

- **`<scan>/finishes.json`** (in `Documents/Rooms/<UUID>/`). A JSON document with its own schema version, the finishes per
  surface and the estimate settings. It is written atomically and only after the first edit. A scan that has never been
  edited has no file, and opening a room writes nothing. After the first save, `finishes.json` is listed in `meta.files`.
  A file that fails validation (non-finite numbers, values out of range, or too many entries) is rejected as a whole
  and is not overwritten silently.
- **Export files.** CSV and PDF exports go to a temporary folder named `ScanSpace-estimate-<uuid>/` and are named
  `ScanSpace-estimate-<scan name>.csv` or `.pdf`. They are not in `Documents/`. A stale-file sweep at launch removes
  leftovers. A result that arrives after a cancel or an estimate change is deleted.
- **No new settings keys.** Graphics quality (`settings.graphicsQuality`) decides between plain colours and patterns.
- **Nothing sensitive.** No API key, no Claude request and no finish text is written to logs or the performance report.
  The report records only the span names `finishes.load`, `finishes.save`, `estimate.build`, `estimate.export` and
  `scene3d.finishes`.

---

### Phase 9 flow: correct the plan, then replan

Phase 9 lets you correct a room's plan after the scan. The scan (`floorplan.json`, `room.json`, `room.usdz`) is never
changed. Corrections are stored in `plan-edit.json`, and every view that uses the plan reads the corrected version. Implemented
in the package and the app; it builds and its tests pass in CI, but it has not run on a device yet.

1. **Open the editor.** Rooms → a room → **Edit Plan** in the 2D plan. The plan opens as **Scanned**. Tools, undo and redo
   are off, and furniture is dimmed and passive. A notice that blocks editing sits next to the Edit Plan button.
2. **Start editing.** Tap the start button. The mode banner, the tools and the property panel replace the room list.
   While a number is typed, the tools and tabs hide so the keyboard has room.
3. **Edit.**
   - Tap a wall, door, window or corner to select it. Corners have a title but no fields, and cannot be deleted.
   - Drag a selected wall or feature. It snaps to room corners, to 15° angles and, sideways, to neighbouring walls.
     A dragged feature stops at the ends of its wall.
   - Type an exact length, height, thickness, sill height or door position in the panel. A typed value is applied
     before any other command. If it is refused, the first press of a button or VoiceOver action only shows the reason.
     Leaving a field with its shown value unchanged is not an edit.
   - Set the length of a wall: neighbouring walls stay right-angled, and a wall whose end sits on another wall's middle
     carries that wall along. Twins of carried or dragged walls move too.
   - Lock a wall (only lengths from 0.05 to 100 m can be locked) to stop it being moved or deleted.
   - Add a wall with two taps. The first tap shows a start mark. A wall that runs from outline to outline splits the room;
     the new room is listed last, and the part with the outline's first corner keeps the room name and finishes.
   - Delete a wall. Rooms that a long wall separated merge. Walls between the merged rooms stay as free-standing walls.
     Leftover corners on a straight line are dropped, unless a wall still ends there.
   - Undo and redo cover each commit. **Reset** restores the scan and asks first. **Delete outer wall** and **Set Aside**
     ask before they act.
   - An edit that pushes a wall past its other end is refused with "too short". One that reverses a room outline is
     refused with "room outline invalid".
4. **Commit and replan.** A commit saves the edit (about 0.6 s after the last change, and on background) and hands the new
   plan to the layout editor and the finishes model in one step. Furniture keeps its position. Finishes move to the rooms
   that a split or merge creates, and an undo of finishes cannot drop a new room's finishes. The 3D view updates without
   moving the camera. A drag is applied on each tick but saved once, when the finger lifts.
5. **Furniture impact.** After a wall is deleted or added, the editor lists the furniture that may need checking. Placed
   items keep their stored room names; the fallback name applies only when the stored room no longer exists.
6. **Notices.** A damaged `plan-edit.json` (for example edited in the Files app) shows the scanned plan with a notice, and
   the file is left unchanged. Its **Set Aside** action moves it out of the way after confirmation. Other notices show in
   the room list, not inside the editing mode. Scanned and edited marks are told apart without colour.
7. **Estimate and export.** When a room's plan was changed, the estimate has a **Wall Works** section with **Demolished**
   and **Built** rows (wall count, length in cm or mm, area in m²) and three notes: gross area (openings not deducted),
   the correction note and the safety note. The CSV adds four quantity rows (metres and m²) and three note rows. The PDF
   plan sheet draws demolished walls as dashed outlines with a cross, new walls as hatching, and a legend above the title
   block. An unedited or only-corrected plan adds nothing to the CSV, the PDF or the layout of the sheet.
8. **Counting.** Two sides of one partition are counted once, using the longer side. Corrected walls are not counted.

### Phase 9 design decisions

- **Corrections beside the scan.** `plan-edit.json` holds the edit; the scan's `floorplan.json` and `room.json` keep their
  format and are never written. Opening a room reads the scan and the edit separately, and `CurrentPlanResolver` picks the
  plan. `CurrentFloorPlanLoader` is not used for this.
- **Package first.** The wall and topology engine (`PlanEdit/PlanWallEditor*`, `PlanTopology*`), the feature editor and
  its snapping (`PlanFeatureEditor`, `PlanEditSnapping*`) and the editor view model (`Features/PlanEdit/PlanEditorViewModel*`)
  use only Foundation, Observation and simd. The app draws the plan and handles gestures (`App/Features/PlanEdit/`).
- **Typed throws.** The engine uses `throws(PlanEditFailure)`, which needs Swift 6.0 or later (the CI step picks the newest Xcode).
- **Commit order.** Undo step, then `state` and `current`, derived values, the finishes callback, the plan callback, and
  finally the debounced save. A drag writes only `interaction`; the committed plan changes at the end of the drag.
- **Saving.** One serial write chain. The file is replaced if it is unreadable only after the user has confirmed setting
  the damaged file aside. A load that started before a save may read an older plan; `RoomDetailViewModel` drops reads that
  started before the last commit.
- **Known limits.** These are deliberate, from the brief:
  - With a length change, a wall that continues a carried wall in a straight line can turn slanted (for example a 2 x 2
    grid of rooms with shared walls), because propagation stops at one level.
  - Two parallel walls up to 0.3 m apart count as one partition, so both sides of a very shallow niche move and are deleted together.
  - A partition drawn in several pieces does not split a room. Only a single wall from outline to outline does.
  - When a dragged wall meets neighbours at different slants in one corner, each neighbour slides along its own line, so
    the room corners can separate slightly there.
  - Room corners and outline edges that belong to an ignored wall are not snap targets, since they move with the point.
  - A room corner more than 2 cm from its wall end is not joined to it and does not move with the wall.
- **Performance spans.** `planedit.load` (reading the edit), `planedit.drag` (a drag, with its tick count) and the
  hand-over span, all recorded as operations a user can feel. Connections between walls are recomputed on each drag tick,
  so the largest scan is the one to watch.

### Phase 9 on-disk files

- **`<scan>/plan-edit.json`** (in `Documents/Rooms/<UUID>/`). A JSON document with a schema version and the plan corrections.
  It is written atomically on each committed, debounced save. Viewing a room, or opening a room that has never been edited,
  writes nothing. A damaged file is shown as a notice, left unchanged, and only moved aside after confirmation.
- **`finishes.json`** keeps its Phase 8 format. After a split or merge, room ids in it are updated through its normal save.
- **`floorplan.json`, `room.json`, `room.usdz`** are unchanged. A plan that was never edited shows exactly as before.
- **Caches and reports.** Nothing new in `Library/Caches`. The performance report records the `planedit.*` span names only,
  with no room, wall or file names.

**Before the first CI run (open items).** Two spots in the kit-feature-engine files are reported as likely compile errors:
a local and a `guard let` with the same name in one scope. They are in `PlanEdit/PlanEditSnapping+Engine.swift`
(`snap(_:...)`, `let line` then `guard let line`) and `PlanEdit/PlanEditSnapping+Offset.swift` (`snapNormalOffset`,
`var best` then `guard let best`). Rename the local to, for example, `target`. Until this is fixed, the package does not build.

### Phase 10 flow: back up and restore

With a free Apple ID there is no iCloud, and deleting the app deletes every scan. A backup is one `.zip` file that you
keep somewhere else.

1. **Back up…** (Settings > Backup) counts the files and their size, then writes the archive while a progress window shows
   the work and offers **Cancel**. The screen stays awake meanwhile. When the archive is ready you choose:
   - **Save to Files…** moves it to a place you pick: On My iPhone, iCloud Drive or another provider.
   - **Share…** hands it to the share sheet (AirDrop, Mail and so on). Tap **Done** when you have finished; that deletes
     the temporary copy.
2. **Export this scan…** (the context menu of a scan in Objects or Rooms) writes the same kind of archive for one scan.
   For a room it also holds your catalog items that its layouts use (with their models and thumbnails). It never holds
   settings.
3. **Import** (Settings > Backup) picks a `.zip` in the Files app, checks it and shows what is inside (date, counts, size)
   before anything changes. Then choose:
   - **Merge** keeps everything on the device. A scan you do not have is added. A scan with the same id is replaced only
     when the copy in the archive is newer (the latest modification date of its files, to the second); on a tie yours
     stays. A scan is taken or left as a whole. Catalog items you do not have are added; an item with the same id stays as
     it is. Settings are not touched. A merge that would take the catalog over its item or size limit is refused.
   - **Replace all** (whole backups only) replaces all scans, the catalog and the carried settings with the archive's. It
     asks for confirmation and names what is lost. The current data stays in place until the archive has been extracted
     and checked completely. It is refused when the archive has scans but none of them can be read. If the archive's
     catalog cannot be read, your catalog is kept.
4. A file that iCloud Drive has not downloaded yet cannot be read. The import then stops with a message that the file could
   not be read, and nothing changes. Download the file in the Files app and try again.
5. When there is too little free space, the message gives the space needed and how much is missing.
6. **Cancel** stops an export, or the preparation of an import; your data is unchanged and the temporary files are removed.
   An import that is already moving files into place finishes or rolls back first.
7. **If the app is killed** during an import, the next launch removes the staged files (nothing had changed yet) or
   finishes the move into place (or undoes it) before any list is read. Settings are applied last, so a kill in between is
   completed at the next launch. If recovery cannot finish, Objects, Rooms and Catalog show **Close and reopen ScanSpace**,
   and Back up and Import stay disabled until it has.

**Never in a backup:** the Claude API key and your AI data-sharing consent. Object Capture's `Checkpoint/` folder,
half-written models and hidden files other than a room's layout draft are left out too. The archive is **not encrypted**:
it holds your rooms and photos in the clear, so keep it somewhere you trust.

### Backup file format

A ZIP file in which every entry is **stored** (not compressed):

```
Objects/<UUID>/...        every object scan folder
Rooms/<UUID>/...          every room scan folder: plan, layouts, draft, finishes, plan edit
Catalog/catalog.json      your furniture items
Catalog/<UUID>/model.usdz, thumbnail.jpg
settings.json             non-secret settings; whole backups only
manifest.json             always the last entry
```

`manifest.json` holds `formatVersion`, `appVersion`, `createdAt`, `scope` (`everything` or `singleScan`) and `files`: for
every other entry its `path`, `size` in bytes, `sha256` and `modifiedAt`.

```json
{
  "appVersion" : "0.1.0 (1)",
  "createdAt" : "2026-01-01T12:00:00Z",
  "files" : [
    {
      "modifiedAt" : "2026-01-01T11:59:00Z",
      "path" : "Rooms/<UUID>/floorplan.json",
      "sha256" : "<64 lower-case hex digits>",
      "size" : 2048
    }
  ],
  "formatVersion" : 1,
  "scope" : "everything"
}
```

- ZIP64 records are used only where needed: offsets beyond 4 GiB and more than 65,535 entries. A **single file** larger
  than 4 GiB minus 2 bytes (0xFFFFFFFE) is refused, on export and on import.
- Every entry is checked on import: the size and SHA-256 from the manifest, and a CRC-32 that must agree between the
  archive's directory and the entry itself. Anything the app did not write (other flags, gaps, trailing data) is refused.
- Limits: 100,000 entries, 64 GiB in total, a 64 MiB manifest, 256 KiB of settings, paths of 512 bytes, names of 255 bytes,
  8 folder levels. An export and an import each need the data's size in free space plus 200 MiB.
- **Looking inside on a Mac:** double-click the file, or run `unzip -l <file>.zip` to list it. Finder shows 1 January 1980
  for every file; the real dates are in `manifest.json`.
- **A re-zipped archive is refused.** If you unpack a backup and zip it again, the Mac compresses it and adds `__MACOSX`
  entries; the app accepts only what it wrote itself. Keep the original file.

### Phase 10 flow: AR try-on

**Try in AR…** on a room opens a full-screen camera view. It needs a real iPhone or iPad with ARKit; in the Simulator and
on unsupported devices the screen says that AR try-on is not available, and the 2D and 3D views still work. If camera
access has not been granted, the screen asks for it; when access is denied it shows a message with a way to Settings.
Closing the screen turns the camera off. Nothing from the camera is stored or sent.

The screen first asks you to move the phone until the floor is found. Then:

- **Place an item.** Choose an item, aim the reticle at the floor and tap it. The item stands there at its true size.
- **Whole layout.** The open layout is laid over the real room. Mark two floor corners that the small plan highlights
  (suggested: both ends of the longest wall), or one corner and a point along a wall that leaves it. The corners can be
  marked in either order; a room picker appears when the layout has several rooms. If the distance between the marks
  differs from the plan by more than 10 cm, or the two marks differ in height by more than 10 cm, a warning shows both
  distances and offers **Mark again**. Then **nudge** and **turn** move the whole layout.
- **Moving items.** One finger drags the selected item along its own height, so it does not climb onto a table; two
  fingers turn it. The buttons do the same. Pinching does nothing. Locked items stay where they are. Items can also be
  picked in the **Selected item** list.
- **Occlusion** (LiDAR only) lets real objects hide virtual furniture. It can be switched off, and it is dropped by itself
  when the phone gets hot; the screen says why. Changing it does not move any item.
- **Apply to layout** writes the moved positions back as one edit, so one **Undo** in the editor reverts them. If nothing
  was moved, nothing is recorded. Leaving without applying changes nothing.
- **Photo** takes a picture of the view without the outline and floor marks, and shows it with **Share**, **Save Image** and
  **Discard**. Nothing is saved unless you save or send it. "Save Image" asks once for permission to add photos to your
  library; if you decline, the app keeps running.
- If tracking stays in **relocalizing** for a long time, close the screen and open it again. After the app has been in the
  background, the room is found again when you return; items stay where they were in the room.

Positions and distances are approximate. Check important dimensions with a tape measure.

### Phase 10 design decisions

- **Backup** ([ADR 0007](docs/adr/0007-backup-archive-and-import-safety.md)): our own stored-only ZIP writer and reader, a
  manifest with SHA-256 checksums, strict refusal of anything the app did not write, and imports that are staged,
  journaled and renamed into place.
- **AR try-on** ([ADR 0008](docs/adr/0008-ar-try-on-manual-alignment.md)): manual alignment from two marks, no saved
  `ARWorldMap`, one placement-to-pose mapping (`FurniturePose3D`) for the 3D and AR views, ARKit and RealityKit only in
  `App/Platform/AR`, and no camera frames stored or sent.
- Phase 10 adds no third-party dependency.

### Phase 10 on-disk files

- **`Library/Application Support/Backup/import-journal.json`**: exists only while an import is being committed, or while
  recovery of an interrupted one is pending. It is flushed to disk before the first file moves.
- **`Library/Application Support/Backup/import-<UUID>/`**: the staging folder of an import; removed afterwards.
- **`tmp/BackupExport-<UUID>/`**: the archive being exported; removed after it was handed over, or at a later launch.
- Nothing new in `Documents`, with one rare exception: **`Documents/Recovered/<import id>/`** holds files that were
  written where an interrupted import still had to put data back. They are set aside there instead of being deleted;
  move what you need back with the Files app and delete the folder. Until it is resolved, no new import can start.
- The AR try-on stores nothing: no camera frames, no world map and no photo unless you save or send it.


---

## How to test on a device

### Phase 1 checklist

Install on the iPhone 17 Pro (see *Setup*), then:

- [ ] The app launches, shows three tabs (Objects, Rooms, Settings) and the custom icon.
- [ ] Objects and Rooms show an empty state with a **New scan** button.
- [ ] **New scan** (button or **+**) on the iPhone 17 Pro shows "Coming soon / this device supports …".
      In the Simulator it shows the friendly "isn't available … needs LiDAR" message.
- [ ] Debug build: **⋯ → Add sample scan (debug)** adds an entry. Long-press → **Rename** (an empty name can't be
      saved) and swipe → **Delete** both work and persist after force-quitting the app.
- [ ] Files app → On My iPhone → **ScanSpace** shows `Objects/` and `Rooms/`, and each sample scan is a `<UUID>`
      folder with `meta.json`.
- [ ] Delete a scan folder in the Files app, then return to ScanSpace: the list updates (on foreground or
      pull-to-refresh).
- [ ] Settings: paste an API key → **Save key** → status shows `sk-ant-…XXXX`. Force-quit and relaunch: still set.
      **Remove key** asks for confirmation and clears it.
- [ ] Settings: the model defaults to `claude-sonnet-5-6`. Change it, leave the field and relaunch: it persists.
      Clear it: it resets to the default. **Reset** button appears only for a non-default model.
- [ ] Settings: switch units cm ↔ mm. The choice persists after relaunch.
- [ ] (Optional) Delete and reinstall the app: the API key may survive because Keychain items persist across reinstalls
      on iOS. Use **Remove key** before deleting the app if you want it gone.

### Phase 2 checklist (iPhone 17 Pro)

Work through these on a LiDAR iPhone with a real object. Items marked *Simulator* also run in the Simulator.

#### Capture

- [ ] Objects → **New scan** opens the full-screen flow. The camera view appears with "Point at the object, then tap Continue."
      Tap **Continue**: the bounding box appears and "Fit the box…" shows. **Reset box** and **Start capture** work.
- [ ] During capture a single feedback hint appears (move closer, slow down, more light) and holds for at least 1 s; the "Pass 1 of 3" label shows.
- [ ] After one full circle, the "Scan pass complete" prompt appears. **Flip object** returns to box detection (the session
      really reaches `.ready`) and the label shows pass 2. **Continue without flipping** keeps capturing with no extra Continue tap.
- [ ] On pass 3 the prompt shows only **Finish**. Finish shows "Saving images…" and `onCompleted` fires once.
      `Images/` holds HEIC files, `Checkpoint/` exists (it is deleted again once the model is built), and `meta.json` lists
      `Images` and `Checkpoint`.
- [ ] **Cancel** before capture closes at once and the scan folder is gone. **Cancel** during capture asks
      "Discard this scan?". **Discard** deletes the folder; **Keep scanning** resumes.
- [ ] Force a failure (cover the camera or background the app mid-capture). The "Capture failed" alert appears.
      **Keep images** keeps the folder; **Discard scan** deletes it.
- [ ] The screen does not auto-lock during capture, and auto-lock works again after leaving.
- [ ] Non-LiDAR iPhone and *Simulator*: "Object Capture isn't available" with a **Close** button (also in the SwiftUI preview).

#### Reconstruction

- [ ] **Create 3D model** with *Reduced* on a captured scan: the progress bar moves with a percentage, and "About N min left"
      appears once the session estimates it. At the end `model.usdz` and `thumbnail.jpg` are in the scan folder (check in Files),
      and the caller gets the synced meta with `thumbnailFile = thumbnail.jpg`.
- [ ] Thumbnail from a 48 MP HEIC is upright (photo orientation applied), about 512 px on its longest edge, and shows in the list.
- [ ] The Detail row shows *Reduced* (no picker): *Medium* is not available on iOS.
      In both cases the **Try again** button and the footer hint about *Reduced* appear.
- [ ] **Cancel** mid-run: the screen closes right away, CPU and GPU use drop, `Images/` is intact, and you can start again later.
- [ ] The screen stays awake during reconstruction and auto-lock returns after it finishes or is cancelled.
      The sheet cannot be swiped down while running.
- [ ] Re-run on a scan whose `model.usdz` already exists: the old file is replaced and the new model loads.
- [ ] A scan with photos but no model shows **Create 3D model**. Completion closes the cover and the viewer loads the new model.
      A scan without photos shows "No model yet".
- [ ] After `onCompleted`, the reconstruction session starts without errors (the capture session is already released) and memory drops.
- [ ] Cancelling reconstruction returns the scan, which appears in the list and can be opened.

#### Viewer

- [ ] Open a scan with `model.usdz`: the model fills about 55 % of the screen height. Drag orbits around the model centre,
      pinch zooms, two fingers pan, and the camera frames the whole model from the front, slightly above.
- [ ] Load a real Object Capture `model.usdz` with `ModelIOMeshLoader`: the size is right in metres, the model is +Y up,
      and no parts are missing (submeshes and nested transforms applied).
- [ ] The W × D × H row shows a sensible size in the unit from Settings. Switch cm/mm in Settings, reopen the scan and confirm it updates.
- [ ] Open a large USDZ: the UI does not stall noticeably (`SCNScene(url:)` runs on the main actor).
- [ ] Debug build: **Preview sample cube (debug)** appears and the cube renders.
- [ ] *Simulator* (debug): **⋯ → Add sample scan (debug)** → open the scan → **Preview sample cube (debug)** shows the cube.

#### Export

- [ ] Export sheet: pick STL or OBJ, change the scale and the flat base. The printed-size preview updates.
- [ ] After **Export**, **Share** offers the right file name (for example `Name-150pct-flat.stl`). The file is in Files under the scan's
      `exports/` folder, and `meta.files` lists `exports`.
- [ ] Export STL at 100 % with no flat base. Open it in Bambu Studio, PrusaSlicer, Cura or Bambu Handy: it sits upright (+Z up)
      on the bed, is in millimetres, matches the preview size, and the slicer reports no flipped normals.
- [ ] Export STL and OBJ at 50 % and 200 %: the sizes the slicer shows match `PreparedExport.sizeMillimetres`.
- [ ] Flat base on a closed scan at a few mm: the bottom is flat and closed, and `FlatBaseResult` is fully capped.
      For a mug-like object the inside stays open (a ring-shaped cap). Note how long the cut takes on a medium-detail mesh.
- [ ] Flat base on a scan with holes near the cut: `openLoops > 0`, the UI shows the open-base warning, and there is no crash.
- [ ] Flat base on a scan that is not watertight: the open-base warning appears when the cap fails.
- [ ] Re-exporting overwrites the file atomically. Exports land in `Documents/Objects/<id>/exports/` and are visible in the Files app.

#### Navigation and Rooms

- [ ] Completing capture moves to reconstruction without a camera or session conflict.
- [ ] Cancelling during capture dismisses the cover and leaves the list unchanged.
- [ ] Tapping an object row pushes `ObjectDetailScreen`. After rename or export, returning to the list shows the updated name or thumbnail.
- [ ] Rooms rows are not tappable. **New scan** on Rooms shows the availability sheet with the room-only RoomPlan message.
- [ ] *Simulator*: **New scan** on Objects shows the unsupported message. The debug sample scan opens the detail screen.

#### Accessibility

- [ ] VoiceOver: the **Scale** slider announces a percent value, the **Base height** slider announces millimetres,
      the viewer reads as an image with its hint, and the export-finished announcement plays.

### Phase 3 — Room scanning checklist

Work through these on an iPhone 17 Pro (LiDAR). CI on macOS must be green first. The sample apartment can be checked in the
Simulator with the DEBUG **Load sample apartment** action.

#### Single room

- [ ] Rooms → **New scan** opens the capture screen with the camera view and no room counts yet.
- [ ] Scan one room, tap **Done**: "Room 1 captured" appears with the object and opening counts.
- [ ] Tap **Finish**: "Saving room…" shows, then the screen closes and the new scan appears in the Rooms list.
- [ ] In Files, `Documents/Rooms/<uuid>/` holds `meta.json`, `room.usdz`, `room.json` and `floorplan.json`, and no
      `room.partial.usdz`. `meta.files` lists the three files.
- [ ] Open the scan: the 2D plan shows the room outline, walls, door swings, window cut-outs and the area in m².
- [ ] The 3D view shows the same walls, openings and objects as the 2D plan, with objects in the same rotation.
- [ ] **View scanned model (USDZ)** opens `room.usdz`. A broken model shows the error state.

#### Multiple rooms and shared walls

- [ ] Scan room 1, then **Add another room**, walk into room 2, tap **Done**, then **Finish**: "Merging rooms…" appears.
- [ ] In the 3D model, both rooms are aligned in one coordinate system.
- [ ] Check how a wall or door shared by both rooms appears in `room.json` (duplicate identifiers or separate surfaces) and
      whether the 2D plan shows doubled walls.
- [ ] Check that each room outline is correct. If shared walls have no `roomID`, the outline falls back to the floor
      surface or the bounding box; note which rooms fall back.
- [ ] The room list shows one row per room with its area, plus a **Total** row.
- [ ] Section labels from RoomPlan ("Kitchen", "Bedroom", …) appear as room names, or the rooms are named "Room N".

#### Capture controls and failure paths

- [ ] **Cancel** before any room closes at once. **Cancel** after a room asks "Discard this scan?". In both cases nothing
      appears in `Documents/Rooms` and the camera stops (no green camera indicator).
- [ ] **Add another room** after the first room starts tracking again without new coaching, and the previous room's result
      is cleared from the view.
- [ ] Cover the camera or move too fast until RoomPlan fails: "Try again" appears, and **Finish** appears only when an
      earlier room exists.
- [ ] Force an export failure (for example, with nearly full storage): the alert offers **Try again** / **Discard**, the
      partial folder is removed, and **Try again** creates a new scan.
- [ ] Background the app mid-scan: "Scanning paused" appears. Continue resumes the same room; Finish saves the rooms captured so far.
      Dismissing the screen still cancels. If RoomPlan ended the room while the app was away, the screen asks you to rescan that room.
- [ ] Dismiss the screen during "Merging rooms…": the save still completes and the scan appears in the list.
- [ ] The screen does not auto-lock during the scan, and auto-lock works again after leaving.

#### 2D and 3D viewers

- [ ] Door swing arcs are quarter circles from the closed leaf to the open position, into the room. A 270° arc means the
      arc direction is wrong (see `PlanLayout.doorArc`).
- [ ] Window and opening cut-outs leave no hairline seams. Corners close cleanly in 2D and 3D.
- [ ] Dimension labels do not cover door arcs, and room labels do not collide with object labels.
- [ ] At the largest Dynamic Type size, labels disappear rather than shrinking or overlapping, and the plan stays on screen.
- [ ] Light and dark appearance: the room fill and labels are readable (since Phase 7 the app always draws its light palette).
- [ ] In 3D, the television hangs at about 0.6 m on the south wall of the sample apartment, and the orange door leaf fills
      the gap on the right wall.
- [ ] 3D camera opens at about 45° from above, shows the whole plan, and the reset, zoom and rotate controls do not jump.
      Orbit turns around the plan's centre. With Reduce Motion on, there is no inertia.
- [ ] **Hide scanned furniture** hides and shows the objects without a rebuild or camera jump.
- [ ] Settings → switch cm ↔ mm: the 2D labels update.
- [ ] Performance: scene build and frame rate with a large multi-room scan are acceptable (the build runs on the main actor).

#### Accessibility and deletion

- [ ] VoiceOver: controls are reached before the camera view, and "Room N captured", "Merging rooms…" and "Room scan
      saved" are announced.
- [ ] VoiceOver on the plan: "Floor plan" is announced with its summary, and each item can be swiped to.
- [ ] VoiceOver on the 3D view: it is one element with an adjustable rotate action. Room rows read name and area.
- [ ] Delete a room scan from the list: the confirmation mentions the floor plan, and the folder is removed.

---

## Phase 4 — Furniture catalog and manual layout checklist

Work through these on an iPhone 17 Pro. CI on macOS must be green first. The catalog and layout screens also run in
the Simulator, but the model import and the camera checks need the device.

#### Catalog

- [ ] Catalog tab shows generic items, 44 IKEA starter items with the disclaimer, and **My furniture**.
- [ ] Search matches case-insensitively, ignores accents, requires every word, and finds an IKEA item by its article number without dots.
- [ ] In the Files app, delete `catalog.json` (with the app open, then relaunch): the app opens with built-in items only.
- [ ] Damage one item in `catalog.json`, or add a model path such as `../x`: the app still opens and drops only the bad item.
- [ ] Remove `ikea_catalog.json` from the build (or test on a build without it): the catalog still opens with generic items only.
- [ ] New custom item: decimal input works with the pt-PT keyboard in both cm and mm. 1200 mm saves as exactly 120 cm.
- [ ] Edit a built-in item, save, then **Reset to default** restores it. **Delete** works for a user item and persists after relaunch.

#### IKEA import (needs a Claude API key)

- [ ] A KIVIK or BILLY product link from ikea.com/pt: one request, correct cm sizes and EUR price. The draft is unverified.
- [ ] Add by article number only (web search path) fills the draft.
- [ ] A non-IKEA link, an `http` link and an article number with 7 digits are rejected before any request.
- [ ] An invalid key shows "Invalid API key: check Settings". No key shows the Settings prompt.
- [ ] A bogus model name in Settings shows "Model … not found".
- [ ] Airplane mode shows "No network connection" after two quick retries.
- [ ] A dead ikea.com product URL shows "The product page couldn't be opened". **Enter manually** still works.
- [ ] Cancel while loading stops the request with no error alert.

#### 3D models

- [ ] Attach a textured USDZ from Object Capture: textures survive, the item sits on the floor at its size, and the front faces the item's front.
- [ ] Attach a Z-up USDZ and an OBJ with `.mtl` and textures: orientation and materials are right.
- [ ] Attach a GLB with textures. A Draco GLB shows the clear error message.
- [ ] A heavy model (over 100k triangles) imports as one colour, within budget, at the exact size, and the screen says it was simplified.
- [ ] **Rotate upright** cycles through all six axes; the preview, measured size and stored model agree.
- [ ] Attach to a built-in item (it becomes an override) and to a user item: the catalog thumbnail and model update.
- [ ] Cancel the import sheet mid-build: no `<id>/` folder is left behind and no `.tmp` file remains.
- [ ] Interrupt a model replacement: the old model survives.
- [ ] Memory and time stay reasonable for a 100 MB model and a 1–5 M triangle source (no main-thread stall in the import).
- [ ] Open a scan with `model.usdz` → **Use as furniture**: the size matches the model, the item appears under My furniture, and the confirmation alert shows.
- [ ] Imported model looks right in the detail screen viewer and in the thumbnail (framing and lighting).

#### Layouts (room detail)

- [ ] Opening a room without layouts writes nothing in `Documents/Rooms/<id>/`.
- [ ] **Layout** manager: create, rename (including a case-only change, e.g. `kitchen` → `Kitchen`), duplicate and delete with confirmation.
- [ ] Names with emoji, `/` or `:` are accepted or refused with a clear message. A name already in use is refused as you type.
- [ ] `Documents/Rooms/<id>/layouts/` holds one `.json` per layout, and `meta.json` lists `layouts` after the first save.
- [ ] Add an item from the catalog picker: it appears on the plan and in **Placed furniture**.
- [ ] Drag a selected item on the 2D plan: it follows the finger without drifting and stops at the plan edge plus 0.5 m. A drag on empty floor does nothing.
- [ ] Two-finger rotation snaps to Free, 15° and 90°, and turns in the same direction as the fingers.
- [ ] Rotate left/right, the four nudges and delete work from the controls. Controls are at least 44 pt and do not overlap at large Dynamic Type sizes.
- [ ] Labels show only where they fit. Item colours are readable (the app always draws its light palette since Phase 7).
- [ ] 3D: moving or rotating an item in 2D or with the buttons updates the 3D view without a camera jump. A multi-part USDZ fits its catalog size.
- [ ] Remove a catalog item that is placed in a layout: it shows as missing, and **Remove** / **Remove all missing items** clear it.
- [ ] IKEA total shows one row per currency, and "n items without a price" for the rest.
- [ ] Detected furniture: **Add to my furniture** adds the item to My furniture, and the row then shows the checkmark.
- [ ] Fast successive edits, then force-quit: the last edit is saved and no older state overwrites it.

#### Accessibility

- [ ] VoiceOver: each catalog row reads as one element with size and price; the Unverified badge is announced.
- [ ] VoiceOver on the plan: each placed item can be swiped to, swipe up or down rotates it, and the Move and Delete actions work.
- [ ] Plan and list rows read size, angle and room. Controls are reachable and at least 44 pt at accessibility text sizes.
- [ ] The AR row opens the try-on (Phase 10; see its checklist).

---

## Phase 5 — AI layout assistant checklist

Work through these on an iPhone 17 Pro with a Claude API key set in Settings. CI on macOS must be green first.

#### Assistant basics

- [ ] Room → Layout → **AI assistant** opens the chat sheet; the sheet has medium and large detents.
- [ ] With no API key, the failure bubble says to check the key in Settings. With an invalid key it also shows the Settings hint.
- [ ] A Russian request gets a Russian summary and reasons. Rotation and the `front` hint ("+y", "-x") match the preview:
      rotation is counter-clockwise on the drawn plan (y points down).
- [ ] The progress line moves through its steps. **Cancel** stops the request mid-round and clears the line at once.
- [ ] VoiceOver reads the progress line, the proposal and critique arrivals, and the notices. Each bubble is one element.
- [ ] Dynamic Type at accessibility sizes: buttons stack vertically and nothing is truncated.

#### Proposal and validation

- [ ] A request on a scanned L-shaped apartment gets a proposal within the fix-loop limits; the validator takes well under
      100 ms for that room, with the grid capped at 250k cells.
- [ ] Validation of a large multi-room scan does not freeze the UI (it runs off the main actor).
- [ ] An empty layout on a real scan gives no violations: corner doors, narrow corridors and bathrooms, and scanned doors
      slightly off the room outline. If false door or item violations appear, tune the 0.15 m tolerance and the empty-room door filter.
- [ ] The 2D preview highlights overlap areas, door sectors, access strips and the band across a too-narrow gap, and the
      3D view shows the red boxes.
- [ ] Beds with nightstands beside them: expect access warnings, because the 0.6 m strip along each long side must be clear.
- [ ] The problem list reads the right number remaining, and item descriptions give `(x, y)` in metres and the rotation in degrees.
- [ ] The request is sent once per fix round with no 400 errors from the strict schema, and the second round accepts the
      thinking blocks and several tool results in one message.
- [ ] Send the same room twice within five minutes: `cache_read_input_tokens` is above 0 on the second request. If it is 0,
      the stable context is not byte-identical or is below the minimum cacheable size.
- [ ] A catalog near 300 items keeps the prompt to a reasonable size and cost.

#### Review and apply

- [ ] **Accept** on a non-empty layout shows the Replace dialog; nothing changes until Replace is tapped.
- [ ] After Replace, the layout picker and manager are disabled, and the banner offers Save, Save as new… and Discard.
- [ ] Save writes one new `.json` under `Documents/Rooms/<id>/layouts/` (check in Files) and `meta.json` lists `layouts`.
- [ ] Discard and Save both ask for confirmation when the stored layout has items; Discard leaves the stored layout unchanged.
- [ ] **Save as new…** creates a second layout and leaves the stored one unchanged.
- [ ] **Tweak manually**: edit, quit, relaunch. The stored layout is unchanged and autosave works again after the draft is saved.
- [ ] **Reject** closes the preview with nothing written.
- [ ] **Critique my layout** returns a review and changes no placements.

#### Settings and settings persistence

- [ ] Layout checks: the steppers show cm or mm correctly and stay within their ranges.
- [ ] Turning a check off skips it on the next proposal; **Reset to defaults** restores the defaults.
- [ ] Validator settings survive a relaunch.
- [ ] The API key never appears in logs or in Files; the key shows only masked (`sk-ant-…WXYZ`).

---

## Phase 6 — Quality and speed checklist

Work through these on an iPhone 17 Pro. CI on macOS must be green first (it is the first compile and test run for Phase 6).
Swift tests run with `swift test --package-path Packages/ScanSpaceKit`; the hosted node-builder tests run in `ScanSpaceTests`.

#### Parametric furniture models

- [ ] Look at each starter IKEA item in 3D, in thumbnails and in the 2D plan: sofas, FRIHETEN, POÄNG, MALM and BRIMNES beds,
      PAX 100/150/200, MALM and HEMNES chests, BILLY, KALLAX 2×2/2×4/4×4, LACK, BESTÅ, MICKE/BEKANT, MARKUS, cribs. They look
      plausible, no part pokes outside the selection box, and the front faces the right way for each of the four fronts.
- [ ] Back cushions and chair backs render without gaps or z-fighting. The washer's glass door faces forward.
- [ ] The office chair's five-arm base and the lamp's cone shade look right in the 3D layout view.
- [ ] Changing an item's colour recolours the main part (fabric, panel, wood or bedding); cushions stay a little lighter.
- [ ] A custom item at 1 cm and one at 1000 cm both render without glitches.
- [ ] Scrolling the catalog with all 55 items is smooth (at most 80 parts per model; the crib has the most, about 60).
- [ ] The 2D symbol matches the 3D front: rotate an asymmetric item (sofa) by 30°, 90° and 200°. The back lines up with the thicker
      front edge and stays inside the outline.

#### 3D layout view

- [ ] Furniture shapes show in the 3D view with the right colours next to the 2D plan; shadows are soft in **Nice** (simple in **Fast**); rugs do not z-fight.
- [ ] An item with an attached USDZ shows its procedural shape first, then swaps to the model without the camera moving.
- [ ] **Top** fits the whole plan; **Walk-through** stands inside the largest room; **Perspective** (Reset) returns and is highlighted.
      Presets animate, or jump at once with Reduce Motion on.
- [ ] **Walls** cut-away fades only the walls facing the camera while orbiting, and keeps up. See-through and solid work;
      switching mode does not reset the view.
- [ ] Tapping an item selects it and draws the outline; tapping the floor clears the selection; taps pass through faded walls.
- [ ] Frame rate stays at 60 fps or above (120 on ProMotion) in **Nice** (soft shadows and SSAO). If it drops, switch
      to **Fast** in Settings.
- [ ] `ModelViewer` opens a large USDZ without a main-thread stall.

#### Layout editor (2D)

- [ ] Drag on a full apartment: it stays smooth at 120 Hz, with no form or list flicker.
- [ ] Snap feel: a wall, an L-shaped room corner, a diagonal wall with a 45° item, and alignment with nearby items. Check the guides
      (walls solid, furniture dashed).
- [ ] Wall distances update while dragging and read 0 when flush.
- [ ] Live overlap highlight appears during the drag. A TV on a TV unit is not flagged.
- [ ] Undo and redo after drag, rotate, nudge, duplicate, lock and delete. Undo inside an AI draft works. History clears after
      switching layouts.
- [ ] A locked item can still be selected, unlocked and duplicated; it cannot be moved, turned or deleted.
- [ ] Ten quick nudges, then leave the screen or switch layouts: the final position is saved.
- [ ] The problems line and the validation report update after an edit; tapping the line selects the item.
- [ ] Two-finger rotation right after a drag starts: the drag is cancelled and the rotation works. Clockwise fingers turn the
      item clockwise (if not, see the NOTE in `LayoutPlanEditorView.rotateGesture`).
- [ ] With `.drawingGroup()` on the static plan, labels stay crisp and the drag stays smooth. If labels look soft, remove it.
- [ ] Haptics: one light tick when a guide first appears and one when a collision starts, not on every frame.
- [ ] VoiceOver: the Actions rotor offers Duplicate and Lock/Unlock, and the lock is announced.

#### Scanning and clean-up

- [ ] Scan a rectangular room and an L-shaped room: walls look square, corners are closed, and nothing jumps.
- [ ] Scan two rooms that share a door: the door appears once.
- [ ] Scan an open-plan boundary: in 3D there is no thin strip of wall below or beside the opening.
- [ ] A sofa against a wall is parallel to it; furniture in the middle of a room keeps its angle.
- [ ] A long wall more than 3° off, or a diagonal wall, keeps its direction.
- [ ] Doors and windows stay inside their walls after the clean-up.
- [ ] Object capture: the photo count badge updates. If the session reports no limit, the badge shows only "N photos".
- [ ] Cover the camera: "Tracking lost" appears; uncover it and it clears.
- [ ] "Enough photos of this side" and "Can't find the object" appear when they should.
- [ ] A hint never changes more than about once a second, and VoiceOver does not announce more often than every 2 s.
- [ ] Below 20 photos, the warning shows next to **Finish**, and **Finish** still works.
- [ ] Reconstruction shows its steps (Aligning photos, Building mesh, Texturing) and "N photos could not be used". The
      **Low-texture object** switch makes a difference on a plain white object.
- [ ] RoomPlan's own coaching still appears with the instruction banner set; the banner reacts when you get close to a wall,
      move fast or dim the lights. Counts update while scanning; tips disappear once a wall is found.
- [ ] Background the app mid-room: "Scanning paused" appears. **Continue** resumes the same room; **Finish** saves earlier rooms.
      If RoomPlan ended the room while the app was away, the rescan message appears.
- [ ] A session error with no view callback becomes a failed room after about 2 s, and is reported only once.
- [ ] A multi-room merge still lines up, and exporting does not freeze the screen.

## Phase 7 — Performance overhaul and Windows 98 style UI checklist

Run this on an iPhone 17 Pro, after CI on macOS is green (CI is the first compile of Phase 7). Use the **ScanSpace Release**
scheme for the speed checks (Debug builds are several times slower). Turn on the performance overlay in
**Settings > Diagnostics** first, and copy a report at the end.

#### Speed

- [ ] Cold launch: the first screen appears without a long blank wait. The report lists `app.launch`, with a plausible value
      on a cold start and on a prewarmed one.
- [ ] Taskbar at 402 pt width: the labelled buttons fit; at which Dynamic Type size they drop to labels-only, then to icons.
- [ ] Taskbar Menu: it opens a list above the bar, pushes content up while open, closes on selection, and the VoiceOver
      escape gesture closes it.
- [ ] Switch between sections and back: each section keeps its navigation path, and a section you have not opened yet does not load.
- [ ] Clock on the taskbar shows the right time in your 12 or 24-hour format and changes at the minute boundary.
- [ ] Scan list with many scans: scrolling stays smooth, with no hitches counted while you scroll, and thumbnails fill in
      without the rows jumping.
- [ ] Pull back to the list after opening a scan: it appears at once and does not flicker.
- [ ] Open a room: the plan appears quickly (`room.open` in the report is well under a second for a normal room).
- [ ] 2D plan: drag a piece of furniture; it follows the finger at the display's full rate and the overlay shows no hitch.
- [ ] Switch to 3D with **Graphics quality = Fast**: the view opens quickly and orbiting stays near 60 fps.
- [ ] Switch **Graphics quality** to **Nice** and open 3D again: the look changes (soft shadows, rounder furniture), and you can
      see the frame rate cost in the overlay. Switch back to **Fast**.
- [ ] A room with more than 24 items in **Fast**: furniture is drawn as low-detail models (recognisable shapes, not boxes),
      and the view stays smooth. Plain boxes appear only above 150 items.
- [ ] Catalog with many items: scrolling is smooth, and typing in the search field does not stutter.
- [ ] Thumbnails of furniture without a model appear, and are instant the second time you open the screen.
- [ ] Scan list: rename, delete and pull-to-refresh work; the status bar counts ("N objects" / "N rooms") are right.
- [ ] Add or delete a scan folder in the Files app, then reopen the list: it shows the change. Edit a scan's `meta.json` in
      Files: it shows on the next refresh.
- [ ] Catalog search stays smooth with the IKEA catalog; typing is applied after a short pause and at once on the keyboard's
      Search key. Editing `catalog.json` in Files takes effect.
- [ ] Layout drag: one save, shown as a single `.layoutSave` in the overlay. Switching layouts does not stall. A layout
      resize keeps the old plan on screen until the new one appears.
- [ ] Reconstruction progress updates about 4 times a second and still ends at 100 %. Leaving mid-reconstruction causes no late update.
- [ ] Object detail with a large mesh: the screen does not freeze while it loads; leaving during the load causes no late
      update. The export share sheet still works.
- [ ] Assistant: a new message scrolls to the bottom once, with no jump; a progress change does not flicker the list. The
      overlay shows `.aiRoundTrip` and `.aiProposal`, and no key or message text appears in the overlay, the report or Console.
- [ ] Send a memory warning (Xcode: Debug > Simulate Memory Warning, or open many large models): the app keeps working and
      thumbnails reload.
- [ ] Opening a 3D view in **Fast** and then leaving it frees the scene (memory drops in Instruments); switching back works.

#### Overlay and report

- [ ] **Settings > Diagnostics > Show performance overlay** turns the panel on and off at once, and it stays on across screens and after a relaunch.
- [ ] The overlay sits top right, below the navigation bar, and does not cover the Catalog "+" and filter buttons. Its
      close button works, and the FPS figure is plausible with it on.
- [ ] FPS, last hitch and the slowest operations update; turning the overlay off stops the frame-rate measurement.
- [ ] **Copy performance report** puts text on the clipboard with no paste prompt. Paste it somewhere: it says Release (or Debug
      with a warning), the device and the graphics quality, and lists operations. It has no scan names, paths or API key.

#### Restyled screens

- [ ] Every screen looks like the design: scan list, new object scan, object capture, reconstruction, object detail and
      export sheet, room capture, room detail, layout manager, catalog, picker, item detail, item editor, IKEA import,
      model attach, assistant sheet and proposal preview, Settings, and the design gallery.
- [ ] Alerts and confirmations (delete, capture failed, discard layout, Remove key, Stop reconstruction, Cancel capture) appear
      as retro message boxes, and every button works. They appear at once over a plain dim, without a slide-up animation.
- [ ] Buttons show a pressed state; checkboxes, radio buttons, the stepper, the slider and the tab strip all work by touch.
- [ ] Settings tabs (General, AI, Layout checks, Diagnostics, About) join the page with no seam or double line at 3x; the
      selected tab hides the page's top line.
- [ ] Settings > About > Design gallery opens and shows every component, including at accessibility text sizes.
- [ ] Copy performance report: a confirmation appears in the Settings status bar.
- [ ] Object capture and room capture panels are legible over bright and dark camera scenes; the room instruction banner
      (yellow, with border) is readable over video.
- [ ] Thumbnails: a swatch shows first, then the image; replacing a model's thumbnail refreshes its catalog row.

#### Accessibility

- [ ] VoiceOver: every screen reads in a sensible order; buttons, checkboxes and radio buttons announce their state; message
      boxes are read and focus moves into them; the taskbar buttons announce the selected trait; the performance overlay
      reads as one summary; the earlier labels, hints and custom actions (for example Duplicate and
      Lock on layout items) are unchanged.
- [ ] Largest Dynamic Type (Accessibility sizes): nothing is cut off or overlaps on Settings, the catalog, the item editor and
      a message box; the screens scroll instead.
- [ ] Reduce Motion on: no animation plays anywhere.
- [ ] System dark appearance on: the app still draws its light-grey palette and stays readable, and the share sheet and file
      picker do not clash with it.
- [ ] Bold Text and Increase Contrast: text stays readable and nothing is hidden.

## Phase 7.1 — Polish pass for performance and the retro UI checklist

Run this on an iPhone 17 Pro after CI on macOS is green. Use the **ScanSpace Release** scheme for the speed checks.
Turn on the performance overlay in **Settings > Diagnostics** first, and copy a report at the end.

- [ ] Every pushed screen has a navy title bar with a readable white title (scan list, room detail, layout manager, catalog,
      item detail, Settings and the others).
- [ ] The back button looks raised (grey, with a black arrow); swipe from the left edge still goes back.
- [ ] VoiceOver reads the back button as "Back" and each screen's title as a heading.
- [ ] Toolbar buttons (catalog "+" and filter, layout manager, room detail) are legible and easy to tap.
- [ ] A room with 30 items in **Fast** quality shows recognisable furniture (tables, chairs, sofas), not boxes.
- [ ] With an unsaved AI proposal in the layout editor, kill and relaunch the app, then open the room: the prompt
      **Restore unsaved AI proposal?** appears. **Restore** brings the draft back. Repeat and choose **Discard**: the
      draft is removed and the prompt does not return.
- [ ] Change the snap settings in the layout editor, kill and relaunch the app: the same snap settings are active.
- [ ] Message boxes (delete, discard layout, Stop reconstruction) appear at once, with no slide.
- [ ] Copy the performance report: it has the app version and build, Debug or Release, graphics quality, device model,
      iOS version and an `Items:` line, and it has no scan, room or furniture names, no paths and no API key.
- [ ] Drag a piece in the 2D layout editor: it follows the finger, and the overlay shows no hitch.
- [ ] Save, apply or discard a draft: no `.layout-draft.json` is left. In the Files app the draft is hidden, `meta.json` does not
      list it, and the scan list is unchanged.
- [ ] Edit an AI proposal, then background the app: the draft is written (the app flushes autosave on background).
- [ ] With 25 to 150 items in **Fast** (61 to 300 in **Nice**), furniture is recognisable (sofas have arms and backs, lamps and
      plant pots look round). Merged colours are right, glass and lamp shades stay transparent, and shadows still show.
- [ ] Going from 24 to 25 items, or from 150 to 151, while editing rebuilds cleanly, with no duplicate or stale items.
      Tapping a merged item still selects it.
- [ ] Dragging an item in a crowded room stays smooth, and `scene3d.update` does not grow during the drag.
- [ ] The performance report shows `scene3d.open`, `scene3d.update` and `parametric.build`.
- [ ] Orientation controls on an imported model update without blinking, and a large USDZ opens without a main-thread hitch.
- [ ] Thumbnails and the catalog preview are still full detail.
- [ ] Repair a broken `meta.json` in the Files app, then switch tabs: the scan shows without pull-to-refresh.
- [ ] Message boxes: the VoiceOver cursor lands on the title and stays inside the box. A button dismisses instantly.
- [ ] Pixel icons are crisp on taskbar buttons, menu rows and message boxes, and the Design gallery shows all of them.
- [ ] The navy title bar is opaque under the Dynamic Island. The taskbar stays at the bottom when the keyboard opens in the
      Settings API key field, and its face colour fills under the home indicator.
- [ ] At accessibility3 Dynamic Type, nothing is truncated in Settings, the status bar cells or the taskbar.
- [ ] **Copy Performance Report** gives an `Items:` line only when counts are known, and the report has no names or paths.
- [ ] The restore prompt for a draft whose base layout was deleted restores the draft over the open layout, and saving it
      asks for overwrite confirmation when that layout has placements.

---

## 7.2 App Store compliance (consent, privacy link, optional AI wording) checklist

Run on an iPhone 17 Pro after CI on macOS is green. Start from a fresh install with a Claude API key saved in Settings.
Nothing in this phase has been run on a device yet.

#### AI data-sharing consent

- [ ] Room → Layout → **AI assistant**, type a request, tap **Send**: the consent window appears before any network
      request, and the typed text stays in the field.
- [ ] **Allow** continues the same Send, and the reply or proposal arrives.
- [ ] Fresh install again, then **Not now**: no request is sent, no chat message is added, and the next **Send** asks again.
- [ ] **Critique my layout** before consent shows the window too; **Allow** runs the critique.
- [ ] Catalog → **+** → **Add IKEA Product by Link** with a valid ikea.com link: the window appears and the link stays in
      the field. **Allow** runs the lookup; **Not now** does nothing.
- [ ] An invalid link or a 7-digit article number is rejected with no window. **Enter manually** never shows the window.
- [ ] **Cancel** while the window is up: it closes and no request is made.
- [ ] The window appears over the assistant sheet and over the IKEA sheet. VoiceOver focus lands on the title and stays
      inside the window. At the largest Dynamic Type size the window scrolls and both buttons stay reachable.
- [ ] Watch the network (Xcode or a proxy): no request to the AI provider happens before **Allow**.

#### Settings

- [ ] **Settings > AI > AI data sharing** shows the status with its date after **Allow**.
- [ ] After **Allow** in the assistant, open Settings and switch tabs: the status shows the new consent.
- [ ] **Review and Allow…** opens the window when consent is missing. **Not now** leaves the status unchanged.
- [ ] **Withdraw Permission** updates the status at once, VoiceOver announces it, and the next AI action asks again.
- [ ] The consent survives a force-quit and relaunch.
- [ ] Removing the API key (**Delete Key**) and the consent window never show at the same time.

#### Privacy policy link and approximate measurements

- [ ] With the default placeholder URL, **Settings > About > Privacy** shows the bundled summary, not a link.
- [ ] With a real https URL in `Config/Local.xcconfig` (written as `https:/$()/your.site/privacy`), the link opens in Safari.
- [ ] Check the built Info.plist: `SCANSPACE_PRIVACY_POLICY_URL` starts with `https://`, not `https:`.
- [ ] "Measurements are approximate" appears in **Settings > About** and under the room's area list in Rooms.

#### Optional-AI wording

- [ ] The IKEA failure hint reads "Looking up a product is optional. To use it, check your Claude API key and model in the
      Settings tab, or enter the details yourself." in the sheet.
- [ ] With no API key, the assistant bubble reads "Add or check your API key in Settings to use the assistant."
- [ ] The assistant introduction and the AI footnote in Settings say the features are optional.
- [ ] No buy, unlock, upgrade or premium wording appears on the AI, Catalog or Settings screens.

## Audit: what to verify on an iPhone

The scan, scene and AI fixes of the audit pass were made without a Swift compiler or a device; CI only proves that they
compile and that the package tests pass. Check these on a real iPhone with the **ScanSpace Release** scheme.

#### AI (needs a Claude API key)

- [ ] Run a long layout request with 30-second auto-lock and do not touch the screen: the phone stays awake until the
      answer arrives, then locks normally. Repeat with an IKEA import.
- [ ] Run a real multi-round proposal, a critique and an IKEA import on `claude-sonnet-5-6`: no 400 in later rounds. Note
      duration and output tokens per round; if "The answer was cut off" appears for a large flat, `max_tokens` (16000)
      needs streaming.
- [ ] With VoiceOver on, get a proposal that still has problems: "Proposal ready" and the problem notice are both spoken.
- [ ] A request that fails or is cancelled puts its text back in the field.

#### Catalog and 3D models

- [ ] Replace the 3D model of an item that already has one: the item screen shows the new model at once; a broken file
      followed by a good one clears the error.
- [ ] Attach a USDZ authored in centimetres and a Z-up USDZ: the size in the sheet equals the stored model in the catalog
      and in a room (measured with ModelIO, written with SceneKit; not proven equal).
- [ ] Attach a model to a sofa placed in an open room, switch tabs and back: the real model shows in 3D without opening
      the picker.
- [ ] Attach a large model lying on its side and tap Rotate Upright several times: the size changes at once, the preview
      ends in the chosen orientation. Pick a large USDZ, then quickly a small file: the preview shows the small one.

#### Room scan and plan

- [ ] Start a room scan with the phone at 30 to 40 degrees to the walls: the plan comes out straight, an added sofa stands
      parallel to the walls and snaps to them.
- [ ] Scan two rooms that share a partition with a door: the doorway is open in 2D and from both sides in 3D.
- [ ] Scan a flat in one pass with interior partitions: furniture behind an interior door is not "unreachable".
- [ ] Force an early end (very large room, lost tracking): the partial room is kept, the reason is shown, **Scan Again**
      works. Tune `sessionEndGrace` (2 s) and `processingTimeout` (60 s) so the fallback never beats RoomPlan's own result.
- [ ] Scan several rooms and kill the app between rooms and during "Merging rooms...": the Rooms list has an openable
      scan. After a failed merge, **Keep Rooms** saves the rooms unmerged.
- [ ] The camera indicator goes off when merging starts, and the save completes with the phone locked.
- [ ] Both capture overlays: RoomPlan's live model and the object capture dial are visible; RoomPlan's coaching text does
      not repeat the app's banner.
- [ ] Deny camera access, then start both scans: "Camera access is off" with **Open Settings**, no empty scan.
- [ ] Measure how far real walls lie from the room outline (tolerance 10 cm over 80% of the length).

#### Object capture and reconstruction

- [ ] Finish a pass, turn the object behind the "Scan pass complete" prompt: the photo count does not rise. Open and close
      "Discard this scan?" while capturing: no photos behind it.
- [ ] Start a model build, leave the app for 10 s and for minutes: does the session fail, stall or resume; does the
      automatic restart work (`interruptionGrace` 15 s)?
- [ ] Cancel a build and start again at once: how long does the new one stay at 0%?
- [ ] Background the app while photos are saved: **Continue With Saved Photos** appears only when needed (after 30 s).
- [ ] A plain object built badly: **Rebuild 3D Model** is offered, and the old model stays until the new one is ready.
- [ ] Screenshot a long Objects list scrolled to the end and Settings with the API key field focused (taskbar inset).

#### 3D room scene and 2D plan

- [ ] Open a scanned living room in 3D and 2D without placing anything: sofa, table, bed and TV look like furniture and
      face the right way (front is the object's +Z side); wall-mounted cabinets may show legs.
- [ ] Lighting: white walls, a white sideboard and a white bed show edges and shadows without a dull scene; also check
      catalog thumbnails and the item preview.
- [ ] Place 25 or more items in Fast (over 60 in Nice): colours and shape of the merged low-detail models, no inside-out
      faces, legs in every corner. Compare the orbit frame rate before and after.
- [ ] Place a TV on a TV unit and view it in 3D, then drag it off: it keeps its height until the gesture ends.
- [ ] Turn an item with two fingers, lift, then drag it with one finger at once: it moves on the first try. Dragging stays
      smooth in a large multi-room plan.
- [ ] Default cut-away mode: a door on the camera side fades with its wall.
- [ ] Can the camera go below the floor or through walls? Does a double tap reset the view? Frame rate with 12 copies of an
      80,000-triangle model. Catalog scrolling after a fresh install (thumbnails render on the main actor).

## Phase 8: finishes and material estimate checklist

Run this on an iPhone 17 Pro after CI on macOS is green. Build **ScanSpace** and **ScanSpace Release** first. Use a saved room scan
(not the sample apartment alone) and the **ScanSpace Release** scheme for the speed checks.

#### Choosing finishes

- [ ] Open a room scanned before Phase 8: no `finishes.json` appears in Files until the first edit.
- [ ] Rooms → a room → **Finishes…** lists the walls, floor and ceiling. A partition shared by two rooms shows its side
      of the partition once in each room.
- [ ] Choose paint, wallpaper, tile (with grout), plank and skirting. Each row shows its quantity in the chosen unit.
- [ ] Type a decimal with a comma-locale keyboard (Portugal or Germany): the keyboard **Done** button appears and the field keeps
      what was typed.
- [ ] Can sizes are checkboxes; the chosen sizes stay selected after leaving and returning.
- [ ] Undo of a typed value takes one step. The colour picker drags smoothly and undoes in one step.
- [ ] Force-quit a few seconds after an edit, then reopen: the edit is kept. Repeat with the app backgrounded.
- [ ] A damaged `finishes.json` (edit it in Files) blocks editing with a message. **Start Over…** asks for confirmation and
      keeps the old file aside.
- [ ] A `finishes.json` from a newer version (if you have one) also blocks editing and is not overwritten silently.
- [ ] Push and pop between room, editor and estimate, including swipe-back. Nothing is lost on the way back.

#### 3D view

- [ ] A finish shows on the side of a wall that faces its room, not on the back. Test a partition with a different colour on each side.
- [ ] Changing a finish updates the 3D view at once, without moving the camera or rebuilding the plan.
- [ ] Ceilings are invisible from above, visible from inside the room, and do not block tapping furniture.
- [ ] Tiles have a plausible real size on walls and floors, and diagonal tiles are square, not skewed.
- [ ] In **Fast**, finishes are plain colours. In **Nice**, they are patterns. Switching between them updates the view.
- [ ] In Solid wall mode, both wall sides and the floors keep the right colours, and the frame rate is acceptable.
- [ ] Cut-away and see-through still fade finished walls.
- [ ] Joints do not flicker from far away.
- [ ] Herringbone tile and plank look acceptable as brick bond and straight boards (known simplification).

#### Estimate

- [ ] Paint two rooms with the same paint. The shopping list shows one combined purchase, and the materials total can be
      higher than the sum of the room subtotals.
- [ ] Compare floor area, perimeter and one wall's net area with a tape measure in a scanned room.
- [ ] Scan two adjoining rooms with a door between them. Each room lists its side of the partition once, with the door
      deducted once in each.
- [ ] A room with an open-plan boundary: the full-width opening is deducted from both wall area and skirting.
- [ ] Set a wallpaper roll shorter than the wall height: the row shows "wall is taller than one roll" and the total is
      marked incomplete.
- [ ] Open a room without walls: the assumed-height note appears on its wall rows and in the bill's assumptions, and the
      quantities follow the assumed height.
- [ ] Scan a long wall with two rooms behind it. Each room lists only its own part of the wall; compare both lengths with a
      tape measure, and check that a door in one part is deducted only there. In 3D the side shows the finish of the room
      with the longer part.
- [ ] Skip one wall while scanning a room: the editor, the estimate, the CSV and the PDF say how much of the outline
      "has no wall in the scan", with a plausible length in the chosen unit. VoiceOver reads it with the wall rows.
- [ ] A completely scanned room, also one with thick walls or a curved wall, does not show that note. An open-plan boundary
      without a wall does, and the text does not claim that a wall is missing.
- [ ] With a comma-decimal region, the assumption sentences and the quantities read correctly (`2,5`, `23,5 m²`).
- [ ] Pack rounding: a need of 5.5 L of paint and a need of 4.2 L (2.3 + 1.9 L) each give the cans you expect. **Confirm
      the rule** first. The brief's examples do not match "smallest total volume, then fewer cans" under the default
      sizes (1 / 2.5 / 5 / 10 L). If fewer cans should win over a slightly larger volume, the choice is
      `PaintCalculator.fewestCans` and its tests.
- [ ] Prices: a room with no price shows the missing-price marker on its row and in the totals. Money shows two decimals.
- [ ] A shopping item with some failed rooms keeps its issue and still shows the purchase for the rooms that worked.
      Check that the CSV and PDF show this as intended (known open point for the export owner).
- [ ] Turn the furniture switch on and off: the totals update without the busy view flashing.
- [ ] Large Dynamic Type sizes: label and value rows stack, group captions do not overlap, and total rows with two
      currencies read sensibly.
- [ ] VoiceOver: one swipe per row, a natural sentence with units and prices, and room names announced as headers.

#### Export

- [ ] Export CSV and PDF, then share each to Files, Mail and AirDrop. The file stays valid while the share sheet is open.
- [ ] Open the CSV in Numbers and Excel, also in a comma-decimal region: umlauts, m² and column separation. The separator
      is always a comma, so Excel in such regions may need the import dialog.
- [ ] Print the plan page at 100 %: 1 m measures 20 mm at 1:50. Check door arcs, rotated wall lengths, room labels,
      the landscape page and white gaps over dark walls.
- [ ] A plan that is too large for 1:50 prints at a whole-number scale and is labelled "fit to page".
- [ ] Change "Include furniture" after an export: the share buttons disappear.
- [ ] Cancel an export mid-way, or change the estimate during it: the late file is deleted.
- [ ] Leave the estimate screen with a shared file still open: the file is not deleted under the share sheet, and it works
      from the Files app.
- [ ] VoiceOver: button labels, the "file is ready to share" announcement and the error box. Check the largest Dynamic Type size.

#### Performance

- [ ] With the performance overlay on, open a large multi-room scan in **ScanSpace Release**: note `estimate.build`,
      `finishes.load`, `scene3d.finishes` and `estimate.export` in the report.
- [ ] Painting or changing a finish does not hitch the overlay while dragging the colour picker.
- [ ] The report has no room, finish or file names and no API key.

## Phase 9: plan correction and replanning checklist

Run this on an iPhone 17 Pro after CI on macOS is green. CI is the first compile of Phase 9, so fix any compile error
listed under *Before the first CI run* first. Use a saved room scan with walls, doors and windows, and the
**ScanSpace Release** scheme for the speed checks.

#### Correcting the plan

- [ ] Type and lock a measured length on a scanned flat. Neighbouring walls stay right-angled, and doors and windows stay on their walls.
- [ ] Drag a partition that was scanned from both sides. Both copies and the door cut move together in 2D and 3D.
- [ ] Delete a real twin partition. The rooms merge, and the short gap between the old copies looks acceptable in 3D and on the PDF plan sheet.
- [ ] Split a room with an added wall, then undo or delete the wall. Finishes and the room name come back.
- [ ] Drag a wall or feature on the largest scan: it follows the finger smoothly. Compare `planedit.drag` with its tick count.
- [ ] Check that scanned room corners follow their wall ends. A room corner more than 2 cm from its wall end is not joined and does not move with it.
- [ ] A typed value that is refused shows its reason on the first press of a button or VoiceOver action; the second press goes ahead.
- [ ] Retyping the current length moves nothing and marks no wall as corrected.
- [ ] Snapping to corners, to 15° angles and sideways to walls feels right at several zoom levels, and a dragged wall is not sticky near its start.

#### Saving and reopening

- [ ] A room scanned before Phase 9 opens unchanged, and no `plan-edit.json` appears from viewing it.
- [ ] After an edit and an app relaunch, the edited plan, room summaries, 2D and 3D views and finishes all match.
- [ ] Edit, then send the app to the background right after the edit: the edit survives.
- [ ] A damaged `plan-edit.json` (edited in the Files app) shows the scanned plan with the notice, and the file is left as it is. **Set Aside** moves it only after confirmation.
- [ ] **Reset** asks first and restores the scan; **Delete outer wall** and **Set Aside** also ask first.

#### Replanning and furniture

- [ ] After deleting or adding a wall, furniture has not moved, list rows show sensible room names and validation updates.
- [ ] A placed item in a split room keeps its stored room name; a placed item whose room was removed uses the fallback.
- [ ] After an edit, 3D updates without moving the camera, and the Scanned and Edited marks can be told apart without colour.
- [ ] Opening a large edited room is not noticeably slower (`floorplan.load` and `planedit.load` in the Release scheme).

#### Estimate and PDF

- [ ] In a PDF of an edited room, demolished and new walls are easy to tell apart when printed in black and white, at 1:100.
      A cross on a long thin wall may be faint.
- [ ] The legend does not collide with wall-length labels near the bottom of the plan.
- [ ] The **Wall Works** rows and notes read as full sentences in VoiceOver (including "cm" and "mm") and wrap cleanly at the largest Dynamic Type size.
- [ ] The CSV opens correctly in Numbers, including "m²". An unedited room adds no Wall Works rows.

#### Accessibility

- [ ] VoiceOver reaches every wall, door and window in a sensible order, each with its own frame, and every action (move, lock, corners, delete) works.
- [ ] Refusals and results are announced once, including just after a question box closes, and repeated nudges announce each time.
- [ ] Nothing is cut off at the largest Dynamic Type sizes in the banner, tools, panel and choice buttons; the focused field stays above the keyboard, and Done applies the value.
- [ ] Lock marks and labels line up on the plan.

## Phase 10: backup through Files and AR furniture try-on checklist

Run on an iPhone 17 Pro (LiDAR) after CI is green. Use the **ScanSpace Release** scheme for anything about speed; Debug is
several times slower.

#### Backup through Files

- [ ] Back up a library of several GB: the progress moves, the screen stays awake, and **Cancel** stops quickly and leaves
      no archive in the temporary folder or in the Files app.
- [ ] Memory stays flat during that export (watch it in Xcode).
- [ ] **Save to Files…** to On My iPhone, to iCloud Drive and to a USB stick (through the Files app).
- [ ] **Share…** (AirDrop) still completes if you tap Done afterwards.
- [ ] Open the zip on a Mac (double-click, or `unzip -l`), look through the folders and `manifest.json`. Dates in Finder
      show 1 January 1980; that is expected.
- [ ] If possible, an archive over 4 GiB opens on a Mac and imports back (ZIP64 is otherwise tested only with small
      limits).
- [ ] Import a file from iCloud Drive that is not downloaded yet: a message says the file could not be read, and nothing
      changes.
- [ ] Import as **Merge**: missing scans appear, a newer scan replaces the older, a newer one on the phone stays, missing
      catalog items are added, and settings are unchanged.
- [ ] Import as **Replace all**: the confirmation names what is lost, the result matches the archive, and the layout draft,
      finishes and plan edit of a room open after the restore.
- [ ] After any import the Claude API key and the AI data-sharing consent are as they were before.
- [ ] Importing a library with many photos finishes without a long second copy; the move into place is a rename.
- [ ] Cancel an export halfway, and an import while it is being prepared: free space comes back, and Documents is unchanged.
- [ ] With too little free space, the message gives the space needed and how much is missing.
- [ ] Kill the app during a **Replace all** commit, relaunch: scans, catalog and settings are complete, and no
      `import-journal.json` remains in Application Support (check in Xcode's device container download).
- [ ] If **Close and reopen ScanSpace** ever appears, Back up and Import are disabled; after reopening, the data is
      complete or as before.
- [ ] A damaged zip, a foreign zip and a re-zipped backup are refused, and nothing changes.
- [ ] Scan lists and the catalog refresh after an import without a relaunch. A room open in the editor before an import
      does not write its old data back afterwards.
- [ ] **Export this scan…** from both the Objects and the Rooms lists opens the progress window. Imported on a clean install,
      the room's layouts show no missing items.
- [ ] VoiceOver and the largest Dynamic Type sizes: progress is spoken about once a second, and the dialogs scroll.

#### AR furniture try-on

- [ ] Simulator and an unsupported device: the "not available" state; the 2D and 3D views still work.
- [ ] Camera permission denied: a specific message with a way to Settings.
- [ ] The floor is found; the coaching text makes sense in a dim or plain room.
- [ ] **Place an item** matches a tape measure in width, depth and height. A multi-part USDZ and an item made from a scan
      have the right size and face the right way.
- [ ] Dragging starts without a jump, also when another item is in front of the selected one; a locked item does not move;
      two fingers turn it and follow the fingers; pinching does nothing.
- [ ] Nudge and turn move the layout in the direction the camera sees.
- [ ] An item faces the user with the phone upright, also when the phone points steeply down.
- [ ] **Whole layout** lands the same with the two corners marked in either order.
- [ ] The 10 cm length and height warnings are neither too eager nor too lax; a wrongly marked corner gives the warning, and
      **Mark again** works.
- [ ] Rotation and facing in AR match the 2D and 3D views after alignment.
- [ ] The reticle sits where marks and items land, and the bottom panel never covers it.
- [ ] Outline and markers stay visible with occlusion on, and do not sink into the reconstructed floor.
- [ ] Occlusion on and off, and a thermal reduction, do not move content or reset tracking. A hot phone drops occlusion
      and stays usable.
- [ ] Send the app to the background, and return: the room is found again and items stay in place. Try returning from a
      different spot. Pausing through Control Center or a call behaves the same.
- [ ] If tracking stays in relocalizing, closing and reopening the screen recovers.
- [ ] Closing the message box, the catalog sheet or the photo sheet does not stop the session.
- [ ] The photo has no outline or markers, and its orientation is right. **Share**, **Save Image** (asks once) and
      **Discard** work; with photo access denied the app keeps running.
- [ ] **Apply to layout** with nothing moved records no undo step. After moving, one **Undo** in the 2D editor restores
      everything.
- [ ] Closing the screen turns the camera off; a room scan or object capture started right after works.
- [ ] VoiceOver: the camera view is one element; each corner on the small plan can be reached and activated; changes are
      announced once; the panel scrolls at the largest text sizes.
- [ ] Tracking and frame rate in the Release scheme are smooth with a full layout.
