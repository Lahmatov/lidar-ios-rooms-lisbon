#!/usr/bin/env bash
# Installs ALL of ECC (Everything Claude Code, https://github.com/affaan-m/ECC) at USER level
# (~/.claude), for every project and every language. Claude Code then picks agents, skills and
# rules on its own from your task description:
#   - 72 agents (each pins its model: opus for planning/architecture, sonnet for review/build, haiku for docs)
#   - 328 skills (auto-invoked by their descriptions)
#   - 99 commands
#   - rules for all languages (angular … typescript), path-scoped: each pack loads only for matching files
#
# Uses ECC's own installer (profile "full", target "claude"). Hooks are OFF by default.
#
#   scripts/install-ecc-user.sh               # full install, no hooks (recommended)
#   scripts/install-ecc-user.sh --hooks       # full install + ECC hook runtime (node scripts on tool calls/Stop)
#   scripts/install-ecc-user.sh --dry-run     # show what would be installed
#   scripts/install-ecc-user.sh --plugin      # instead: enable the native ecc@ecc plugin in ~/.claude/settings.json
#   ECC_REF=main scripts/install-ecc-user.sh  # another version (default: pinned, reviewed tag)
#
# Don't combine --plugin with the full install (ECC warns against stacking: duplicate skills/commands).
# Requires git, Node.js 18+ and npm (brew install node).
set -euo pipefail

ECC_REF="${ECC_REF:-v2.2.3}"
MODE="full"
HOOKS="--no-hooks"
DRY=""
for arg in "$@"; do
  case "$arg" in
    --hooks) HOOKS="--enable-hooks" ;;
    --dry-run) DRY="--dry-run" ;;
    --plugin) MODE="plugin" ;;
    -h|--help) sed -n '2,21p' "$0"; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
SETTINGS="$CLAUDE_DIR/settings.json"

if [[ "$MODE" == "plugin" ]]; then
  echo "→ Enabling native plugin ecc@ecc in $SETTINGS"
  mkdir -p "$CLAUDE_DIR"
  [[ -f "$SETTINGS" ]] && cp "$SETTINGS" "$SETTINGS.bak-$(date +%Y%m%d%H%M%S)"
  /usr/bin/python3 - "$SETTINGS" <<'PY'
import json, os, sys
path = sys.argv[1]
data = {}
if os.path.exists(path):
    with open(path) as f:
        text = f.read().strip()
        data = json.loads(text) if text else {}
data.setdefault("extraKnownMarketplaces", {})["ecc"] = {"source": {"source": "github", "repo": "affaan-m/ECC"}}
data.setdefault("enabledPlugins", {})["ecc@ecc"] = True
with open(path, "w") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
PY
  echo "✓ Restart Claude Code. Plugins cannot ship rules; run this script without --plugin is NOT advised on top (stacking)."
  echo "  Copy rule packs manually if needed: cp -R <ECC>/rules/<lang> $CLAUDE_DIR/rules/ecc/"
  exit 0
fi

command -v node >/dev/null || { echo "Node.js is required: brew install node" >&2; exit 1; }
node -e 'process.exit(parseInt(process.versions.node) >= 18 ? 0 : 1)' || { echo "Node.js 18+ required" >&2; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
echo "→ Fetching ECC $ECC_REF…"
git clone --quiet --depth 1 --branch "$ECC_REF" https://github.com/affaan-m/ECC "$TMP/ecc" 2>/dev/null || {
  echo "  tag $ECC_REF not found, using main" >&2
  git clone --quiet --depth 1 https://github.com/affaan-m/ECC "$TMP/ecc"
}

echo "→ Installing ECC profile 'full' into $CLAUDE_DIR ($HOOKS ${DRY})"
mkdir -p "$CLAUDE_DIR"
[[ -z "$DRY" && -f "$SETTINGS" ]] && cp "$SETTINGS" "$SETTINGS.bak-$(date +%Y%m%d%H%M%S)" && cp "$SETTINGS" "$TMP/settings.before.json"
# ECC's installer runs `npm install --ignore-scripts` (no dependency install scripts) and copies files.
(cd "$TMP/ecc" && ./install.sh --profile full --target claude "$HOOKS" ${DRY:+"$DRY"})

# ECC sets "includeCoAuthoredBy": false in settings.json. Keep whatever you had before.
if [[ -z "$DRY" && -f "$SETTINGS" ]]; then
  /usr/bin/python3 - "$SETTINGS" "$TMP/settings.before.json" <<'PY'
import json, os, sys
path, before_path = sys.argv[1], sys.argv[2]
with open(path) as f:
    data = json.load(f)
before = {}
if os.path.exists(before_path):
    with open(before_path) as f:
        text = f.read().strip()
        before = json.loads(text) if text else {}
key = "includeCoAuthoredBy"
if key in before:
    data[key] = before[key]
else:
    data.pop(key, None)
with open(path, "w") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
PY
fi

# Don't shadow Claude Code's built-in /security-review: rename ECC's skill to ecc-security-review.
if [[ -z "$DRY" && -d "$CLAUDE_DIR/skills/security-review" ]]; then
  rm -rf "$CLAUDE_DIR/skills/ecc-security-review"
  mv "$CLAUDE_DIR/skills/security-review" "$CLAUDE_DIR/skills/ecc-security-review"
  sed -i.bak '0,/^name: security-review/s//name: ecc-security-review/' "$CLAUDE_DIR/skills/ecc-security-review/SKILL.md"
  rm -f "$CLAUDE_DIR/skills/ecc-security-review/SKILL.md.bak"
fi

# Same for commands that collide with Claude Code built-ins (e.g. /code-review): prefix with "ecc-".
if [[ -z "$DRY" ]]; then
  for builtin in code-review security-review simplify init loop run; do
    if [[ -f "$CLAUDE_DIR/commands/$builtin.md" ]]; then
      mv "$CLAUDE_DIR/commands/$builtin.md" "$CLAUDE_DIR/commands/ecc-$builtin.md"
    fi
  done
fi

if [[ -z "$DRY" ]]; then
  cat <<MSG
✓ ECC installed at user level: $CLAUDE_DIR/{agents,skills,commands,rules/ecc}
  Restart Claude Code. Agents/skills are chosen automatically from your task; you can also ask by name
  (e.g. "use the swift-reviewer agent", "/tdd").
  Renamed to avoid shadowing Claude Code built-ins: skill security-review -> ecc-security-review,
  command /code-review -> /ecc-code-review (built-in /code-review and /security-review keep working).
  Uninstall/update state: $CLAUDE_DIR/ecc/install-state.json
MSG
fi
