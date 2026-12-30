# 0003. Self-measured performance, cheap rendering by default and a retro design system

- Status: Accepted (Phase 7), amended in Phase 7.1 (decisions 7 and 9 to 13)
- Date: 2026-12-09, amended 2026-12-10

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
7. **Pushed screens keep the system navigation bar.** In Phase 7 it was an opaque grey bar with navy buttons;
   Phase 7.1 restyles it as a navy title bar (decision 10). `RetroWindow` (navy gradient title bar) is for
   sheets, dialogs, panels and tool windows.
8. **Accessibility is part of the design system, not of each screen:** Dynamic Type text styles, 44 pt hit
   targets around smaller drawn controls, system semantics kept for toggles, sliders and progress, and no state
   shown by colour alone.

### Phase 7.1 amendments

9. **The title bar reaches 4.5:1 everywhere.** The light end of the gradient is `#1078C0` (was `#1084D0`), so
   the white title has at least 4.7:1 across the whole bar and 16:1 at the navy end. The pair is now tested as
   body text (`RetroPalette.bodyTextPairs`, `RetroPalette.minimumTitleBarContrast`).
10. **The system navigation bar becomes the navy title bar; it is restyled, not hidden.**
    `RetroNavigationBarAppearance.install()` sets one `UINavigationBarAppearance` for every bar: the gradient,
    a white bold title, white bar-button text, no hairline, and a code-drawn raised grey back button with a black
    arrow as the back indicator image (drawn in its own colours, so no tint reaches it). `retroScreen()` applies
    the same gradient through `toolbarBackground`, a dark toolbar colour scheme (white title, light status bar)
    and `toolbarRole(.editor)`, which leaves the previous screen's title off the back button. Toolbar items are
    `RetroBarButton` / `RetroBarLabel`: small raised grey buttons with explicit colours and a 44 pt target.
    `retroNavigationContainer()` on each `NavigationStack` tints what is left of the bar's own controls white;
    screens and sheets set the navy tint for their content again. The swipe-back gesture, the safe area under
    the Dynamic Island, toolbar placements and VoiceOver (title is a header, the back button reads "Back") are
    the system's and unchanged. The app opts out of the iOS 26 glass bars (`UIDesignRequiresCompatibility`),
    which would otherwise float over the opaque chrome.
11. **Furniture stays recognisable at any item count.** `Scene3DRenderSettings.detailLevel(itemCount:)` gives
    `full`, `low` or `box` (`ParametricDetailLevel`). Above the simplified threshold (24 items in Fast, 60 in
    Nice) a scene draws low-detail models: the same builder output with small parts dropped, at most 14 parts,
    square edges, 8-sided round shapes, shared geometry and materials per shape, size and colour, flattened
    into one node per item. Plain boxes remain only as a last resort above 150 items (Fast) or 300 (Nice).
12. **An unsaved AI proposal survives a relaunch.** While a draft is open, the editor writes it, coalesced, to
    `<scan>/.layout-draft.json` (`LayoutDraftStoring`): placements, the base layout's name and a date. Never the
    API key, the chat or a request body. The file is hidden, so it is not in `meta.files`, not a layout and not
    shown in the Files app; it is deleted when the draft is saved, saved as a new layout, applied or discarded,
    and with the scan. Reopening the room asks "Restore unsaved AI proposal?" (Restore / Discard). The editor's
    snapping choices live in `AppSettings.layoutEditor` and are written through a one-key store call, so the
    Settings screen and the editor cannot overwrite each other.
13. **Message boxes appear at once and dim what is behind them** with a plain 50 % black layer (no blur, no
    material). Nothing animates, so Reduce Motion needs no special case.

## Alternatives considered

- **Guess-optimise without measuring.** No way to confirm an improvement or to learn where the user's device is
  slow. Rejected: the overlay and the report come first.
- **`os_signpost` and Instruments only.** The right tool for a developer with the device; the user has neither
  Instruments experience nor a way to send a trace. Signposts are still emitted from the monitor's sink.
- **Free-form detail strings on samples.** More informative, but one careless call could put a scan name or a
  path into a report the user pastes into a chat. Rejected.
- **A title-bar gradient on the navigation bar.** Rejected in Phase 7 because bar buttons take the app's navy
  tint and would vanish on a navy bar. Adopted in Phase 7.1 (decision 10): bar buttons no longer depend on the
  tint (they are drawn grey buttons), and the white tint is limited to the bar by setting the navy tint again
  on every screen's content.
- **Hide the navigation bar and draw our own title bar with a back button.** Loses the back swipe, large parts
  of VoiceOver's navigation and the toolbar placements. The swipe can be brought back by taking over the
  navigation controller's `interactivePopGestureRecognizer` delegate from a UIKit helper, but that reaches into
  a controller SwiftUI owns, breaks silently between iOS versions (a wrong `gestureRecognizerShouldBegin` on
  the root screen freezes navigation) and cannot be verified without a device. Rejected again in Phase 7.1;
  restyling the system bar is the safer option.
- **Keep plain boxes above the simplified threshold.** Cheapest, but "squares instead of furniture" was the
  user's main complaint. Rejected in Phase 7.1 (decision 11).
- **Store the draft inside the layout file or in `UserDefaults`.** The first would change a format the Files app
  shows and make an unsaved proposal look saved; the second grows with the layout and mixes scan data into
  preferences. Rejected: one hidden file per scan.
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
- The title bar's white bold title reaches at least 4.7:1 across the gradient since Phase 7.1 (16:1 at the navy
  end); in Phase 7 the light end was 4.0:1. The inactive (grey) title bar stays at 3.9:1, large bold text only.
- The navigation bar's look depends on UIKit appearance and on `UIDesignRequiresCompatibility`. Both need a
  look on a device after every major iOS release; if the drawn back button is not picked up, the system chevron
  shows in white, which is still legible.
- Every toolbar item has to be a `RetroBarButton` or `RetroBarLabel`; a plain `Button` in a toolbar would be
  white text without a button look.
- Accepted deviation from "text follows Dynamic Type": the text of `RetroBarButton` / `RetroBarLabel` stops
  growing at `xxLarge`, because the navigation bar has a fixed height. Like system bar buttons, they offer the
  large content viewer (`accessibilityShowsLargeContentViewer()`) and always carry an accessibility label.
- A room scan folder can hold one hidden file (`.layout-draft.json`). Autosave failures are not shown: the
  draft is still in memory and the next edit tries again.
- The system dark appearance is ignored by design.
- SceneKit stays (soft-deprecated in the iOS 26 SDK); the render settings are renderer-agnostic values.
