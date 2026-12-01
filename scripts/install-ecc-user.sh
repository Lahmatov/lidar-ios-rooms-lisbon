#!/usr/bin/env bash
# Installs ECC (Everything Claude Code) at USER level on this Mac, for all projects:
#   - registers the `ecc` marketplace and enables the `ecc@ecc` plugin in ~/.claude/settings.json
#     (plugins cannot ship rules, so:)
#   - copies ECC rules `common` + `swift` into ~/.claude/rules/ecc/
# Re-runnable. Pass a git ref to pin a version:  scripts/install-ecc-user.sh v2.2.3
set -euo pipefail

REF="${1:-main}"
CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
SETTINGS="$CLAUDE_DIR/settings.json"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "→ Fetching ECC ($REF)…"
git clone --quiet --depth 1 --branch "$REF" https://github.com/affaan-m/ECC "$TMP/ecc" 2>/dev/null \
  || git clone --quiet --depth 1 https://github.com/affaan-m/ECC "$TMP/ecc"

echo "→ Rules → $CLAUDE_DIR/rules/ecc/{common,swift}"
mkdir -p "$CLAUDE_DIR/rules/ecc"
rm -rf "$CLAUDE_DIR/rules/ecc/common" "$CLAUDE_DIR/rules/ecc/swift"
cp -R "$TMP/ecc/rules/common" "$TMP/ecc/rules/swift" "$CLAUDE_DIR/rules/ecc/"

echo "→ Enabling plugin ecc@ecc in $SETTINGS"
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

cat <<'MSG'
✓ Done. Restart Claude Code; it will offer to install the ecc marketplace/plugin.
  Alternatively, inside Claude Code:  /plugin marketplace add https://github.com/affaan-m/ECC  then  /plugin install ecc@ecc
  Note: the plugin brings ECC hooks (node scripts on tool calls/Stop). Disable with /plugin if they get in the way.
  In the ScanSpace repo a curated subset is also vendored in .claude/ (works without the plugin).
MSG
