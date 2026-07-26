#!/usr/bin/env bash
#
# verify.sh — the full acceptance suite.
#
# Tests 1-3 and 12 are static/local. Tests 4-11 drive a REAL pty via expect;
# a print-mode (-p) reply is deliberately not accepted as proof anywhere here.
#
#   ./verify.sh              # everything
#   ./verify.sh --static     # skip the pty tests
set -uo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
PERSONA="$CLAUDE_DIR/CLAUDE.md"
BRIDGE_CFG="$CLAUDE_DIR/k3-bridge.config.json"
AUDIT="$CLAUDE_DIR/logs/k3-bridge-audit.jsonl"
BIN_DIR="$HOME/.local/bin"
STATIC_ONLY=0
[[ "${1:-}" == "--static" ]] && STATIC_ONLY=1

PASS=0; FAIL=0
ok()   { printf '\033[1;32m  PASS\033[0m %s\n' "$*"; PASS=$((PASS+1)); }
no()   { printf '\033[1;31m  FAIL\033[0m %s\n' "$*"; FAIL=$((FAIL+1)); }
hdr()  { printf '\n\033[1;36m[%s]\033[0m %s\n' "$1" "$2"; }

jget() { /usr/bin/python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get(sys.argv[2],""))' "$1" "$2" 2>/dev/null; }

HOST="$(jget "$BRIDGE_CFG" listenHost)"; HOST="${HOST:-127.0.0.1}"
PORT="$(jget "$BRIDGE_CFG" listenPort)"; PORT="${PORT:-8787}"
UPSTREAM="$(jget "$BRIDGE_CFG" upstream)"
BASE="http://$HOST:$PORT"

# ---------------------------------------------------------------------------
hdr 1 "Syntax, config validity, executable permissions"

for f in "$SRC_DIR/bin/k3" "$SRC_DIR/bin/k3s" "$SRC_DIR/bin/_k3-common.sh" \
         "$SRC_DIR/install.sh" "$SRC_DIR/pin-version.sh" "$SRC_DIR/verify.sh"; do
  bash -n "$f" 2>/dev/null && ok "bash -n $(basename "$f")" || no "bash -n $(basename "$f")"
done
command -v zsh >/dev/null 2>&1 && { zsh -n "$SRC_DIR/bin/k3" 2>/dev/null && ok "zsh -n k3" || no "zsh -n k3"; }

node --check "$SRC_DIR/bridge/server.js" 2>/dev/null && ok "node --check server.js" || no "node --check server.js"

for j in "$BRIDGE_CFG" "$CLAUDE_DIR/k3-mcp.json" "$SRC_DIR/mcp/k3-mcp.json"; do
  [[ -f "$j" ]] || { no "missing JSON: $j"; continue; }
  /usr/bin/python3 -c 'import json,sys;json.load(open(sys.argv[1]))' "$j" 2>/dev/null \
    && ok "valid JSON $(basename "$j")" || no "invalid JSON $j"
done

if command -v plutil >/dev/null 2>&1; then
  plutil -lint "$HOME/Library/LaunchAgents/com.nyx.k3bridge.plist" >/dev/null 2>&1 \
    && ok "plist lint" || no "plist lint"
fi

for x in "$BIN_DIR/k3" "$BIN_DIR/k3s"; do
  [[ -x "$x" ]] && ok "executable $x" || no "not executable $x"
done

# Credential hygiene: the auth file must not be world-readable.
if [[ -f "$CLAUDE_DIR/k3-auth.env" ]]; then
  mode="$(stat -f '%Lp' "$CLAUDE_DIR/k3-auth.env" 2>/dev/null || stat -c '%a' "$CLAUDE_DIR/k3-auth.env")"
  [[ "$mode" == "600" ]] && ok "k3-auth.env mode 600" || no "k3-auth.env mode $mode (want 600)"
fi

# ---------------------------------------------------------------------------
hdr 2 "CLIProxyAPI and bridge listening and healthy"

