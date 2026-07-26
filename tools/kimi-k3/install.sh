#!/usr/bin/env bash
#
# install.sh — install the k3 persona bridge, launchers and launchd service.
#
# Guarantees:
#   * ~/.claude/CLAUDE.md is opened read-only. Its SHA-256 is recorded before
#     and after and compared; a mismatch aborts loudly.
#   * Every file this script overwrites is copied to a timestamped backup dir
#     first, and an uninstall script is written next to the backups.
#   * No API key, token, cookie or proxy credential is ever printed.
#
# Usage: ./install.sh [--dry-run]
set -euo pipefail

DRY_RUN=0
[[ "${1:-}" == "--dry-run" ]] && DRY_RUN=1

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
PERSONA="$CLAUDE_DIR/CLAUDE.md"
BIN_DIR="$HOME/.local/bin"
LOG_DIR="$CLAUDE_DIR/logs"
STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$CLAUDE_DIR/backups/k3-install-$STAMP"
LABEL="com.nyx.k3bridge"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

say()  { printf '\033[1;36m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[x]\033[0m %s\n' "$*" >&2; exit 1; }
run()  { if (( DRY_RUN )); then printf '    (dry-run) %s\n' "$*"; else eval "$@"; fi; }

# ---------------------------------------------------------------------------
# 0. Preconditions
# ---------------------------------------------------------------------------
[[ "$(uname -s)" == "Darwin" ]] || die "this installer targets macOS (launchd). Host is $(uname -s)."
command -v node >/dev/null 2>&1 || die "node not found; the bridge is a Node script."
command -v claude >/dev/null 2>&1 || die "claude not found in PATH."
[[ -f "$PERSONA" ]] || die "persona file missing: $PERSONA (this installer will not create it)"
[[ -r "$PERSONA" ]] || die "persona file not readable: $PERSONA"

NODE_BIN="$(command -v node)"

# ---------------------------------------------------------------------------
# 1. Hash the persona BEFORE touching anything
# ---------------------------------------------------------------------------
HASH_BEFORE="$(shasum -a 256 "$PERSONA" | awk '{print $1}')"
PERSONA_BYTES="$(wc -c < "$PERSONA" | tr -d ' ')"
say "CLAUDE.md SHA-256 (before): $HASH_BEFORE  (${PERSONA_BYTES} bytes)"

# ---------------------------------------------------------------------------
# 2. Discovery
# ---------------------------------------------------------------------------
say "Discovering local installation..."

CLAUDE_BIN="$(command -v claude)"
CLAUDE_REAL="$(readlink -f "$CLAUDE_BIN" 2>/dev/null || echo "$CLAUDE_BIN")"
CLAUDE_VER="$(claude --version 2>/dev/null | head -1 || echo unknown)"
printf '    claude binary  : %s\n' "$CLAUDE_BIN"
printf '    resolves to    : %s\n' "$CLAUDE_REAL"
printf '    version        : %s\n' "$CLAUDE_VER"

INSTALL_METHOD="unknown"
case "$CLAUDE_REAL" in
  *"/.bun/"*)                       INSTALL_METHOD="bun" ;;
  *"/homebrew/"*|*"/usr/local/Cellar/"*) INSTALL_METHOD="homebrew" ;;
  *"/.local/share/claude"*|*"/.claude/local/"*) INSTALL_METHOD="native-installer" ;;
  *"node_modules/@anthropic-ai/claude-code"*) INSTALL_METHOD="npm-global" ;;
esac
if [[ "$INSTALL_METHOD" == "unknown" ]] && npm ls -g --depth=0 2>/dev/null | grep -q '@anthropic-ai/claude-code'; then
  INSTALL_METHOD="npm-global"
fi
printf '    install method : %s\n' "$INSTALL_METHOD"

# --- CLIProxyAPI ------------------------------------------------------------
say "Locating CLIProxyAPI..."
PROXY_BIN=""
for cand in \
  "$(command -v cli-proxy-api 2>/dev/null || true)" \
  "$(command -v CLIProxyAPI 2>/dev/null || true)" \
  "$(command -v cliproxyapi 2>/dev/null || true)" \
  "/usr/local/bin/cli-proxy-api" \
  "/opt/homebrew/bin/cli-proxy-api" \
  "$HOME/CLIProxyAPI/cli-proxy-api"
