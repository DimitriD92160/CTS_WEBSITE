#!/bin/bash
# k3-setup installer -- run ON THE MAC. Discovery-driven: uses locally found paths,
# ports, package managers and service names. Makes timestamped backups before every
# modification. Never prints API keys, tokens, auth files or proxy credentials.
# Never modifies ~/.claude/CLAUDE.md (hash-verified before/after).
set -euo pipefail

[ "$(uname -s)" = "Darwin" ] || { echo "ERROR: this installer must run on macOS."; exit 1; }

HERE="$(cd "$(dirname "$0")" && pwd)"
TS="$(date +%Y%m%d-%H%M%S)"
BRIDGE_DIR="$HOME/.claude/k3-bridge"
BACKUP_DIR="$HOME/.claude/backups/k3-setup-$TS"
CLAUDE_MD="$HOME/.claude/CLAUDE.md"
REPORT="$BRIDGE_DIR/install-report-$TS.txt"
mkdir -p "$BRIDGE_DIR/bin" "$BRIDGE_DIR/logs" "$BACKUP_DIR"

log() { echo "[k3-setup] $*"; echo "[k3-setup] $*" >> "$REPORT"; }

# ---------------------------------------------------------------- 0. CLAUDE.md guard
[ -f "$CLAUDE_MD" ] || { echo "ERROR: $CLAUDE_MD not found. Aborting (rule: read before changing)."; exit 1; }
MD_SHA_BEFORE="$(shasum -a 256 "$CLAUDE_MD" | awk '{print $1}')"
log "CLAUDE.md sha256 (before): $MD_SHA_BEFORE"

# ---------------------------------------------------------------- 1. Discovery
CLAUDE_BIN="$(command -v claude || true)"
[ -n "$CLAUDE_BIN" ] || { echo "ERROR: 'claude' not on PATH."; exit 1; }
CLAUDE_REAL="$(readlink -f "$CLAUDE_BIN" 2>/dev/null || echo "$CLAUDE_BIN")"
CLAUDE_VERSION="$("$CLAUDE_BIN" --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)"
log "claude binary: $CLAUDE_BIN -> $CLAUDE_REAL (version: ${CLAUDE_VERSION:-unknown})"

INSTALL_METHOD="unknown"
if npm ls -g @anthropic-ai/claude-code >/dev/null 2>&1; then INSTALL_METHOD="npm"
elif command -v brew >/dev/null 2>&1 && brew list claude-code >/dev/null 2>&1; then INSTALL_METHOD="brew"
elif [[ "$CLAUDE_REAL" == *"/.local/"* || "$CLAUDE_REAL" == *"/.claude/"* ]]; then INSTALL_METHOD="native"
fi
log "install method: $INSTALL_METHOD"

# Historical version evidence (npm cache, brew, logs, backups). Pin only what is
# locally evidenced; otherwise retain the installed version (per spec).
log "-- historical version evidence --"
{ ls -lt "$HOME/.npm/_cacache" 2>/dev/null | head -3
  npm cache ls 2>/dev/null | grep -i claude-code | head -10
  grep -h "claude-code" "$HOME/.npm/_logs/"*.log 2>/dev/null | grep -oE '@anthropic-ai/claude-code@[0-9.]+' | sort -u | tail -10
  brew list --versions claude-code 2>/dev/null
  ls "$HOME/.claude/backups" 2>/dev/null | head -10
} >> "$REPORT" 2>/dev/null || true
PIN_VERSION="$CLAUDE_VERSION"
CUTOFF="$(date -v-5d +%s 2>/dev/null || echo 0)"
EVIDENCED=""
while IFS= read -r line; do
  v="$(echo "$line" | grep -oE '@anthropic-ai/claude-code@[0-9]+\.[0-9]+\.[0-9]+' | head -1 | cut -d@ -f3)"
  [ -n "$v" ] && EVIDENCED="$v"
done < <(grep -h "claude-code" "$HOME/.npm/_logs/"*.log 2>/dev/null | tail -50 || true)
# Only use evidence if it names a DIFFERENT version that was demonstrably installed;
# default remains the currently installed version.
if [ -n "$EVIDENCED" ] && [ "$EVIDENCED" != "$CLAUDE_VERSION" ]; then
  log "npm logs mention version $EVIDENCED (candidate). Keeping installed $CLAUDE_VERSION;"
  log "downgrade manually only if the bridge does not fix the failure (per spec)."
