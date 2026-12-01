# ScanSpace

A personal iOS app for the LiDAR iPhone: scan **objects** (Object Capture, export for 3D printing) and
**rooms** (RoomPlan, then plan furniture layouts with an AI assistant).

| Phase | Scope | Status |
|---|---|---|
| 1 | Project skeleton, tabs, `ScanStore`, Settings (Keychain API key, model, units) | ✅ |
| 2 | Object Capture → photogrammetry → viewer → STL/OBJ export | ✅ (pending device test) |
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
  "files" : [ "model.usdz", "thumbnail.png" ],
  "id" : "0F8E…",
  "kind" : "object",
  "modifiedAt" : "2026-12-01T21:45:12Z",
  "name" : "Coffee mug",
  "schemaVersion" : 1,
  "thumbnailFile" : "thumbnail.png"
}
```

Documents is exposed in the Files app (**On My iPhone → ScanSpace**) through `UIFileSharingEnabled` and
`LSSupportsOpeningDocumentsInPlace`. A folder with a missing or broken `meta.json` is skipped in the list,
so one damaged folder never hides the rest.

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
- **Reconstruction detail.** *Reduced* is fast and fine for a quick check. *Medium* takes much longer and gives more
  detail. Both need the images in `Images/`, so keep them until you are happy with the model.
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

- [ ] **Capture:** Objects → **New scan** opens the full-screen flow. The detecting box appears over the object.
      Start capturing, walk around the object, and check the feedback messages (too close, too far, too fast).
- [ ] After a pass, the app asks you to flip the object. Flip it, start the next pass, then **Finish**.
- [ ] **Images:** Files app → On My iPhone → ScanSpace → `Objects/<UUID>/Images/` contains the HEIC photos.
- [ ] **Reconstruction:** choose *Reduced* and then *Medium* on two scans. Progress and the time estimate update.
      **Cancel** stops it. A finished scan shows `model.usdz` and a thumbnail in the list.
- [ ] **Viewer:** the model rotates, zooms and pans. Dimensions are shown in cm or mm, as set in Settings.
- [ ] **Export:** STL and OBJ at 100%, 50% and 200%. Flat base on and off. Each export is a new file in `exports/`.
- [ ] **Share:** the **ShareLink** opens Bambu Handy, Files and AirDrop.
- [ ] **Slicer:** open the STL in Bambu Studio. The size in mm is correct and the model stands upright (Z up).
- [ ] **Simulator (debug build):** **⋯ → Add sample scan (debug)** → open the scan → **Preview sample cube (debug)**
      shows the sample cube in the viewer, and the export works. **New scan** shows the "isn't available" message.