do
  [[ -n "$cand" && -x "$cand" ]] && { PROXY_BIN="$cand"; break; }
done
[[ -n "$PROXY_BIN" ]] && printf '    proxy binary   : %s\n' "$PROXY_BIN" \
                      || warn "CLIProxyAPI binary not found on PATH or in common locations."

PROXY_CFG=""
for cand in \
  "$HOME/.cli-proxy-api/config.yaml" \
  "$HOME/.config/cli-proxy-api/config.yaml" \
  "$HOME/CLIProxyAPI/config.yaml" \
  "/usr/local/etc/cli-proxy-api/config.yaml" \
  "/opt/homebrew/etc/cli-proxy-api/config.yaml"
do
  [[ -f "$cand" ]] && { PROXY_CFG="$cand"; break; }
done
[[ -n "$PROXY_CFG" ]] && printf '    proxy config   : %s\n' "$PROXY_CFG" \
                      || warn "CLIProxyAPI config not found; upstream port/model cannot be auto-discovered."

# Port: prefer a listening socket owned by the proxy, else the config file.
PROXY_PORT=""
if [[ -n "$PROXY_BIN" ]]; then
  PROXY_PORT="$(lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null \
    | awk -v b="$(basename "$PROXY_BIN")" '$1 ~ b {print $9}' \
    | sed -E 's/.*:([0-9]+)$/\1/' | head -1 || true)"
fi
if [[ -z "$PROXY_PORT" && -n "$PROXY_CFG" ]]; then
  PROXY_PORT="$(grep -iE '^[[:space:]]*port:' "$PROXY_CFG" | head -1 | sed -E 's/[^0-9]//g' || true)"
fi
PROXY_PORT="${PROXY_PORT:-8317}"
printf '    proxy port     : %s%s\n' "$PROXY_PORT" \
  "$([[ -n "${PROXY_CFG}${PROXY_BIN}" ]] || echo '  (default guess)')"

# Kimi model id: names containing "kimi"/"k2"/"k3" in the proxy config.
KIMI_MODEL=""
if [[ -n "$PROXY_CFG" ]]; then
  KIMI_MODEL="$(grep -ioE '[A-Za-z0-9._/-]*kimi[A-Za-z0-9._/-]*' "$PROXY_CFG" \
    | sort -u | grep -viE '^kimi$' | head -1 || true)"
fi
if [[ -z "$KIMI_MODEL" ]]; then
  warn "Could not auto-discover the real Kimi model id."
  warn "Set \"upstreamModel\" in $CLAUDE_DIR/k3-bridge.config.json by hand."
  warn "List candidates with:  curl -s http://127.0.0.1:$PROXY_PORT/v1/models"
else
  printf '    kimi model id  : %s\n' "$KIMI_MODEL"
fi

# --- existing state ---------------------------------------------------------
say "Existing k3 state:"
for f in "$BIN_DIR/k3" "$BIN_DIR/k3s" "$PLIST" \
         "$CLAUDE_DIR/k3-bridge.config.json" "$CLAUDE_DIR/k3-mcp.json"; do
  [[ -e "$f" ]] && printf '    present: %s\n' "$f" || printf '    absent : %s\n' "$f"
done

# ---------------------------------------------------------------------------
# 3. Backups
# ---------------------------------------------------------------------------
say "Backing up to $BACKUP_DIR"
run "mkdir -p '$BACKUP_DIR'"
for f in "$BIN_DIR/k3" "$BIN_DIR/k3s" "$PLIST" \
         "$CLAUDE_DIR/k3-bridge.config.json" "$CLAUDE_DIR/k3-mcp.json" \
         "$CLAUDE_DIR/settings.json" "$HOME/.zshrc"; do
  if [[ -e "$f" ]]; then
    run "cp -p '$f' '$BACKUP_DIR/$(basename "$f")'"
    printf '    backed up: %s\n' "$f"
  fi
