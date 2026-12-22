# 0001. AI layout assistant: propose → validate → fix loop, preview before saving

- Status: Accepted (Phase 5)
- Date: 2026-12-02

## Context

Phase 5 adds an assistant that arranges catalog furniture in a scanned apartment. A language model is good at
"what goes where and why" and unreliable at exact geometry: it overlaps items, blocks doors and leaves gaps nobody
can walk through. The app must never store such a layout silently, must work without a device (unit tests on macOS,
no Swift toolchain in remote containers), and may only talk to Claude through the existing `ClaudeClient`.

## Decision

1. **The model proposes, the app verifies.** The model answers through one strict client tool, `propose_layout`
   (the complete layout: item, x, y, rotation, room, reason). A pure-Swift, deterministic `LayoutValidator`
   (`LayoutValidating`) checks it: inside the room and clear of walls and fixtures, no overlaps, door swings and
   doorways free, walkable gaps and reachability (occupancy grid flood fill), windows, bed and sofa access.
2. **Fix loop.** Violations go back as the `tool_result` (`is_error: true`) of that tool call, in model-facing
   English with the model's own references and coordinates. History is append-only. At most three corrections; the
   proposal with the fewest violations is kept and its remaining violations are shown.
3. **Untrusted output.** The tool input is read leniently (`LayoutProposalToolInput`) and checked at the boundary
   (`LayoutProposalParser`): unknown references, non-finite or absurd numbers and oversized answers become
   violations, never crashes. Model text is shown as plain text (light markdown, no links).
4. **Short references, stable prefix.** The model sees `r1`, `i7`, `d2` instead of UUIDs (`LayoutAssistantRefs`).
   Floor plan and catalog form a byte-stable first block with a cache breakpoint; the layout and the request follow.
5. **Nothing is saved without the user.** A proposal is a preview. Accept replaces the open layout only after an
   explicit confirmation when that layout already holds items, or saves it as a new layout. "Tweak manually" loads
   it into the editor as an unsaved draft; the editor's auto-save is off until the user saves or discards the draft.
6. **Layering.** Validator, prompt building, parsing, the service (`LayoutAssistantServing`) and the view models are
   in `ScanSpaceKit` and tested with fakes and a fake transport; `App/` only draws.

## Alternatives considered

- **Let the model self-check from the prompt only.** No guarantee; the same mistakes come back. Rejected.
- **Constraint solver places everything, model only picks items.** Deterministic, but loses the reasons and the
  conversational changes ("move the sofa to the window"), and is a much larger piece of work. Rejected for now.
- **Clamp or auto-repair placements in the app.** Hides problems and produces layouts nobody asked for. The app
  reports; the model (or the user) fixes.
- **Exact polygon offsetting for walkable space.** More precise than a 5 cm grid, far more code. The grid is simple,
  bounded and good enough for 75 cm paths.

## Consequences

- One request can cost up to four model calls; the cached prefix keeps the repeats cheap.
- The validator is conservative by design (e.g. a door without a known swing direction reserves space on both
  sides), so every check can be tuned or switched off in Settings (`LayoutValidatorSettings`).
- Scanned furniture that is not a fixture is ignored by the validator: the user is re-planning it.
- The editor gains a draft mode, which every later feature that writes layouts must respect.