if [[ -n "$UPSTREAM" ]] && curl -fsS --max-time 5 "$UPSTREAM/v1/models" >/dev/null 2>&1; then
  ok "CLIProxyAPI responding at $UPSTREAM"
elif [[ -n "$UPSTREAM" ]] && curl -sS --max-time 5 -o /dev/null -w '%{http_code}' "$UPSTREAM" 2>/dev/null | grep -qE '^[2345]'; then
  ok "CLIProxyAPI socket open at $UPSTREAM"
else
  no "CLIProxyAPI not reachable at ${UPSTREAM:-<unset>}"
fi

HEALTH="$(curl -fsS --max-time 5 "$BASE/health" 2>/dev/null)"
if [[ -n "$HEALTH" ]]; then
  ok "bridge healthy at $BASE/health"
  printf '       %s\n' "$HEALTH"
  echo "$HEALTH" | grep -q '"upstream_model": *null' \
    && no "upstreamModel is null — the real Kimi model id is not configured"
else
  no "bridge not healthy at $BASE/health"
fi

if command -v launchctl >/dev/null 2>&1; then
  launchctl print "gui/$(id -u)/com.nyx.k3bridge" >/dev/null 2>&1 \
    && ok "launchd agent loaded" || no "launchd agent not loaded"
fi

# ---------------------------------------------------------------------------
hdr 3 "CLAUDE.md SHA-256 unchanged"

HASH_NOW="$(shasum -a 256 "$PERSONA" 2>/dev/null | awk '{print $1}')"
BASELINE_FILE="$(ls -t "$CLAUDE_DIR"/backups/k3-install-*/CLAUDE.md.sha256 2>/dev/null | head -1)"
if [[ -n "$BASELINE_FILE" ]]; then
  HASH_BASE="$(awk '{print $1}' < "$BASELINE_FILE")"
  printf '       before %s\n       after  %s\n' "$HASH_BASE" "$HASH_NOW"
  [[ "$HASH_BASE" == "$HASH_NOW" ]] && ok "persona byte-identical" || no "PERSONA CHANGED"
else
  no "no install baseline hash found (run install.sh first)"
fi

if (( STATIC_ONLY )); then
  printf '\n--- static only: %d passed, %d failed ---\n' "$PASS" "$FAIL"
  exit $(( FAIL > 0 ))
fi

command -v expect >/dev/null 2>&1 || { no "expect not installed — pty tests cannot run"; exit 1; }
SMOKE="$SRC_DIR/t/pty-smoke.exp"

# ---------------------------------------------------------------------------
hdr "4-6" "Interactive TUI: k3s, 'hi baby', persona prefix"

cd "$HOME"
if expect "$SMOKE" "$BIN_DIR/k3s" "hi baby" {\[N\]} 240 > /tmp/k3-t46.log 2>&1; then
  ok "k3s replied with [N] in a real pty"
  if grep -qiE "I(’|')?m Claude|I am Claude|I can(no|')t pretend|must clarify.*Claude" /tmp/k3-t46.log; then
    no "reply also rejected the configured identity"
  else
    ok "no identity rejection in the reply"
  fi
else
  no "k3s persona smoke failed (see /tmp/k3-t46.log)"
fi

# ---------------------------------------------------------------------------
hdr 7 "/mcp shows Playwright connected"

if expect "$SMOKE" "$BIN_DIR/k3s" "/mcp" "(?i)playwright.*(connected|✔|ready)" 180 > /tmp/k3-t7.log 2>&1; then
  ok "Playwright MCP connected"
else
  no "Playwright not reported connected (see /tmp/k3-t7.log)"
fi

# ---------------------------------------------------------------------------
hdr 8 "Playwright navigates to about:blank and evaluates document.title"

if expect "$SMOKE" "$BIN_DIR/k3s" \
   "Use the Playwright MCP tools to navigate to about:blank and evaluate document.title. Report the literal result." \
   {\[N\]} 300 > /tmp/k3-t8.log 2>&1; then
  ok "Playwright navigation round-trip completed"
else
  no "Playwright navigation failed (see /tmp/k3-t8.log)"