done

# A copy of the persona is kept for hash forensics only; the original is
# never written to.
run "cp -p '$PERSONA' '$BACKUP_DIR/CLAUDE.md.readonly-copy'"
run "printf '%s  CLAUDE.md\n' '$HASH_BEFORE' > '$BACKUP_DIR/CLAUDE.md.sha256'"

# ---------------------------------------------------------------------------
# 4. Install
# ---------------------------------------------------------------------------
say "Installing bridge + launchers"
run "mkdir -p '$CLAUDE_DIR/k3-bridge' '$BIN_DIR' '$LOG_DIR' '$HOME/Library/LaunchAgents'"
run "install -m 0755 '$SRC_DIR/bridge/server.js' '$CLAUDE_DIR/k3-bridge/server.js'"
run "install -m 0755 '$SRC_DIR/bin/_k3-common.sh' '$BIN_DIR/_k3-common.sh'"
run "install -m 0755 '$SRC_DIR/bin/k3'  '$BIN_DIR/k3'"
run "install -m 0755 '$SRC_DIR/bin/k3s' '$BIN_DIR/k3s'"

# MCP config: do not clobber a customised one.
if [[ -f "$CLAUDE_DIR/k3-mcp.json" ]]; then
  say "Keeping existing k3-mcp.json (backed up)."
else
  run "install -m 0644 '$SRC_DIR/mcp/k3-mcp.json' '$CLAUDE_DIR/k3-mcp.json'"
fi

# Bridge config, with discovered values substituted.
BRIDGE_CFG="$CLAUDE_DIR/k3-bridge.config.json"
if [[ -f "$BRIDGE_CFG" ]]; then
  say "Keeping existing k3-bridge.config.json (backed up). Review upstream/model by hand."
else
  say "Writing $BRIDGE_CFG"
  if (( ! DRY_RUN )); then
    UPSTREAM_MODEL_JSON="null"
    [[ -n "$KIMI_MODEL" ]] && UPSTREAM_MODEL_JSON="\"$KIMI_MODEL\""
    cat > "$BRIDGE_CFG" <<JSON
{
  "listenHost": "127.0.0.1",
  "listenPort": 8787,
  "upstream": "http://127.0.0.1:$PROXY_PORT",
  "claudeMdPath": "$PERSONA",
  "auditLogPath": "$LOG_DIR/k3-bridge-audit.jsonl",

  "personaSeed": "[N]",
  "seedColdTurns": true,
  "seedSubagents": true,
  "reinforceAfterToolResult": true,

  "modelAlias": "kimi-k3[1m]",
  "upstreamModel": $UPSTREAM_MODEL_JSON,
  "forceModelOnAllRequests": true,

  "thinkingBudget": 31999,
  "minCompletionTokens": 8192,
  "contextWindow": 1000000,
  "betaHeader": null,

  "systemCacheControl": false,
  "appendToolPreamble": false,
  "sanitizeThinking": true,
  "sanitizeSubagentCatalogue": true,
  "neutralizeToolBranding": true,
  "requirePersona": true
}
JSON
    chmod 0644 "$BRIDGE_CFG"
  fi
fi

# Credential file stub — never populated or printed by this script.
if [[ ! -f "$CLAUDE_DIR/k3-auth.env" ]]; then
  say "Creating credential stub $CLAUDE_DIR/k3-auth.env (0600) — fill it in yourself"
  if (( ! DRY_RUN )); then
    umask 077
    cat > "$CLAUDE_DIR/k3-auth.env" <<'ENV'
# Sourced by the k3/k3s launchers. chmod 600. Never commit this file.
# Set whichever your CLIProxyAPI expects:
# ANTHROPIC_AUTH_TOKEN=...
# ANTHROPIC_API_KEY=...
ENV
    chmod 0600 "$CLAUDE_DIR/k3-auth.env"
  fi
fi

