# Scanning: what Phase 6 tuned, and what cannot be improved on the iPhone

ScanSpace uses Apple's own scanning frameworks: Object Capture and `PhotogrammetrySession` (RealityKit) for objects,
RoomPlan for rooms. Phase 6 set them up as well as the iOS 18 APIs allow and added clearer live guidance. This page
says what was changed, and what the app cannot change because Apple does not expose it.

## What Phase 6 tuned

### Object Capture

- **Live photo count.** The overlay shows how many photos the session has taken ("24 of 200 photos" when the session
  reports its limit). The count is re-read twice a second and on every session event.
- **One hint at a time, in one place.** Instead of a list of warnings, the overlay shows the single most important
  hint, in this order: tracking lost, too dark, moving too fast, too close or too far, object out of view or not
  found, over-capturing, close to the photo limit, then coverage advice. A hint stays at least one second so it does
  not flicker. VoiceOver announces hint changes, at most one every two seconds.
- **Coverage advice.** "24 photos, pass 1 of 3. Aim for 20-30 per pass with about 70% overlap between neighbours:
  move a hand-width between shots." From pass 2 on, the photos of the current pass are shown too.
- **Finish warning, never a block.** Below 20 photos the "Scan pass complete" prompt shows "Only N photos so far…".
  Finish still works. While photos are taken, only the live hint and Finish are at the bottom, so the capture dial
  stays visible.
- **No photos behind a prompt.** The session is paused while "Scan pass complete" or "Discard this scan?" is on screen,
  so turning the object over by hand is not photographed.
- **More session feedback is shown.** "Enough photos of this side" (over-capturing) and "Can't find the object" are
  now passed through. Feedback the SDK adds in future versions is ignored, not guessed.
- **Over-capture stays off.** `isOverCaptureEnabled` takes extra photos meant for a higher-detail rebuild on a Mac.
  The iPhone cannot use them (see *Detail* below), and they cost capture time, storage and memory and use up the
  photo limit sooner.
- **No copying.** The session writes photos straight into the scan's `Images/` folder, and the reconstruction reads
  them from there. Nothing copies them. The checkpoint in `Checkpoint/` is reused by the reconstruction. It is deleted
  once the model is installed and kept when a run fails or is cancelled, so the next run can continue from it.

### Reconstruction (photogrammetry)

- **Sequential sample ordering.** The photos come from one capture session in the order they were taken, so the
  session is told so (`sampleOrdering = .sequential`) and can match neighbouring photos first.
- **Low-texture switch.** "Low-texture object" on the Create 3D model screen selects the session's high feature
  sensitivity. It helps with plain, smooth or single-colour objects, and is slower. Off by default (normal
  sensitivity).
- **Object masking** stays at the system default (on), so the background is cut away.
- **More progress detail.** Besides the percentage and the time left, the screen shows the current step ("Aligning
  photos", "Building mesh", "Texturing", …) and how many photos could not be used. VoiceOver announces step changes.
- **Still off the main actor and cancellable** exactly as before.

### RoomPlan

- **Coaching on, explicitly.** RoomPlan's built-in coaching overlay is switched on in the configuration.
- **Live instructions.** RoomPlan's own advice (move closer to or further from the wall, slow down, turn on more
  lights, not enough detail) is shown large, black on yellow, at the top of the screen. Each instruction stays at
  least one second; VoiceOver announces changes, at most one every two seconds.
- **Live counts.** "4 walls, 1 door, 2 windows" while scanning, updated about twice a second.
- **Tips before the first wall.** Walk along the walls, keep 1-2 m from them, include the floor and ceiling edges,
  open interior doors and turn the lights on.
- **Interruptions.** Going to the background pauses the room: "Scanning paused. Point the phone at a part of the
  room you already scanned to continue." **Continue** carries on with the same room in the same AR session; **Finish**
  saves the rooms captured so far. If RoomPlan gave up on the room while the app was away, **Continue** scans that
  room again (in the same session, so it still lines up with the earlier rooms).
- **Rooms that end early are kept.** When RoomPlan stops with an error (room too large, tracking lost, too hot), the
  walls found so far are kept with the reason, and "Scan Again" replaces the room. Only a room without walls fails. If
  RoomPlan's view does not report a room, the app builds it from the session's data. Each room reports exactly once.
- **Every room is saved at once.** The unmerged floor plan is in the Rooms list after each captured room, so a crash
  or a failed merge does not lose it. Finish merges the rooms; rooms RoomPlan cannot merge are saved unmerged.
- **Export stays off the main actor.** Merging, the USDZ export, the JSON encoding and the conversion to the app's
  data model all run in the background. The USDZ export and the JSON encoding run one after the other: RoomPlan does
  not document reading one structure from two threads as safe, and the JSON step is short.
- **Floor plan clean-up.** After mapping, the floor plan clean-up straightens walls that are within 3° of square and
  closes gaps up to 5 cm. It never moves a wall far (see `FloorPlanCleanupSettings` for all limits).

## What cannot be improved on the device

### Objects

- **Detail is "Reduced" only.** On iPhone, `PhotogrammetrySession` offers only `.reduced`. Medium, Full and Raw are
  macOS-only, and the iOS SDK does not even compile them. The photos stay in the scan's `Images/` folder (visible
  in the Files app), so the same scan can be rebuilt at higher detail on a Mac with Apple's tools.
- **Photo limit and memory.** Object Capture caps the number of photos per session, and on-device reconstruction is
  limited by the phone's memory. More photos are not always better on iPhone: keep to 20-30 per pass.
- **Not watertight.** Photogrammetry meshes often have small holes and thin parts; repair them in the slicer before
  printing.
- **Hard surfaces.** Shiny, transparent, very dark or completely plain objects scan badly whatever the settings. The
  low-texture switch helps a little with plain objects; it cannot fix glass or mirrors.

### Rooms

- **No access to the sensor.** Apps cannot change the LiDAR depth resolution, the camera exposure that RoomPlan uses
  or RoomPlan's internal model. The app can only start, stop and read what RoomPlan reports.
- **Accuracy is a few centimetres.** Walls are flat planes. Curved walls become straight segments, wall thickness is
  not measured, and a door's swing direction is not known (the app assumes one).
- **Limited object types.** RoomPlan recognises a fixed list of objects (beds, sofas, tables, chairs, storage,
  appliances, bathroom fixtures, stairs, fireplace, television). Anything else is not detected.
- **Room size.** Apple's guidance is rooms up to about 9 × 9 m. Bigger open spaces drift and may be cut off.
- **Session length and heat.** Long scans warm the phone; iOS may slow the camera down or end the session. Scan one
  room at a time and let the phone cool if it gets hot.
- **Multi-room merge needs one continuous AR session.** All rooms of a scan are scanned in the same session, so their
  coordinates line up. If the session is lost completely (for example, the app was closed), the rooms scanned before
  cannot be joined with new ones; save what you have and start a new scan.
- **Mirrors, glass and low light.** Mirrors look like extra rooms, glass walls and windows may be missed, and dim
  rooms track poorly. Turn the lights on and avoid pointing at large mirrors.

## Practical tips

- Objects: good, even light; a textured surface under the object; move a hand-width between photos; keep the whole
  object in view; do up to three passes (upright, then on its side) unless the app advises against flipping.
- Rooms: lights on, interior doors open; walk along the walls at 1-2 m; sweep up to the ceiling edge and down to the
  floor edge; move slowly through doorways when adding the next room; finish each room before it gets too big.
