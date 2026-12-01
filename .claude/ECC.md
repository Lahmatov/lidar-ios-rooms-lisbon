# Vendored ECC subset

Source: https://github.com/affaan-m/ECC, version 2.2.3, commit `4adeee6`. MIT License (copy in `ECC-LICENSE`).

## Included (project level, used by every Claude Code session in this repo)

| Kind | Items |
|---|---|
| Agents (13) | architect, planner, code-architect, tdd-guide, swift-build-resolver, build-error-resolver, refactor-cleaner, swift-reviewer, code-reviewer, security-reviewer, pr-test-analyzer, a11y-architect, doc-updater |
| Skills (28) | Swift/iOS: swift-concurrency-6-2, swift-protocol-di-testing, swiftui-patterns, swift-actor-persistence, liquid-glass-design, foundation-models-on-device, ios-icon-gen. Engineering: tdd-workflow, verification-loop, search-first, coding-standards, hexagonal-architecture, api-design, architecture-decision-records, ai-regression-testing, eval-harness, plan-orchestrate, git-workflow, conventional-commit-review, docs-governance, context-budget, strategic-compact. LLM: prompt-caching-strategy, cost-aware-llm-pipeline, regex-vs-llm-structured-text. Security: ecc-security-review (renamed from `security-review` to avoid shadowing the built-in skill), security-scan |
| Rules | `rules/ecc/common`, `rules/ecc/swift` (path-scoped, load automatically) |

## Deliberately not included at project level

- **Hooks** (about 30 node scripts on every tool call, prompt, compaction, Stop and SessionEnd): they would run in every session of
  this repo, including cloud sessions, and conflict with the repository's own Stop hook. Use them through the user-level plugin
  install (`scripts/install-ecc-user.sh`) if you want them.
- Other languages and stacks (web, Python, Go, Rust, Kotlin, …), other harnesses (Cursor, Codex, Gemini, …), MCP configs, `ecc2/`,
  dashboards: not relevant to an iOS app.
- Skills whose names collide with built-in ones were renamed (`security-review` → `ecc-security-review`).

## Updating

```bash
git clone --depth 1 https://github.com/affaan-m/ECC /tmp/ecc
# re-copy the same lists from /tmp/ecc/{agents,skills,rules}, review the diff, commit
```

## User level ("top level", all your projects)

Run `scripts/install-ecc-user.sh` on your Mac. It adds the `ecc` marketplace and enables the `ecc@ecc` plugin in
`~/.claude/settings.json` (agents, skills, commands, hooks), and copies the common and Swift rules into `~/.claude/rules/ecc/`.
