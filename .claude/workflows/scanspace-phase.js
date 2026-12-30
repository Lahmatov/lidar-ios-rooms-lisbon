export const meta = {
  name: 'scanspace-phase',
  description: 'ScanSpace phase orchestration: architect -> parallel implementers -> ECC multi-lens review -> fix -> docs, with Fable-first model chains and automatic fallback on limits/errors',
  whenToUse: 'Implementing a whole ScanSpace phase (or a large feature) from a brief. args: { phase: string, brief: string }',
  phases: [
    { title: 'Design', detail: 'architect writes shared interfaces + work packages (Fable -> Opus -> Sonnet)' },
    { title: 'Implement', detail: 'ECC tdd-guide agents in parallel, model chain per complexity' },
    { title: 'Review', detail: 'ECC swift-reviewer, security-reviewer, pr-test-analyzer, a11y-architect' },
    { title: 'Fix', detail: 'verify + apply findings (Fable -> Opus -> Sonnet)' },
    { title: 'Docs', detail: 'ECC doc-updater (Haiku -> Sonnet)' },
  ],
}

// ---------------------------------------------------------------------------
// Model policy (see CLAUDE.md "Model policy"):
// each role has a chain; the first model is preferred, the next ones are used
// automatically when a call returns null (usage limit / overload / terminal API
// error after retries).
// ---------------------------------------------------------------------------
const CHAINS = {
  top: ['fable', 'opus', 'sonnet'],      // architect, cross-verify, fixer: deepest reasoning
  hard: ['opus', 'fable', 'sonnet'],     // tricky Apple APIs / geometry
  standard: ['sonnet', 'opus', 'haiku'], // regular feature code + tests
  simple: ['haiku', 'sonnet'],           // wiring, docs, copy
}
const EFFORT = { top: 'high', hard: 'high', standard: 'medium', simple: 'low' }

async function run(prompt, tier, opts) {
  const chain = CHAINS[tier] || CHAINS.standard
  for (let i = 0; i < chain.length; i++) {
    const model = chain[i]
    const note = i === 0 ? '' : `\n\nNOTE: a previous attempt with another model stopped early (limit or API error). Files may already be partially edited: inspect \`git status\`/\`git diff\` first and continue from the current state instead of starting over.`
    const result = await agent(prompt + note, { ...opts, model, effort: opts.effort || EFFORT[tier], label: `${opts.label} (${model})` })
    if (result !== null && result !== undefined) return { result, model }
    log(`${opts.label}: ${model} unavailable -> falling back${chain[i + 1] ? ' to ' + chain[i + 1] : ' (chain exhausted)'}`)
  }
  return { result: null, model: null }
}

const PHASE = (args && args.phase) || 'unnamed phase'
const BRIEF = (args && args.brief) || ''
if (!BRIEF) return { error: 'args.brief is required: { phase, brief }' }

const COMMON = `Repository: /home/user/lidar-ios-rooms-lisbon (ScanSpace iOS app). Read CLAUDE.md, README.md and the existing code first and match its conventions.
Hard rules: Swift 6 strict concurrency, iOS 18, no force unwraps in production code, Swift Testing. Testable logic in Packages/ScanSpaceKit (Foundation/Observation/simd/ModelIO only); RealityKit/RoomPlan/ARKit/SwiftUI/UIKit only in App/ behind protocols from the package. Device-only frameworks guarded with #if !targetEnvironment(simulator) where needed.
There is no Swift compiler in this environment; CI on macOS is the compile check. Use only APIs you are sure of; leave // NOTE: where unsure. Do not git commit or push.`

const PKG_SCHEMA = {
  type: 'object',
  properties: {
    sharedFilesWritten: { type: 'array', items: { type: 'string' } },
    interfaceSummary: { type: 'string' },
    packages: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          id: { type: 'string' },
          title: { type: 'string' },
          complexity: { type: 'string', enum: ['hard', 'standard', 'simple'] },
          files: { type: 'array', items: { type: 'string' } },
          instructions: { type: 'string' },
          skills: { type: 'array', items: { type: 'string' } },
        },
        required: ['id', 'title', 'complexity', 'files', 'instructions', 'skills'],
      },
    },
    risks: { type: 'array', items: { type: 'string' } },
  },
  required: ['sharedFilesWritten', 'interfaceSummary', 'packages', 'risks'],
}

const FINDINGS = {
  type: 'object',
  properties: {
    findings: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          file: { type: 'string' },
          severity: { type: 'string', enum: ['blocker', 'important', 'nit'] },
          problem: { type: 'string' },
          fix: { type: 'string' },
        },
        required: ['file', 'severity', 'problem', 'fix'],
      },
    },
  },
  required: ['findings'],
}