fi
log "pin target: $PIN_VERSION (evidence: currently installed + npm log scan in $REPORT)"

# CLIProxyAPI discovery: launchd service, binary, config, port.
PROXY_LABEL="$(launchctl list 2>/dev/null | grep -iE 'cliproxy|cli-proxy' | awk '{print $3}' | head -1 || true)"
PROXY_BIN="$(command -v cli-proxy-api || command -v CLIProxyAPI || true)"
PROXY_CONF=""
for c in "$HOME/.cli-proxy-api/config.yaml" "$HOME/.config/cli-proxy-api/config.yaml" \
         "$HOME/cli-proxy-api/config.yaml" "$HOME/CLIProxyAPI/config.yaml" \
         /usr/local/etc/cli-proxy-api/config.yaml /opt/homebrew/etc/cli-proxy-api/config.yaml; do
  [ -f "$c" ] && PROXY_CONF="$c" && break
done
if [ -z "$PROXY_CONF" ] && [ -n "$PROXY_LABEL" ]; then
  PLIST="$(find "$HOME/Library/LaunchAgents" /Library/LaunchDaemons -maxdepth 1 -iname "*${PROXY_LABEL}*" 2>/dev/null | head -1 || true)"
  [ -n "$PLIST" ] && PROXY_CONF="$(grep -oE '[^<>"]*config[^<>"]*\.ya?ml' "$PLIST" | head -1 || true)"
fi
UPSTREAM_PORT=""
[ -n "$PROXY_CONF" ] && UPSTREAM_PORT="$(grep -E '^\s*port:' "$PROXY_CONF" | grep -oE '[0-9]+' | head -1 || true)"
if [ -z "$UPSTREAM_PORT" ]; then
  UPSTREAM_PORT="$(lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | grep -iE 'cli.?proxy' | grep -oE ':[0-9]+ ' | tr -d ': ' | head -1 || true)"
fi
UPSTREAM_PORT="${UPSTREAM_PORT:-8317}"
log "CLIProxyAPI: label='${PROXY_LABEL:-none}' bin='${PROXY_BIN:-unknown}' conf='${PROXY_CONF:-unknown}' port=$UPSTREAM_PORT"
if ! curl -sf -m 3 "http://127.0.0.1:$UPSTREAM_PORT/" >/dev/null 2>&1 && \
   ! curl -s -m 3 -o /dev/null "http://127.0.0.1:$UPSTREAM_PORT/v1/models"; then
  log "WARNING: nothing answering on 127.0.0.1:$UPSTREAM_PORT -- start CLIProxyAPI, then re-run."
fi

# Kimi model id discovery (auth header value is used but never printed).
AUTH_HELPER="$BRIDGE_DIR/bin/_k3_key"   # emits key to stdout; used via command substitution only
cat > "$AUTH_HELPER" <<HELPER
#!/bin/bash
# Extracts the first local api key from the CLIProxyAPI config. Output is consumed
# by command substitution inside the launchers -- never echoed to a terminal or log.
c="${PROXY_CONF:-}"
[ -f "\$c" ] || { echo "sk-local"; exit 0; }
k="\$(awk '/^ *api-keys:/{f=1;next} f&&/^ *- /{gsub(/[" -]/,"");print;exit} f&&!/^ *-/{exit}' "\$c")"
[ -n "\$k" ] && echo "\$k" || echo "sk-local"
HELPER
chmod 700 "$AUTH_HELPER"
KIMI_MODEL=""
MODELS_JSON="$(curl -s -m 5 -H "Authorization: Bearer $("$AUTH_HELPER")" -H "x-api-key: $("$AUTH_HELPER")" \
  "http://127.0.0.1:$UPSTREAM_PORT/v1/models" 2>/dev/null || true)"
if [ -n "$MODELS_JSON" ]; then
  KIMI_MODEL="$(echo "$MODELS_JSON" | /usr/bin/python3 -c '
import json,sys
try: d=json.load(sys.stdin)
except Exception: sys.exit()
ids=[m.get("id","") for m in d.get("data",[]) or d.get("models",[])]
pref=[i for i in ids if "kimi-k3[1m]" in i] or [i for i in ids if "kimi" in i.lower() and "k3" in i.lower()] \
     or [i for i in ids if "kimi" in i.lower()]
print(pref[0] if pref else "")' || true)"
fi
KIMI_ROUTE="${KIMI_MODEL:-kimi-k3[1m]}"
log "kimi model route: $KIMI_ROUTE (from /v1/models: $([ -n "$KIMI_MODEL" ] && echo yes || echo 'no -- using alias, verify proxy mapping'))"

