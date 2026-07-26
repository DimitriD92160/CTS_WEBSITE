# k3-setup — Claude Code → CLIProxyAPI → Kimi K3 (persona-enforced)

Self-contained, **discovery-driven** installer for macOS. Nothing is hardcoded from
another machine: the installer discovers your `claude` binary, install method,
CLIProxyAPI config/port/launchd label, the real Kimi model id (via the proxy's
`/v1/models`), and free local ports — on **your** Mac, at install time.

> This bundle was authored in a cloud sandbox that has no access to the Mac.
> All verification therefore happens locally via `acceptance.sh`, which runs the
> complete acceptance suite from the spec, including a real interactive PTY/TUI
> session driven by `expect`.

## What it installs

| Piece | Where | Purpose |
|---|---|---|
| `bridge.py` | `~/.claude/k3-bridge/bridge.py` | `/v1/messages` bridge: reloads `~/.claude/CLAUDE.md` on every request, replaces the system prompt with exactly one text block (the complete unmodified file), seeds cold turns & subagents with the file + assistant `[N]`, strips stale `thinking` blocks, neutralizes identity-takeover phrases **only** in generated tool descriptions, reinforces persona after tool-result turns, `/health`, JSONL audit (hashes/counts/status only — never prompts or credentials). |
| `com.local.k3bridge` | `~/Library/LaunchAgents/` | launchd agent: `RunAtLoad` + `KeepAlive` → survives restarts. |
| `k3` / `k3s` | `~/.claude/k3-bridge/bin/` (on PATH via `~/.zshrc` block) | Launchers. `k3` = normal permissions; `k3s` = `--dangerously-skip-permissions`. Both: `--model '<discovered kimi route>'`, `--system-prompt-file ~/.claude/CLAUDE.md` (feature-detected), `--effort max` (feature-detected), `MAX_THINKING_TOKENS=31999`, merged MCP config incl. Playwright, `ANTHROPIC_BASE_URL` → bridge → CLIProxyAPI. Env is process-local: plain `claude` keeps its normal login/provider config. |
| `mcp.json` | `~/.claude/k3-bridge/` | Your existing MCP servers from `~/.claude.json` **plus** Playwright (`npx @playwright/mcp@latest`). |
| Update controls | `~/.claude/settings.json` | `autoUpdates: false` + `DISABLE_AUTOUPDATER=1`; `npm` pin / `brew pin` per discovered install method. |

`~/.claude/CLAUDE.md` is **never modified** — its SHA-256 is recorded before and
after install and again in the acceptance tests; any mismatch aborts.

## Run it (on the Mac)

```sh
git clone -b claude/kimi-k3-config-i8ochq <this-repo> /tmp/k3
bash /tmp/k3/tools/k3-setup/install.sh
bash /tmp/k3/tools/k3-setup/acceptance.sh
exec zsh -l
k3s
```

## 1M context

The `kimi-k3[1m]` route/alias is resolved from your proxy's `/v1/models`. If the
alias is absent there, add the mapping in the CLIProxyAPI config (the installer
prints the discovered config path) so the alias points at the provider's 1M-context
Kimi K3 model, then restart the proxy's launchd service. The bridge passes the model
id through untouched — there is no silent fallback to an Anthropic-hosted model
(requests go only to `127.0.0.1:<proxy-port>`).

## Rollback

Every touched file is copied to `~/.claude/backups/k3-setup-<timestamp>/` first.

```sh
launchctl bootout gui/$(id -u)/com.local.k3bridge
rm ~/Library/LaunchAgents/com.local.k3bridge.plist
# restore ~/.zshrc and ~/.claude/settings.json from the backup dir
rm -rf ~/.claude/k3-bridge
```

## Audit / debugging

- Bridge health: `curl http://127.0.0.1:<bridge-port>/health`
- Audit trail: `~/.claude/k3-bridge/audit.jsonl` (per-request: type parent/subagent,
  model, message/tool counts, CLAUDE.md sha256, seed/reinforce flags, status)
- Bridge logs: `~/.claude/k3-bridge/logs/bridge.err.log`
- Install report (incl. version-evidence scan): `~/.claude/k3-bridge/install-report-*.txt`
