export const meta = {
  name: 'scanspace-full-audit',
  description: 'Audit the whole ScanSpace codebase with the current model: find bugs per area, verify and fix them, move the app to the 5.6 Claude models, final cross-area review',
  phases: [
    { title: 'Audit', detail: 'one deep read-only bug hunt per area' },
    { title: 'Fix', detail: 'independent verifier per area refutes or fixes each finding' },
    { title: 'Final review', detail: 'whole diff: compile risks, cross-area drift, regressions' },
  ],
}

const K = 'Packages/ScanSpaceKit/Sources/ScanSpaceKit'
const COMMON = `Repository root: /home/user/lidar-ios-rooms-lisbon (ScanSpace, iOS 18 LiDAR app, Swift 6). Use absolute paths. Read README.md for the architecture.
State: branch is clean and CI is green (compiles, 2277 package tests pass), but the app has never been verified on a device. The user has reported in the past: slow and laggy, poor scanning, furniture shown as boxes. So the bugs worth finding are the ones a compiler and the existing tests do not catch.
There is NO Swift compiler here; CI on macOS is the only compile check. Do not git commit or push.`

const TRAPS = `Compile traps that failed CI before: no mutating calls inside #expect; no key paths passed to rethrowing functions (allSatisfy, contains(where:)) inside #expect, compute into a let first; no optional Double compared with an untyped integer expression in #expect; test helpers touching @MainActor types must be @MainActor; 'if case let (a, b)? = x', not 'if let (a, b) = x'; write CGFloat.nan / CGFloat.infinity explicitly; async tests poll with the time-bounded waitUntil helper, never a fixed number of Task.yield; no shadowing or use before declaration; Equatable views need 'nonisolated static func =='; AppTests can only use package symbols that the app itself links. When you change a signature or behaviour, grep Packages, App and AppTests for every caller, conformer, fake and pinned test.`

const AREAS = [
  { key: 'ai', skills: 'claude-api, swift-protocol-di-testing',
    scope: `${K}/{Claude,Assistant,Privacy,Settings,Catalog} ; ${K}/Features/{Assistant,Catalog,Settings} ; App/Features/{Assistant,Catalog,Settings,Privacy} ; docs/claude-api-notes.md ; their tests`,
    extra: `REQUIRED MIGRATION, also report each site as a finding: the app moves to the newest Claude models. Load the claude-api skill and read shared/model-migration.md sections "Migrating to Claude Opus 5.6" and "Migrating to Claude Sonnet 5.6", and shared/tool-use-concepts.md "When output doesn't match the schema".
- Default model becomes claude-sonnet-5-6 (same price as 5.5, no 30-day retention requirement). Keep any model id the user saved in Settings. Update tests and docs that pin the default; leave tests that merely use an old id as sample data.
- ClaudeAPI's list for server-side fallbacks must include claude-sonnet-5-6 and claude-opus-5-6.
- stop_reason "schema_enforcement_failed" (HTTP 200) currently falls into .other and is treated as success in ClaudeClient.checkStopReason: a cut-off tool call could be decoded. Add a typed case and error, never decode tool input from it, allow one bounded resend, and only accept a tool call when stop_reason is tool_use.
- Effort default is now medium: every request must set effort explicitly on purpose.
- The history-editing check now returns 400 on every account: verify that the assistant conversation is strictly append-only (system, tools and earlier messages byte-stable between turns; empty thinking blocks and fallback blocks replayed unchanged; what happens when the plan, catalog or settings change mid-chat, after withdrawn consent, after a failed or cancelled turn).
- Check timeouts against long non-streaming thinking turns, and Settings help text mentioning models (Opus 5.6 needs 30-day data retention).
- Update docs/claude-api-notes.md.` },
  { key: 'geometry', skills: 'swift-protocol-di-testing',
    scope: `${K}/{Geometry,Rooms,Layout,Units} ; ${K}/Features/{Layout,RoomDetail} ; their tests`,
    extra: `Check the maths by hand on small examples: coordinate conventions (y down vs z), rotation signs, polygon winding, units (m/cm/mm), wall offsets, openings on walls, post-processing (snapping, gap closing, merging) on non-rectangular rooms and multi-room plans, validator false positives and negatives, snapping, undo/redo, draft save and restore, algorithmic cost per drag event.` },
  { key: 'scene', skills: 'swiftui-patterns, swift-concurrency-6-2',
    scope: `${K}/{Furniture3D,Scene3D} ; App/Features/RoomDetail ; App/Platform files about SceneKit, RealityKit rendering, GLTF, thumbnails and model loading ; their AppTests`,
    extra: `Check main-thread work, redundant SwiftUI invalidation and SceneKit rebuilds, node/material/texture leaks, retain cycles, stale async results applied after the selection changed, render loop pausing, gesture conflicts, camera limits, scale and orientation of imported models, what the user sees when a model fails to load (must not silently be a box if a parametric model exists), and frame cost with 50+ items.` },
  { key: 'capture', skills: 'swift-concurrency-6-2, swift-actor-persistence',
    scope: `${K}/{Capture,Capabilities,Reconstruction,Persistence,Export,Caching,Concurrency,Performance,ModelIO,DesignTokens} ; ${K}/Features/{ObjectCapture,ObjectDetail,Reconstruction,RoomCapture,ScanList} ; App/Features/{ObjectCapture,ObjectDetail,Reconstruction,RoomCapture,Scans,Root,Shared,Diagnostics} ; App/DesignSystem ; remaining App/Platform files and the app entry point ; project.yml, Config, .github/workflows/ci.yml ; their tests`,
    extra: `Check the ObjectCaptureSession and RoomCaptureSession lifecycles against Apple's documented state machines (cancel, background, interruption, thermal, low disk, permission denied, second scan after the first, multi-room merge), PhotogrammetrySession output handling, data loss on crash or kill, atomic writes, temp file cleanup, actor reentrancy, unbounded caches, first-launch cost, and retro controls that break system behaviour (accessibility, safe areas, keyboard, sheets).` },
]