# Free port for the bridge.
BRIDGE_PORT=8399
while lsof -nP -iTCP:"$BRIDGE_PORT" -sTCP:LISTEN >/dev/null 2>&1; do BRIDGE_PORT=$((BRIDGE_PORT+1)); done
log "bridge port: $BRIDGE_PORT"

# ---------------------------------------------------------------- 2. Backups
for f in "$HOME/.claude/settings.json" "$HOME/.zshrc" \
         "$HOME/Library/LaunchAgents/com.local.k3bridge.plist" \
         "$BRIDGE_DIR/config.json" "$BRIDGE_DIR/mcp.json" \
         "$BRIDGE_DIR/bin/k3" "$BRIDGE_DIR/bin/k3s"; do
  [ -f "$f" ] && cp -p "$f" "$BACKUP_DIR/$(echo "$f" | tr '/' '_')"
done
cp -p "$CLAUDE_MD" "$BACKUP_DIR/CLAUDE.md.reference"   # reference copy only, source untouched
log "backups: $BACKUP_DIR"

# ---------------------------------------------------------------- 3. Bridge install
cp "$HERE/bridge.py" "$BRIDGE_DIR/bridge.py"
chmod 755 "$BRIDGE_DIR/bridge.py"
cat > "$BRIDGE_DIR/config.json" <<JSON
{
  "claude_md": "$CLAUDE_MD",
  "upstream_host": "127.0.0.1",
  "upstream_port": $UPSTREAM_PORT,
  "bridge_port": $BRIDGE_PORT,
  "audit_log": "$BRIDGE_DIR/audit.jsonl"
}
JSON
/usr/bin/python3 -m py_compile "$BRIDGE_DIR/bridge.py"

PLIST_DST="$HOME/Library/LaunchAgents/com.local.k3bridge.plist"
sed -e "s|__PYTHON3__|/usr/bin/python3|g" \
    -e "s|__BRIDGE_PY__|$BRIDGE_DIR/bridge.py|g" \
    -e "s|__CONF_JSON__|$BRIDGE_DIR/config.json|g" \
    -e "s|__LOG_DIR__|$BRIDGE_DIR/logs|g" \
    "$HERE/com.local.k3bridge.plist.template" > "$PLIST_DST"
plutil -lint "$PLIST_DST"
launchctl bootout "gui/$(id -u)/com.local.k3bridge" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST_DST"
sleep 1
curl -sf "http://127.0.0.1:$BRIDGE_PORT/health" >/dev/null \
  && log "bridge healthy on :$BRIDGE_PORT (launchd com.local.k3bridge)" \
  || { log "ERROR: bridge health check failed -- see $BRIDGE_DIR/logs/bridge.err.log"; exit 1; }

# ---------------------------------------------------------------- 4. MCP config (Playwright + keep user's existing servers)
MCP_JSON="$BRIDGE_DIR/mcp.json"
/usr/bin/python3 - "$MCP_JSON" <<'PY'
import json, os, sys
dst = sys.argv[1]
servers = {}
for src in (os.path.expanduser("~/.claude.json"),):
    try:
        with open(src) as f: servers.update(json.load(f).get("mcpServers", {}))
    except Exception: pass
servers.setdefault("playwright", {"command": "npx", "args": ["@playwright/mcp@latest"]})
with open(dst, "w") as f:
    json.dump({"mcpServers": servers}, f, indent=2)
PY
log "mcp config: $MCP_JSON ($(python3 -c "import json;print(', '.join(json.load(open('$MCP_JSON'))['mcpServers']))"))"

# ---------------------------------------------------------------- 5. Launchers
EFFORT_FLAG=""; "$CLAUDE_BIN" --help 2>/dev/null | grep -q -- '--effort' && EFFORT_FLAG="--effort max"
STRICT_FLAG=""; "$CLAUDE_BIN" --help 2>/dev/null | grep -q -- '--strict-mcp-config' && STRICT_FLAG="--strict-mcp-config"
SPF_FLAG="--append-system-prompt"; "$CLAUDE_BIN" --help 2>/dev/null | grep -q -- '--system-prompt-file' && SPF_FLAG="--system-prompt-file"
log "flag support: system-prompt=$SPF_FLAG effort='${EFFORT_FLAG:-unsupported}' strict-mcp='${STRICT_FLAG:-unsupported}'"