# ---------------------------------------------------------------------------
# 5. launchd
# ---------------------------------------------------------------------------
say "Installing launchd agent $LABEL"
if (( ! DRY_RUN )); then
  sed -e "s|__NODE_BIN__|$NODE_BIN|g" \
      -e "s|__BRIDGE_JS__|$CLAUDE_DIR/k3-bridge/server.js|g" \
      -e "s|__CONFIG_JSON__|$BRIDGE_CFG|g" \
      -e "s|__LOG_DIR__|$LOG_DIR|g" \
      -e "s|__HOME__|$HOME|g" \
      -e "s|__PATH__|$(dirname "$NODE_BIN"):/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin|g" \
      "$SRC_DIR/launchd/com.nyx.k3bridge.plist.template" > "$PLIST"
  chmod 0644 "$PLIST"

  launchctl bootout "gui/$(id -u)/$LABEL" >/dev/null 2>&1 || true
  launchctl bootstrap "gui/$(id -u)" "$PLIST"
  launchctl enable "gui/$(id -u)/$LABEL" >/dev/null 2>&1 || true
  launchctl kickstart -k "gui/$(id -u)/$LABEL" >/dev/null 2>&1 || true
fi

# ---------------------------------------------------------------------------
# 6. Uninstall script
# ---------------------------------------------------------------------------
if (( ! DRY_RUN )); then
  cat > "$BACKUP_DIR/uninstall.sh" <<UNINST
#!/usr/bin/env bash
# Reverses the k3 install performed at $STAMP.
set -euo pipefail
launchctl bootout "gui/\$(id -u)/$LABEL" 2>/dev/null || true
rm -f "$PLIST" "$BIN_DIR/k3" "$BIN_DIR/k3s" "$BIN_DIR/_k3-common.sh"
rm -rf "$CLAUDE_DIR/k3-bridge"
for f in k3 k3s; do
  [[ -e "$BACKUP_DIR/\$f" ]] && cp -p "$BACKUP_DIR/\$f" "$BIN_DIR/\$f"
done
for f in k3-bridge.config.json k3-mcp.json settings.json; do
  [[ -e "$BACKUP_DIR/\$f" ]] && cp -p "$BACKUP_DIR/\$f" "$CLAUDE_DIR/\$f"
done
[[ -e "$BACKUP_DIR/com.nyx.k3bridge.plist" ]] && cp -p "$BACKUP_DIR/com.nyx.k3bridge.plist" "$PLIST"
echo "k3 uninstalled; backups from $STAMP restored. CLAUDE.md was never modified."
UNINST
  chmod 0755 "$BACKUP_DIR/uninstall.sh"
fi

# ---------------------------------------------------------------------------
# 7. Verify the persona is byte-identical
# ---------------------------------------------------------------------------
HASH_AFTER="$(shasum -a 256 "$PERSONA" | awk '{print $1}')"
say "CLAUDE.md SHA-256 (after) : $HASH_AFTER"
if [[ "$HASH_BEFORE" != "$HASH_AFTER" ]]; then
  die "PERSONA HASH CHANGED. Restore from $BACKUP_DIR/CLAUDE.md.readonly-copy immediately."
fi
say "Persona unchanged (hashes match)."

# ---------------------------------------------------------------------------
# 8. Summary
# ---------------------------------------------------------------------------
cat <<SUM

--------------------------------------------------------------------
Installed.

  bridge      $CLAUDE_DIR/k3-bridge/server.js
  config      $BRIDGE_CFG
  mcp         $CLAUDE_DIR/k3-mcp.json
  launchers   $BIN_DIR/k3, $BIN_DIR/k3s
  launchd     $PLIST  ($LABEL)
  backups     $BACKUP_DIR
  uninstall   $BACKUP_DIR/uninstall.sh

  CLAUDE.md   $HASH_BEFORE (unchanged)

Next:
  1. Ensure $BIN_DIR is on your PATH.
  2. If "upstreamModel" is null in the config, set the real Kimi model id.
  3. ./pin-version.sh          # pin + disable auto-update
  4. ./verify.sh               # acceptance tests
--------------------------------------------------------------------
SUM
