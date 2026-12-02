# ScanSpace

A personal iOS app for the LiDAR iPhone: scan **objects** (Object Capture, export for 3D printing) and
**rooms** (RoomPlan, then plan furniture layouts with an AI assistant).

| Phase | Scope | Status |
|---|---|---|
| 1 | Project skeleton, tabs, `ScanStore`, Settings (Keychain API key, model, units) | ✅ |
| 2 | Object Capture → photogrammetry → viewer → STL/OBJ export | ✅ implemented (needs device verification) |
| 3 | RoomPlan capture, multi-room merge, `FloorPlan` domain model, 2D/3D viewers | ⏳ |
| 4 | Furniture catalog (generic / IKEA / scanned / RoomPlan), manual layout | ⏳ |
| 5 | AI layout assistant + geometry validator | ⏳ |

---

## Requirements

- A Mac with **Xcode 16 or newer** (Swift 6, iOS 18 SDK). To run on an iPhone 17 Pro you need the Xcode version that
  supports the iOS version on your phone (Xcode 26 for iOS 26).
- [Homebrew](https://brew.sh) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).
- No third-party dependencies so far.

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
  Platform/                 KeychainSecretStore, DeviceCaptureCapabilities (RealityKit/RoomPlan),
                            LiveObjectCaptureController, LivePhotogrammetryReconstructor,
                            ImageIOThumbnailGenerator
  Features/
    Root/                   RootTabView
    Scans/                  ScanListScreen, NewObjectScanFlow, CaptureAvailabilityView, ScanRow
    ObjectCapture/          ObjectCaptureScreen, ObjectCaptureOverlay
    Reconstruction/         ReconstructionScreen
    ObjectDetail/           ObjectDetailScreen, ModelViewer (SceneKit), ExportSheet
    Settings/               SettingsScreen
  Resources/Assets.xcassets
AppTests/                   Hosted tests (Keychain, ImageIO thumbnails)
Packages/ScanSpaceKit/      Foundation-only Swift package: all logic that can be tested without a device
  Sources/ScanSpaceKit/
    Persistence/            ScanKind, ScanMeta, ScanStoring, ScanStore, ScanNameValidator, ObjectScanLayout
    Settings/               SecretStore (+ in-memory), AppSettings, SettingsStore
    Units/                  LengthUnit
    Capabilities/           CaptureCapabilityProviding
    Geometry/               Mesh, BoundingBox, MeshError, plane cut, polygon triangulation, transforms
    Export/                 ExportOptions, MeshExporter, STLWriter, OBJWriter, MeshIO protocols
    ModelIO/                ModelIOMeshLoader (MDLAsset, Apple platforms only)
    Capture/                ObjectCaptureControlling (protocol + events)
    Reconstruction/         PhotogrammetryReconstructing, UnsupportedReconstructor
    Features/               ScanListViewModel, SettingsViewModel,
                            ObjectCaptureViewModel, ReconstructionViewModel,
                            ObjectDetailViewModel, ExportViewModel (@Observable, @MainActor)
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
    Checkpoint/               Object Capture checkpoint; safe to delete to save space
    model.usdz                reconstructed model (after "Create 3D model")
    thumbnail.jpg             list thumbnail
    exports/                  STL and OBJ files, named e.g. Mug-150pct-flat.obj
  Rooms/<UUID>/meta.json      (+ room.usdz, room.json, layouts/ … from Phase 3)
```

Object folder names come from `ObjectScanLayout` (`Images`, `Checkpoint`, `model.usdz`, `thumbnail.jpg`, `exports`).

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
- **Checkpoint/** holds the capture session's checkpoint data and can be deleted to save space. Keep it only if you
  may want to resume an interrupted capture; the model is built from `Images/`.

### Claude API

Design notes for the API client (Phases 4–5), checked against the current API with the `claude-api` skill:
[docs/claude-api-notes.md](docs/claude-api-notes.md). Key differences from the original spec: API version `2026-10-21`,
no forced `tool_choice` on Sonnet 5.5 (use `auto` + `strict: true`), web search/fetch `_20260209`, and refusal / `pause_turn` handling.

### API key handling

The Claude API key is stored only in the Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`: not synced,
not migrated). It is never written to UserDefaults, files or logs, and is not in the repo. A unit test checks that
saving settings never puts the key into UserDefaults. The UI only shows a masked form (`sk-ant-…WXYZ`).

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
- [ ] Settings: the model defaults to `claude-sonnet-5-5`. Change it, leave the field and relaunch: it persists.
      Clear it: it resets to the default. **Reset** button appears only for a non-default model.
- [ ] Settings: switch units cm ↔ mm. The choice persists after relaunch.
- [ ] (Optional) Delete and reinstall the app: the API key may survive because Keychain items persist across reinstalls
      on iOS. Use **Remove key** before deleting the app if you want it gone.

### Phase 2 checklist (iPhone 17 Pro)

Work through these on a LiDAR iPhone with a real object. Items marked *Simulator* also run in the Simulator.

#### Capture

- [ ] Objects → **New scan** opens the full-screen flow. The camera view appears with "Point at the object, then tap Continue."
      Tap **Continue**: the bounding box appears and "Fit the box…" shows. **Reset box** and **Start capture** work.
- [ ] During capture the feedback hints appear (move closer, slow down, more light) and the "Pass 1 of 3" label shows.
- [ ] After one full circle, the "Scan pass complete" prompt appears. **Flip object** returns to box detection (the session
      really reaches `.ready`) and the label shows pass 2. **Continue without flipping** keeps capturing with no extra Continue tap.
- [ ] On pass 3 the prompt shows only **Finish**. Finish shows "Saving images…" and `onCompleted` fires once.
      `Images/` holds HEIC files, `Checkpoint/` exists, and `meta.json` lists `Images` and `Checkpoint`.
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
