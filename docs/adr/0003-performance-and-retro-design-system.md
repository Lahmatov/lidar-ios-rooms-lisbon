# 0003. Self-measured performance, cheap rendering by default and a retro design system

- Status: Accepted (Phase 7)
- Date: 2026-12-09

## Context

Feedback from the iPhone 17 Pro after Phase 6: "rebuild everything, it works slowly and laggy. Make it in
Windows 98 style." No device or profiler is available to the developers, so the cause has to be found by reading
the code, and the user has to be able to tell us where the app is slow. A static audit shows:

- List rows decode full files on appear: `ScanRow` reads the whole thumbnail with `Data(contentsOf:)` on the
  cooperative pool and builds a full-size `UIImage`; lists reload synchronously on the main actor on every
  appear and every foreground.
- Every SceneKit view asks for 4x multisampling; the layout scene adds soft shadows (2048 px map, 8 samples)
  and screen-space ambient occlusion; rounded boxes use three chamfer segments and cylinders 24 radial segments.
- Catalog rows format sizes and prices in `body`, and every keystroke in the search field filters and regroups
  the catalog.
- Launch reads the Keychain and creates directories on the main actor before the first frame.
- Debug builds run from Xcode are several times slower than Release, and the project has no scheme that runs
  a Release build.

## Decision

1. **The app measures itself.** `PerformanceRecording` (ScanSpaceKit) takes named spans, main-thread hitches and
   the frame rate. A sample is a sanitised code-constant name, a duration and an optional count: there is no
   free-form text, so no path, scan name, file content or API key can reach a report. `PerformanceMonitor.shared`
   is the default of every `performance:` parameter; tests inject their own. Settings shows an overlay and copies
   `PerformanceReport.text` to the clipboard.
2. **Fast is the default.** `GraphicsQuality` (`fast`, `nice`) is stored in `AppSettings` and mapped to
   `Scene3DRenderSettings` in the package. Fast is 2x antialiasing, one hard shadow map, no ambient occlusion,
   60 fps and low segment counts; Nice is the Phase 6 look. SceneKit views read the quality from the SwiftUI
   environment, render only when something changed and pause when off screen.
3. **Rows never decode full files.** A row asks `ThumbnailImageProviding` for a `ThumbnailCacheKey` (source,
   bucketed pixel size, model version). Images are decoded with ImageIO at display size or rendered off screen,
   off the main actor, kept in a bounded `LRUCache` that is emptied on a memory warning; off-screen renders are
   also written to `Caches/` (`DiskCachePolicy`).
4. **Blocking work stays off the main actor and off the cooperative pool** (`BlockingWork.run`), lists refresh
   asynchronously and replace their rows only when the data changed, search input is debounced (`Debouncer`),
   and row texts are made once (`CatalogRowText`).
5. **A retro design system in `App/DesignSystem`**, original and drawn in code: palette, bevel geometry, pixel
   alignment and clock formatting are plain values in ScanSpaceKit (`DesignTokens/`) with tests; components are
   SwiftUI styles and small views. Bevels are filled one-point strips in a single `Canvas`. No blur, materials,
   shadows, rounded corners or spring animations, which also serves the frame rate.
6. **One light-grey palette in both appearances.** The root forces the light colour scheme, so the app's chrome
   and the system sheets it presents (share, file picker) agree.
7. **Pushed screens keep the system navigation bar**, restyled as an opaque grey bar with a bold inline title and
   navy buttons. `RetroWindow` (navy gradient title bar) is for sheets, dialogs, panels and tool windows.
8. **Accessibility is part of the design system, not of each screen:** Dynamic Type text styles, 44 pt hit
   targets around smaller drawn controls, system semantics kept for toggles, sliders and progress, and no state
   shown by colour alone.

## Alternatives considered

- **Guess-optimise without measuring.** No way to confirm an improvement or to learn where the user's device is
  slow. Rejected: the overlay and the report come first.
- **`os_signpost` and Instruments only.** The right tool for a developer with the device; the user has neither
  Instruments experience nor a way to send a trace. Signposts are still emitted from the monitor's sink.
- **Free-form detail strings on samples.** More informative, but one careless call could put a scan name or a
  path into a report the user pastes into a chat. Rejected.
- **A title-bar gradient on the navigation bar.** Looks closest to the reference, but bar buttons take the
  app's navy tint and would vanish on a navy bar; white tint would then be wrong everywhere else. Rejected.
- **Hide the navigation bar and draw our own title bar with a back button.** Loses the back swipe, large parts
  of VoiceOver's navigation and the toolbar placements. Rejected.
- **Classic light-grey inactive title text.** 2.2:1 on the grey bar. Rejected: the inactive title stays white.
- **An adaptive dark palette.** A second set of bevel tones to design and test, for a look that never had one.
  Rejected.
- **Bitmap assets or a pixel font.** Not original, not scalable with Dynamic Type. Rejected.
- **RealityKit for the layout scene now.** Still deferred to the AR work (ADR 0002).

## Consequences

- The user can read the frame rate and the slowest operations on the phone and paste a report; every new slow
  path gets a span name in `PerformanceSpanName`.
- The default look of the 3D views is plainer than in Phase 6; "Nice" restores it.
- Bevel lines are one point (three device pixels on the iPhone 17 Pro), not one device pixel: a one-pixel bevel
  is too faint on a 460 ppi screen.
- The title bar's white bold title reaches 4.0:1 at the light end of the gradient (16:1 at the navy end). It is
  large bold text, for which WCAG AA asks 3:1; body text pairs all reach 4.5:1 (tested in `RetroPalette`).
- The system dark appearance is ignored by design.
- SceneKit stays (soft-deprecated in the iOS 26 SDK); the render settings are renderer-agnostic values.
