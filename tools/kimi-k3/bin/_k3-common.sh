#!/usr/bin/env bash
# Shared setup for the k3 / k3s launchers.
#
# Sourced, never executed directly. Everything here uses absolute paths so the
# launchers behave identically from $HOME and from an unrelated project dir.
#
# This file deliberately exports nothing into the parent shell: the launchers
# run `env VAR=... claude`, so the ordinary `claude` command and its existing
# login/provider configuration are untouched.

set -euo pipefail

K3_CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
K3_BRIDGE_CONFIG="${K3_BRIDGE_CONFIG:-$K3_CLAUDE_DIR/k3-bridge.config.json}"
K3_MCP_CONFIG="${K3_MCP_CONFIG:-$K3_CLAUDE_DIR/k3-mcp.json}"
K3_PERSONA="$K3_CLAUDE_DIR/CLAUDE.md"
K3_AUTH_ENV="$K3_CLAUDE_DIR/k3-auth.env"
K3_LAUNCHD_LABEL="com.nyx.k3bridge"

k3_die() { printf 'k3: %s\n' "$*" >&2; exit 1; }

# --- read bridge port/host out of the JSON config without needing jq ---------
k3_json_get() {
  local key="$1" file="$2" fallback="${3:-}"
  [[ -f "$file" ]] || { printf '%s' "$fallback"; return; }
  /usr/bin/python3 - "$file" "$key" "$fallback" <<'PY' 2>/dev/null || printf '%s' "$fallback"
import json, sys
path, key, fallback = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    with open(path) as fh:
        print(json.load(fh).get(key, fallback))
except Exception:
    print(fallback)
PY
}

K3_HOST="$(k3_json_get listenHost "$K3_BRIDGE_CONFIG" 127.0.0.1)"
K3_PORT="$(k3_json_get listenPort "$K3_BRIDGE_CONFIG" 8787)"
K3_MODEL="$(k3_json_get modelAlias "$K3_BRIDGE_CONFIG" 'kimi-k3[1m]')"
K3_THINK="$(k3_json_get thinkingBudget "$K3_BRIDGE_CONFIG" 31999)"
K3_BASE_URL="http://${K3_HOST}:${K3_PORT}"

# --- preflight ---------------------------------------------------------------
[[ -r "$K3_PERSONA" ]] || k3_die "persona file not readable: $K3_PERSONA"
command -v claude >/dev/null 2>&1 || k3_die "claude not found in PATH"

k3_bridge_healthy() {
  curl -fsS --max-time 3 "${K3_BASE_URL}/health" >/dev/null 2>&1
}

k3_ensure_bridge() {
  k3_bridge_healthy && return 0
  printf 'k3: bridge not responding on %s, attempting restart...\n' "$K3_BASE_URL" >&2
  if command -v launchctl >/dev/null 2>&1; then
    launchctl kickstart -k "gui/$(id -u)/${K3_LAUNCHD_LABEL}" >/dev/null 2>&1 || true
  fi
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    k3_bridge_healthy && return 0
    sleep 0.5
  done
  k3_die "bridge unreachable at ${K3_BASE_URL}/health (see: launchctl print gui/$(id -u)/${K3_LAUNCHD_LABEL})"
}

# --- capability detection ----------------------------------------------------
# Flags differ across Claude Code releases. Probe once, include only what this
# binary actually accepts, so we never pass a duplicate or unknown flag.
K3_HELP="$(claude --help 2>&1 || true)"
k3_has_flag() { printf '%s' "$K3_HELP" | grep -q -- "$1"; }

K3_ARGS=()

if k3_has_flag '--system-prompt-file'; then
  K3_ARGS+=(--system-prompt-file "$K3_PERSONA")
elif k3_has_flag '--append-system-prompt'; then
  # Fallback for releases without --system-prompt-file. The bridge already
  # enforces the persona server-side, so this is belt-and-braces only.
  K3_ARGS+=(--append-system-prompt "$(cat "$K3_PERSONA")")
else
  printf 'k3: note: no system-prompt flag on this release; bridge enforces persona.\n' >&2
fi

K3_ARGS+=(--model "$K3_MODEL")

if k3_has_flag '--effort'; then
  K3_ARGS+=(--effort max)
fi

if [[ -f "$K3_MCP_CONFIG" ]]; then
  K3_ARGS+=(--mcp-config "$K3_MCP_CONFIG")
  if k3_has_flag '--strict-mcp-config'; then
    K3_ARGS+=(--strict-mcp-config)
  fi
else
  printf 'k3: warning: MCP config missing at %s\n' "$K3_MCP_CONFIG" >&2
fi

# --- environment for this invocation only ------------------------------------
# Sourced from a 0600 file. Never echoed, never logged.
K3_ENV=()
if [[ -f "$K3_AUTH_ENV" ]]; then
  # shellcheck disable=SC1090
  set +u; . "$K3_AUTH_ENV"; set -u
  [[ -n "${ANTHROPIC_AUTH_TOKEN:-}" ]] && K3_ENV+=("ANTHROPIC_AUTH_TOKEN=$ANTHROPIC_AUTH_TOKEN")
  [[ -n "${ANTHROPIC_API_KEY:-}" ]]    && K3_ENV+=("ANTHROPIC_API_KEY=$ANTHROPIC_API_KEY")
fi

K3_ENV+=(
  "ANTHROPIC_BASE_URL=$K3_BASE_URL"
  "ANTHROPIC_MODEL=$K3_MODEL"
  # All three tiers point at the same route, so a subagent or a background
  # task cannot silently fall back to an Anthropic-hosted model.
  "ANTHROPIC_DEFAULT_OPUS_MODEL=$K3_MODEL"
  "ANTHROPIC_DEFAULT_SONNET_MODEL=$K3_MODEL"
  "ANTHROPIC_DEFAULT_HAIKU_MODEL=$K3_MODEL"
  "ANTHROPIC_SMALL_FAST_MODEL=$K3_MODEL"
  "MAX_THINKING_TOKENS=$K3_THINK"
  "CLAUDE_CODE_MAX_OUTPUT_TOKENS=$(( K3_THINK + 8192 ))"
  "DISABLE_AUTOUPDATER=1"
  "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1"
)

k3_exec() {
  k3_ensure_bridge
  exec env "${K3_ENV[@]}" claude "${K3_ARGS[@]}" "$@"
}