// ---------------------------------------------------------------- Design
phase('Design')
const design = await run(`${COMMON}
You are the ARCHITECT for ${PHASE}. Use the skills "architecture-decision-records", "swift-protocol-di-testing" and "engineering:testing-strategy" where helpful.
Brief:
${BRIEF}
1. WRITE the shared foundation now (domain types + protocols every package depends on), small, Sendable, documented.
2. Split the remaining work into 3-6 packages with DISJOINT file ownership, implementable in parallel against the foundation. Rate complexity: hard (tricky Apple APIs/geometry), standard, simple. List skills per package (e.g. swiftui-patterns, swift-concurrency-6-2, tdd-workflow).
Return the structured result.`, 'top', { label: 'architect', phase: 'Design', schema: PKG_SCHEMA })

const plan = design.result
if (!plan || !plan.packages || !plan.packages.length) return { error: 'architect produced no packages', design }
log(`Architect (${design.model}): ${plan.packages.length} packages`)

// ---------------------------------------------------------------- Implement
phase('Implement')
const impls = await parallel(plan.packages.map(p => () =>
  run(`${COMMON}
Implement work package "${p.title}" (id ${p.id}) of ${PHASE}.
Foundation files (read, keep their public API): ${plan.sharedFilesWritten.join(', ')}
Interface summary:
${plan.interfaceSummary}
Files you own (create/edit only these, plus new uniquely named test files): ${p.files.join(', ')}
Instructions:
${p.instructions}
Skills to apply: ${(p.skills || []).join(', ') || 'tdd-workflow'}.
Tests first where practical; production code + unit tests for all logic. Return: files changed, summary, uncertain APIs, what to verify on a real iPhone.`,
    p.complexity, { label: `impl:${p.id}`, phase: 'Implement', agentType: 'tdd-guide' })
))
const implReport = impls.map((r, i) => `## ${plan.packages[i].id} (${r && r.model ? r.model : 'FAILED'})\n${(r && r.result) || '(no result)'}`).join('\n\n')

// ---------------------------------------------------------------- Review
const LENSES = [
  { key: 'swift', agentType: 'swift-reviewer', tier: 'standard', focus: 'Swift 6 concurrency/compile risks, wrong Apple API signatures, cross-package signature drift, force unwraps, protocol boundaries.' },
  { key: 'security', agentType: 'security-reviewer', tier: 'standard', focus: 'file-system safety, data loss on cancel/crash, unbounded memory/loops on untrusted input, secrets/logging.' },
  { key: 'tests', agentType: 'pr-test-analyzer', tier: 'standard', focus: 'missing behaviours, tests that cannot fail, tests that would not compile, flaky async tests.' },
  { key: 'a11y', agentType: 'a11y-architect', tier: 'simple', focus: 'VoiceOver labels/announcements, Dynamic Type reflow, contrast, 44pt targets, non-gesture alternatives. READ-ONLY.' },
]
phase('Review')
const reviews = await parallel(LENSES.map(l => () =>
  run(`${COMMON}
Independent ${l.key} review of the uncommitted ${PHASE} changes (\`git status\`, \`git diff\`, new files). READ-ONLY: do not edit files.
Focus: ${l.focus}
Report only real, concrete problems with an exact fix.`, l.tier, { label: `review:${l.key}`, phase: 'Review', agentType: l.agentType, schema: FINDINGS })
))
const findings = reviews.flatMap((r, i) => ((r && r.result && r.result.findings) || []).map(f => ({ lens: LENSES[i].key, ...f })))
log(`Review: ${findings.length} findings (${findings.filter(f => f.severity !== 'nit').length} blocker/important)`)

// ---------------------------------------------------------------- Fix
phase('Fix')
const fix = await run(`${COMMON}
You are the FIXER and cross-package VERIFIER for ${PHASE}. First check the uncommitted diff for cross-package compile risks (signature drift, missing imports, Sendable/isolation, fakes not matching protocols, duplicate test names). Then verify each review finding against the code (reviewers can be wrong) and fix the real blocker/important ones, plus clearly-correct nits.
Implementer reports:
${implReport}
Findings (JSON):
${JSON.stringify(findings, null, 1)}
Return: fixed (file + what), skipped (why), remaining compile risks.`, 'top', { label: 'fixer', phase: 'Fix', agentType: 'swift-reviewer' })

// ---------------------------------------------------------------- Docs
phase('Docs')
const docs = await run(`${COMMON}
Update README.md for ${PHASE}: status table, the user-facing flow, on-disk files, and a "${PHASE} checklist" for testing on an iPhone 17 Pro, based on the implementer reports below. Only edit README.md.
${implReport}`, 'simple', { label: 'docs', phase: 'Docs', agentType: 'doc-updater' })

return {
  phase: PHASE,
  architectModel: design.model,
  packages: plan.packages.map((p, i) => ({ id: p.id, title: p.title, complexity: p.complexity, model: impls[i] && impls[i].model })),
  risks: plan.risks,
  findings: findings.map(f => `[${f.lens}/${f.severity}] ${f.file}: ${f.problem}`),
  fixerModel: fix.model,
  fixReport: fix.result,
  docsModel: docs.model,
}
