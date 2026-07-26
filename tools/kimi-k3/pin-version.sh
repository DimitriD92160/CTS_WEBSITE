#!/usr/bin/env bash
#
# pin-version.sh — gather LOCAL evidence of which Claude Code version worked,
# then pin that version and disable automatic updates.
#
#   ./pin-version.sh                 # evidence only, changes nothing
#   ./pin-version.sh --pin 2.0.14    # pin an explicitly chosen version
#   ./pin-version.sh --no-update     # only apply the update controls
#
# This script never picks a version for you. Your own rule: pin the exact
# locally evidenced working version, never one copied from another machine.
set -euo pipefail

CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$CLAUDE_DIR/backups/k3-pin-$STAMP"
PIN_VERSION=""
DO_PIN=0
DO_UPDATE_CONTROLS=1

while [[ $# -gt 0 ]]; do
  case "$1" in
    --pin) PIN_VERSION="${2:-}"; DO_PIN=1; shift 2 ;;
    --no-update) DO_PIN=0; shift ;;
    *) printf 'unknown arg: %s\n' "$1" >&2; exit 2 ;;
  esac
done

say()  { printf '\033[1;36m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }

CURRENT="$(claude --version 2>/dev/null | awk '{print $1}' || echo unknown)"
say "Currently installed: $CURRENT"

# ---------------------------------------------------------------------------
# Evidence gathering
# ---------------------------------------------------------------------------
say "Evidence of previously installed versions (local only)"

echo
echo "--- npm cache (~/.npm/_cacache) ---"
if [[ -d "$HOME/.npm/_cacache" ]]; then
  grep -rhoE '"@anthropic-ai/claude-code@[0-9]+\.[0-9]+\.[0-9]+"' \
    "$HOME/.npm/_cacache/index-v5" 2>/dev/null \
    | tr -d '"' | sed 's|@anthropic-ai/claude-code@||' | sort -uV | sed 's/^/    /' \
    || echo "    (none found)"
else
  echo "    (no npm cache)"
fi

echo
echo "--- npm install log (~/.npm/_logs) ---"
grep -rhoE 'claude-code@[0-9]+\.[0-9]+\.[0-9]+' "$HOME/.npm/_logs" 2>/dev/null \
  | sed 's|claude-code@||' | sort -uV | sed 's/^/    /' || echo "    (none found)"

echo
echo "--- native installer versions dir ---"
for d in "$HOME/.local/share/claude/versions" "$HOME/.claude/local/versions"; do
  if [[ -d "$d" ]]; then
    echo "    $d:"
    ls -lt "$d" 2>/dev/null | awk 'NR>1 {printf "      %-14s %s %s %s\n", $9, $6, $7, $8}'
  fi
done

echo
echo "--- homebrew ---"
if command -v brew >/dev/null 2>&1; then
  brew list --versions claude-code 2>/dev/null | sed 's/^/    /' || echo "    (not a brew install)"
  ls -lt "$(brew --cellar 2>/dev/null)/claude-code" 2>/dev/null | awk 'NR>1 {print "    "$9"  "$6" "$7}' || true
else
  echo "    (brew not installed)"
fi

echo
echo "--- shell history ---"
for h in "$HOME/.zsh_history" "$HOME/.bash_history"; do
  [[ -f "$h" ]] || continue
  echo "    $h:"
  grep -aoE '(claude-code@|claude install |claude update)[0-9A-Za-z.@ -]*' "$h" 2>/dev/null \
    | sort -u | tail -20 | sed 's/^/      /' || true
done

echo
echo "--- session transcripts (version field, with dates) ---"
if [[ -d "$CLAUDE_DIR/projects" ]]; then
  find "$CLAUDE_DIR/projects" -name '*.jsonl' -mtime -30 2>/dev/null | while read -r f; do
    v="$(grep -ohE '"version":"[0-9]+\.[0-9]+\.[0-9]+"' "$f" 2>/dev/null | head -1 | sed -E 's/.*"([0-9.]+)".*/\1/')"
    [[ -n "$v" ]] && printf '    %s  %s\n' "$(stat -f '%Sm' -t '%Y-%m-%d' "$f" 2>/dev/null || echo '?')" "$v"
  done | sort -u | sed -n '1,40p'
else
  echo "    (no transcripts)"
fi

echo
say "Look for the newest version whose transcripts predate the failure by ~5 days."
say "Re-run with:  ./pin-version.sh --pin <that.version>"

# ---------------------------------------------------------------------------
# Pinning
# ---------------------------------------------------------------------------
mkdir -p "$BACKUP_DIR"

if (( DO_PIN )); then
  [[ "$PIN_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "--pin needs a full x.y.z version"
  say "Pinning Claude Code to $PIN_VERSION"

  CLAUDE_REAL="$(readlink -f "$(command -v claude)")"
  if [[ "$CLAUDE_REAL" == *"node_modules/@anthropic-ai/claude-code"* ]] \
     || npm ls -g --depth=0 2>/dev/null | grep -q '@anthropic-ai/claude-code'; then
    say "method: npm global"
    npm install -g "@anthropic-ai/claude-code@$PIN_VERSION"
  elif command -v brew >/dev/null 2>&1 && brew list --versions claude-code >/dev/null 2>&1; then
    say "method: homebrew"
    brew pin claude-code
    warn "brew cannot install an arbitrary old version without a versioned formula;"
    warn "if $PIN_VERSION is not the installed one, switch to the npm or native install."
  elif [[ -d "$HOME/.local/share/claude/versions/$PIN_VERSION" ]]; then
    say "method: native installer (repointing symlink)"
    ln -sfn "$HOME/.local/share/claude/versions/$PIN_VERSION" "$HOME/.local/share/claude/current"
  else
    die "could not determine a pinning method for $PIN_VERSION; inspect the evidence above."
  fi
  say "now installed: $(claude --version 2>/dev/null | head -1)"
fi

# ---------------------------------------------------------------------------
# Update controls (belt and braces — versions honour different mechanisms)
# ---------------------------------------------------------------------------
if (( DO_UPDATE_CONTROLS )); then
  say "Disabling automatic updates"

  # 1. settings.json
  SETTINGS="$CLAUDE_DIR/settings.json"
  [[ -f "$SETTINGS" ]] && cp -p "$SETTINGS" "$BACKUP_DIR/settings.json"
  /usr/bin/python3 - "$SETTINGS" <<'PY'
import json, os, sys
path = sys.argv[1]
try:
    with open(path) as fh:
        cfg = json.load(fh)
except Exception:
    cfg = {}
cfg["autoUpdates"] = False
env = cfg.setdefault("env", {})
env["DISABLE_AUTOUPDATER"] = "1"
os.makedirs(os.path.dirname(path), exist_ok=True)
with open(path, "w") as fh:
    json.dump(cfg, fh, indent=2)
    fh.write("\n")
print(f"    settings.json: autoUpdates=false, env.DISABLE_AUTOUPDATER=1  ({path})")
PY

  # 2. native config, if this release supports it
  if claude config set -g autoUpdates false >/dev/null 2>&1; then
    echo "    claude config: autoUpdates=false"
  else
    echo "    claude config: key not supported on this release (settings.json still applies)"
  fi

  # 3. shell env — applies to the plain `claude` command too, which is the
  #    intent: no background self-replacement of the pinned binary.
  for rc in "$HOME/.zshrc" "$HOME/.bashrc"; do
    [[ -f "$rc" ]] || continue
    cp -p "$rc" "$BACKUP_DIR/$(basename "$rc")"
    if ! grep -q 'DISABLE_AUTOUPDATER' "$rc"; then
      {
        echo ''
        echo '# --- k3: pin Claude Code, disable auto-update ---'
        echo 'export DISABLE_AUTOUPDATER=1'
      } >> "$rc"
      echo "    $rc: exported DISABLE_AUTOUPDATER=1"
    else
      echo "    $rc: already set"
    fi
  done

  # 4. package-manager background updates
  if command -v brew >/dev/null 2>&1; then
    brew list --versions claude-code >/dev/null 2>&1 && brew pin claude-code 2>/dev/null \
      && echo "    brew: claude-code pinned"
    if brew autoupdate status >/dev/null 2>&1; then
      warn "brew autoupdate is active; 'brew autoupdate delete' stops background upgrades."
    fi
  fi

  say "Backups of modified files: $BACKUP_DIR"
fi

echo
say "Verify with:  claude --version && claude config get autoUpdates"