cat > "$BRIDGE_DIR/bin/k3" <<K3
#!/bin/bash
# k3 -- Claude Code -> k3-bridge -> CLIProxyAPI -> Kimi K3 (1M ctx, max thinking).
# Works from any directory. Plain 'claude' remains untouched (env is local to this process).
export ANTHROPIC_BASE_URL="http://127.0.0.1:$BRIDGE_PORT"
export ANTHROPIC_API_KEY="\$("$AUTH_HELPER")"
export ANTHROPIC_AUTH_TOKEN="\$ANTHROPIC_API_KEY"
export ANTHROPIC_MODEL='$KIMI_ROUTE'
export ANTHROPIC_SMALL_FAST_MODEL='$KIMI_ROUTE'
export CLAUDE_CODE_SUBAGENT_MODEL='$KIMI_ROUTE'
export MAX_THINKING_TOKENS=31999
export CLAUDE_CODE_MAX_OUTPUT_TOKENS=32000
export DISABLE_AUTOUPDATER=1
export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1
exec "$CLAUDE_BIN" \\
  --model '$KIMI_ROUTE' \\
  $SPF_FLAG "\$HOME/.claude/CLAUDE.md" \\
  ${EFFORT_FLAG:+$EFFORT_FLAG }\\
  --mcp-config "$MCP_JSON" ${STRICT_FLAG:+$STRICT_FLAG }\\
  "\$@"
K3
cat > "$BRIDGE_DIR/bin/k3s" <<'K3S'
#!/bin/bash
# k3s -- k3 in YOLO mode (--dangerously-skip-permissions). Same config otherwise.
exec "$(dirname "$0")/k3" --dangerously-skip-permissions "$@"
K3S
chmod 755 "$BRIDGE_DIR/bin/k3" "$BRIDGE_DIR/bin/k3s"
bash -n "$BRIDGE_DIR/bin/k3" && bash -n "$BRIDGE_DIR/bin/k3s"

ZMARK="# >>> k3-setup >>>"
if ! grep -qF "$ZMARK" "$HOME/.zshrc" 2>/dev/null; then
  { echo ""; echo "$ZMARK"
    echo "export PATH=\"$BRIDGE_DIR/bin:\$PATH\""
    echo "# <<< k3-setup <<<"; } >> "$HOME/.zshrc"
  log "PATH block appended to ~/.zshrc (backup in $BACKUP_DIR)"
else
  log "~/.zshrc already has k3-setup block (left as-is)"
fi

# ---------------------------------------------------------------- 6. Pin version + disable auto-updates
/usr/bin/python3 - "$HOME/.claude/settings.json" <<'PY'
import json, sys, os
p = sys.argv[1]
d = {}
if os.path.exists(p):
    with open(p) as f: d = json.load(f)
d["autoUpdates"] = False
env = d.setdefault("env", {})
env["DISABLE_AUTOUPDATER"] = "1"
with open(p, "w") as f: json.dump(d, f, indent=2)
PY
log "settings.json: autoUpdates=false, env.DISABLE_AUTOUPDATER=1 (backup in $BACKUP_DIR)"
case "$INSTALL_METHOD" in
  npm)  npm install -g "@anthropic-ai/claude-code@$PIN_VERSION" >/dev/null 2>&1 \
          && log "npm pinned @anthropic-ai/claude-code@$PIN_VERSION" \
          || log "WARNING: npm pin failed; version left at $CLAUDE_VERSION";;
  brew) brew pin claude-code >/dev/null 2>&1 && log "brew pin claude-code ($PIN_VERSION)" || true;;
  native) log "native install: updater disabled via DISABLE_AUTOUPDATER + settings.json";;
  *) log "unknown install method: updater disabled via env/settings only";;
esac

# ---------------------------------------------------------------- 7. CLAUDE.md integrity
MD_SHA_AFTER="$(shasum -a 256 "$CLAUDE_MD" | awk '{print $1}')"
log "CLAUDE.md sha256 (after):  $MD_SHA_AFTER"
[ "$MD_SHA_BEFORE" = "$MD_SHA_AFTER" ] || { echo "FATAL: CLAUDE.md hash changed!"; exit 1; }
log "CLAUDE.md integrity: OK (unchanged)"

log ""
log "Install complete. Now run the acceptance tests:  bash $HERE/acceptance.sh"
log "Then:  exec zsh -l  &&  k3s"
echo
echo "Full report: $REPORT"