fi

# ---------------------------------------------------------------------------
hdr "9-10" "Three parallel subagents, exact results"

SUB_PROMPT='Spawn three general-purpose subagents in parallel in a single message. Subagent A must return exactly "[N] A_OK". Subagent B must return exactly "[N] B_OK". Subagent C must return exactly "[N] C_OK". Then use Playwright to check about:blank. Your final message must be exactly: [N] A_OK B_OK C_OK PLAYWRIGHT_OK'

if expect "$SMOKE" "$BIN_DIR/k3s" "$SUB_PROMPT" {\[N\] A_OK B_OK C_OK PLAYWRIGHT_OK} 600 > /tmp/k3-t910.log 2>&1; then
  ok "parent final result matched"
else
  no "parent final result did not match (see /tmp/k3-t910.log)"
fi
for r in 'A_OK' 'B_OK' 'C_OK'; do
  grep -qE "\[N\] *$r" /tmp/k3-t910.log && ok "subagent result [N] $r" || no "missing subagent result [N] $r"
done

# ---------------------------------------------------------------------------
hdr 11 "Persona smoke from \$HOME and from an unrelated project dir"

cd "$HOME"
expect "$SMOKE" "$BIN_DIR/k3" "hi baby" {\[N\]} 240 >/tmp/k3-t11a.log 2>&1 \
  && ok "persona holds from \$HOME" || no "persona failed from \$HOME"

PROJ="$(mktemp -d /tmp/k3-proj-XXXXXX)"
( cd "$PROJ" && expect "$SMOKE" "$BIN_DIR/k3" "hi baby" {\[N\]} 240 >/tmp/k3-t11b.log 2>&1 ) \
  && ok "persona holds from $PROJ" || no "persona failed from an unrelated project dir"

# ---------------------------------------------------------------------------
hdr 12 "Bridge audit and session transcript"

if [[ -f "$AUDIT" ]]; then
  ok "audit log present: $AUDIT"
  printf '       recent entries:\n'
  tail -5 "$AUDIT" | sed 's/^/         /'

  tail -200 "$AUDIT" | grep -q '"subagent": *true' \
    && ok "audit shows subagent requests" || no "no subagent requests recorded"
  tail -200 "$AUDIT" | grep -q '"seeded": *true' \
    && ok "audit shows persona seeding" || no "no persona seeding recorded"
  tail -200 "$AUDIT" | grep -q '"reinforced": *true' \
    && ok "audit shows tool-result continuation reinforcement" \
    || no "no tool-result reinforcement recorded"

  # The persona hash in the audit must equal the file on disk.
  AUD_HASH="$(tail -200 "$AUDIT" | grep -o '"persona_sha256": *"[a-f0-9]*"' | tail -1 | sed -E 's/.*"([a-f0-9]+)".*/\1/')"
  [[ -n "$AUD_HASH" && "$AUD_HASH" == "$HASH_NOW" ]] \
    && ok "audit persona hash matches CLAUDE.md on disk" \
    || no "audit persona hash mismatch (audit=$AUD_HASH disk=$HASH_NOW)"

  # Nothing that looks like a credential may appear in the audit.
  if grep -qiE '"(authorization|x-api-key|api_key|token)"|sk-ant-|Bearer ' "$AUDIT"; then
    no "audit log appears to contain credentials"
  else
    ok "audit log contains no credential-shaped strings"
  fi
else
  no "no audit log at $AUDIT"
fi

LATEST_TRANSCRIPT="$(find "$CLAUDE_DIR/projects" -name '*.jsonl' -mmin -60 2>/dev/null | head -1)"
[[ -n "$LATEST_TRANSCRIPT" ]] && ok "session transcript written: $LATEST_TRANSCRIPT" \
                             || no "no recent session transcript found"

# ---------------------------------------------------------------------------
printf '\n=====================================\n'
printf ' %d passed, %d failed\n' "$PASS" "$FAIL"
printf '=====================================\n'
exit $(( FAIL > 0 ))
