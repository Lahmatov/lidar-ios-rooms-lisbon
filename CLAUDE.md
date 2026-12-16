# ScanSpace: instructions for Claude Code

iOS 18+ LiDAR app (Swift 6, SwiftUI, XcodeGen). Read `README.md` for the architecture and `docs/claude-api-notes.md`
before touching Claude API code.

## Project rules (take precedence over generic ECC rules)

- All testable logic goes in `Packages/ScanSpaceKit` (Foundation, Observation, simd, ModelIO only). RealityKit, RoomPlan,
  ARKit and UIKit live in `App/` behind protocols declared in the package.
- Swift 6 strict concurrency. No force unwraps in production code. Swift Testing (`@Test`, `#expect`) for tests.
- Free Apple ID: no capabilities that need the paid program (iCloud, push, App Groups).
- The Claude API key lives only in the Keychain. Never log it or write it to files or UserDefaults.
- Claude API: version `2026-10-21`, raw `URLSession`, no `temperature`/`top_p`/`top_k`, no forced `tool_choice`.
- Validate with `scripts/test.sh` (macOS) or CI. Remote containers have no Swift toolchain, so CI is the compile check.
- After `xcodegen`, never commit `ScanSpace.xcodeproj` (generated).
- Judge speed only with the "ScanSpace Release" scheme (Debug is several times slower; tests use "ScanSpace"). UI uses `App/DesignSystem` (retro components, light palette forced, no materials/blur/shadows/rounded corners), and measures user-felt operations through `PerformanceRecording`.

## ECC (Everything Claude Code), vendored subset

`.claude/` contains a curated, MIT-licensed subset of [affaan-m/ECC](https://github.com/affaan-m/ECC) v2.2.3. See
`.claude/ECC.md` for what is included and how to update it.

- Rules: `.claude/rules/ecc/common` and `.claude/rules/ecc/swift`. They load automatically for matching paths. Where they
  conflict with the project rules above (e.g. SwiftLint/SwiftFormat, coverage targets), the project rules win.
- Agents (`.claude/agents/`). Each one pins its model, so the main agent picks by task:
  `planner`/`architect` (opus) → `tdd-guide`, `swift-build-resolver`, `refactor-cleaner` (sonnet) →
  `swift-reviewer`, `code-reviewer`, `security-reviewer`, `pr-test-analyzer`, `a11y-architect` (sonnet) →
  `doc-updater` (haiku).
- Skills most relevant here: `swift-concurrency-6-2`, `swift-protocol-di-testing`, `swiftui-patterns`,
  `swift-actor-persistence`, `tdd-workflow`, `verification-loop`, `ecc-security-review`, `prompt-caching-strategy`,
  `cost-aware-llm-pipeline`, `architecture-decision-records`.
- Project skill `app-store-prep` (`.claude/skills/app-store-prep`): App Store / TestFlight readiness audit. Status and
  drafts live in `docs/app-store/`; check listing limits with `python3 scripts/check_store_listing.py`.

## Model policy (orchestration)

The main session (Opus 5.5 or Fable) orchestrates and picks a model chain per role. The first model is preferred; when a
call fails because of a usage limit, overload or a terminal API error, the next model in the chain takes over and continues
from the current files:

| Role | Chain |
|---|---|
| Architect, cross-package verifier, fixer | Fable → Opus → Sonnet |
| Hard packages (RealityKit, RoomPlan, geometry) | Opus → Fable → Sonnet |
| Standard packages, reviewers | Sonnet → Opus → Haiku |
| Simple packages, docs, a11y copy | Haiku → Sonnet |

Reusable implementation: `.claude/workflows/scanspace-phase.js` (run the `scanspace-phase` workflow with
`{ phase, brief }`). Note: the ECC agents' own `model:` frontmatter is overridden by these chains inside workflows.

Recommended flow for a phase: `planner` → implementers (model per complexity) → `swift-reviewer` + `security-reviewer`
+ `pr-test-analyzer` + `a11y-architect` in parallel → fix → `doc-updater` → CI.