const FINDINGS = { type: 'object', required: ['findings', 'coverage'], properties: {
  coverage: { type: 'string', description: 'which files were read fully, which were skimmed or skipped' },
  findings: { type: 'array', items: { type: 'object', required: ['id', 'file', 'severity', 'problem', 'scenario', 'fix'], properties: {
    id: { type: 'string' }, file: { type: 'string', description: 'path:line' },
    severity: { type: 'string', enum: ['critical', 'high', 'medium', 'low'] },
    problem: { type: 'string' }, scenario: { type: 'string', description: 'concrete input or steps -> wrong result' }, fix: { type: 'string' } } } } } }

const FIXED = { type: 'object', required: ['verdicts', 'filesChanged', 'compileRisks', 'deviceChecks', 'openDecisions'], properties: {
  verdicts: { type: 'array', items: { type: 'object', required: ['id', 'verdict', 'summary'], properties: {
    id: { type: 'string' }, verdict: { type: 'string', enum: ['fixed', 'refuted', 'deferred'] }, severity: { type: 'string' },
    summary: { type: 'string', description: 'user-visible effect and what changed, or why refuted/deferred' } } } },
  filesChanged: { type: 'array', items: { type: 'string' } },
  compileRisks: { type: 'array', items: { type: 'string' } },
  deviceChecks: { type: 'array', items: { type: 'string' } },
  openDecisions: { type: 'array', items: { type: 'string' } } } }

// The session model is used by default (the user asked for the new model); sonnet only if a call dies on a limit.
async function run(prompt, opts) {
  const first = await agent(prompt, { effort: 'high', ...opts })
  if (first) return first
  log(`${opts.label}: no result, retrying with sonnet`)
  return agent(prompt + '\n\nNOTE: an earlier attempt stopped early. Check git status / git diff and continue from the current files.', { effort: 'high', ...opts, model: 'sonnet', label: `${opts.label} (sonnet)` })
}

const results = await pipeline(AREAS,
  a => run(`${COMMON}
You audit ONE area for real bugs. READ-ONLY: do not edit files.
Scope: ${a.scope}
Useful skills: ${a.skills}.
${a.extra}
Read the production code of the scope in full and trace the real call paths. Report correctness bugs, data loss, races, crashes, leaks, performance problems a user feels, and wrong Apple API usage, each with a concrete scenario. No style remarks and no speculative hardening. Report uncertain ones too, saying what is uncertain; the next stage checks them. State your coverage honestly.`,
    { label: `audit:${a.key}`, phase: 'Audit', schema: FINDINGS }),
  (r, a) => {
    if (!r) return null
    log(`${a.key}: ${r.findings.length} findings`)
    if (!r.findings.length) return { area: a.key, coverage: r.coverage, found: r.findings, fixed: null }
    return run(`${COMMON}
You are the independent verifier and fixer for one area. Other fixers edit other areas in parallel, so edit only files in your scope (plus tests of this scope and direct callers that must change to compile; keep those edits minimal). Do not edit README.md.
Scope: ${a.scope}
${a.extra}
For every finding below: first try to refute it by reading the code and its callers. Fix the ones that hold, at the root cause, with the smallest clear change and a test that would fail without the fix (tests for logic in the package). Defer anything that needs a product decision, a device measurement or a redesign, and say why. Do not weaken tests to make them pass. Project rules: testable logic in ScanSpaceKit (Foundation/Observation/simd/ModelIO only), no force unwraps, API key only in the Keychain and never logged.
${TRAPS}
Re-read every edited file at the end for compile errors.
Findings:
${JSON.stringify(r.findings, null, 1)}`, { label: `fix:${a.key}`, phase: 'Fix', schema: FIXED })
      .then(fixed => ({ area: a.key, coverage: r.coverage, found: r.findings, fixed }))
  })

phase('Final review')
const done = results.filter(Boolean)
const final = await run(`${COMMON}
Four fixers just edited this repository in parallel. Review the whole uncommitted diff (git status, git diff, new files) as the last gate before CI. Fix real problems directly: compile errors, signature or protocol drift between areas, fakes and tests not updated, duplicated type or test names, actor isolation and Sendable errors, regressions, fixes that only hide a symptom.
${TRAPS}
Then update README.md where behaviour changed (default model, new errors), and add a short "Audit" checklist of things to verify on an iPhone.
Fixer reports:
${JSON.stringify(done.map(d => ({ area: d.area, fixed: d.fixed })), null, 1)}
Return: problems found and fixed, remaining compile risks, anything reverted and why.`, { label: 'final-review', phase: 'Final review', agentType: 'swift-reviewer' })

return { failedAreas: AREAS.map(a => a.key).filter(k => !done.some(d => d.area === k && (d.fixed || !d.found.length))), areas: done, final }