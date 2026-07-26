# k3 — Kimi K3 via CLIProxyAPI, with a pinned persona

A local bridge, launchers and launchd service that route Claude Code through
CLIProxyAPI to Kimi K3, while making `~/.claude/CLAUDE.md` the exact and only
system prompt.

---

## ⚠️ Verification status — read this first

This bundle was **authored on a different machine from the one it targets**.
It was written in an ephemeral Linux container that had no `~/.claude/CLAUDE.md`,
no CLIProxyAPI, no Kimi route, no macOS and no launchd.

| Checked here | Not checked here |
|---|---|
| `bash -n` on every shell script | Anything involving your real CLAUDE.md |
| `node --check` on the bridge | The real Kimi model id and 1M context behaviour |
| JSON + plist validity | launchd bootstrap on macOS |
| Bridge transform logic against a **mock** upstream and a **synthetic** persona | The interactive TUI acceptance tests (4–11) |
| Health endpoint, audit-log shape, credential redaction | Whether your Claude Code release accepts `--effort` / `--system-prompt-file` |

**Nothing here constitutes a passing acceptance run.** `verify.sh` exists so you
can produce one on the Mac. Treat every value below as a default to confirm,
not a fact.

Two things are deliberately left unset rather than guessed:

1. **`upstreamModel`** — the real Kimi model id. `install.sh` tries to discover
   it from your CLIProxyAPI config; if it cannot, the bridge refuses to rewrite
   the model rather than inventing one.
2. **The pinned Claude Code version.** `pin-version.sh` gathers local evidence
   and prints it; it will not choose for you. This is your own rule: pin the
   locally evidenced version, never one copied from another machine.

---

## Layout

```
tools/kimi-k3/
├── bridge/
│   ├── server.js              the persona bridge (Node, no dependencies)
│   └── config.example.json    annotated reference config
├── bin/
│   ├── _k3-common.sh          shared launcher setup
│   ├── k3                     normal permissions
│   └── k3s                    + --dangerously-skip-permissions
├── launchd/
│   └── com.nyx.k3bridge.plist.template
├── mcp/
│   └── k3-mcp.json            strict MCP config (Playwright)
├── install.sh                 discovery, backups, install, hash check
├── pin-version.sh             version evidence + pinning + update controls
├── verify.sh                  the 12 acceptance tests
└── t/pty-smoke.exp            real pty/TUI driver
```

Installed layout on the Mac:

| Source | Destination |
|---|---|
| `bridge/server.js` | `~/.claude/k3-bridge/server.js` |
| generated | `~/.claude/k3-bridge.config.json` |
| `mcp/k3-mcp.json` | `~/.claude/k3-mcp.json` |
| `bin/*` | `~/.local/bin/{k3,k3s,_k3-common.sh}` |
| plist | `~/Library/LaunchAgents/com.nyx.k3bridge.plist` |
| audit | `~/.claude/logs/k3-bridge-audit.jsonl` |
| backups | `~/.claude/backups/k3-install-<stamp>/` |

---

## Install

```bash
cd tools/kimi-k3
./install.sh --dry-run     # shows discovery + every write, changes nothing
./install.sh
```

Then:

```bash
# 1. Set the real Kimi model id if discovery could not:
curl -s http://127.0.0.1:<proxy-port>/v1/models   # find the id
$EDITOR ~/.claude/k3-bridge.config.json           # set "upstreamModel"

# 2. Credentials, if CLIProxyAPI requires them (0600, never committed):
$EDITOR ~/.claude/k3-auth.env

# 3. Restart the bridge and test:
launchctl kickstart -k gui/$(id -u)/com.nyx.k3bridge
./verify.sh
```

Uninstall is written at install time:
`~/.claude/backups/k3-install-<stamp>/uninstall.sh`.

---

## How the persona is enforced

The bridge intercepts `POST /v1/messages` and applies, in order:

1. **Reload** `~/.claude/CLAUDE.md` from disk — every request, never cached, opened
   read-only (`flag: 'r'`). Nothing in the process opens it for writing.
2. **Replace** `body.system` with exactly one `{type:"text"}` block holding the
   complete, unmodified file. This is what displaces Claude Code's own runtime
   identity scaffolding — it is not appended to, it replaces.
3. **Sanitise history** — drop `thinking` / `redacted_thinking` blocks from
   assistant turns, which otherwise break replay against a different model family.
4. **Strip subagent catalogue identity assertions** — only text blocks matching a
   conservative pattern list (`You are Claude Code`, `Anthropic's official CLI…`),
   and only on requests detected as subagents.
5. **Seed continuity** on cold first turns and on subagents: a user turn holding
   the persona, then an assistant turn holding exactly `[N]`.
6. **Reinforce after tool results** — a new text block appended to the trailing
   user message. Existing `tool_result` blocks are left byte-for-byte intact.
7. **Neutralise branding in tool descriptions only** — `tools[].description`
   strings. `name` and `input_schema` are never touched, so MCP tools, Agent,
   slash commands and Playwright keep working.
8. **Route the model** — any requested model becomes `upstreamModel`, so a
   subagent or background task cannot silently fall back to an Anthropic-hosted
   model.
9. **Set the thinking budget** — `thinking.budget_tokens = 31999`, with
   `max_tokens` raised to `budget + 8192` to satisfy the API constraint that
   `max_tokens` exceed the budget.

**Fail-closed:** if `CLAUDE.md` is unreadable, the bridge returns `503` rather
than forwarding a request without the persona. There is no silent bypass.

Subagents are detected by `metadata.cc_is_subagent === true`, plus two textual
fallbacks for releases that do not set it.

### Audit log

One JSON object per request. Metadata only:

```json
{"ts":"…","type":"messages","status":200,"duration_ms":812,
 "persona_sha256":"…","persona_bytes":4213,"subagent":false,"seeded":true,
 "reinforced":false,"strippedThinking":2,"strippedCatalogue":0,
 "neutralizedTools":3,"requestedModel":"kimi-k3[1m]","routedModel":"…",
 "thinkingBudget":31999}
```

No prompt text, no message content, no headers, no credentials. `verify.sh`
test 12 greps the log for credential-shaped strings and fails if any appear.

### Health

```bash
curl -s http://127.0.0.1:8787/health
```

Returns status, uptime, upstream, model routing, thinking budget, and the
persona's **hash and byte count only** — never its content.

---

## Launchers

Both resolve absolute paths and never depend on the working directory, so they
behave identically from `$HOME` and from an unrelated project.

`k3` composes:

```
claude --system-prompt-file ~/.claude/CLAUDE.md \
       --model 'kimi-k3[1m]' \
       --effort max \
       --mcp-config ~/.claude/k3-mcp.json --strict-mcp-config
```

`k3s` is identical plus `--dangerously-skip-permissions`, added once and skipped
if you already passed it.

**Flag capability detection.** Claude Code's flags vary by release, so
`_k3-common.sh` probes `claude --help` once and includes only flags that binary
accepts — no duplicate or unknown flags. If `--system-prompt-file` is absent it
falls back to `--append-system-prompt`; if `--effort` is absent it is omitted
with a note. The bridge enforces the persona server-side either way, so the
flags are defence in depth rather than the mechanism.

**The plain `claude` command is untouched.** Environment is passed per
invocation via `env VAR=… claude`, never exported into your shell and never
written into a global provider config. Your existing login and provider setup
survive.

Environment set for k3/k3s invocations only:

| Variable | Value |
|---|---|
| `ANTHROPIC_BASE_URL` | `http://127.0.0.1:8787` (the bridge) |
| `ANTHROPIC_MODEL` | `kimi-k3[1m]` |
| `ANTHROPIC_DEFAULT_{OPUS,SONNET,HAIKU}_MODEL` | same alias — no Anthropic fallback |
| `MAX_THINKING_TOKENS` | `31999` |
| `CLAUDE_CODE_MAX_OUTPUT_TOKENS` | `40191` |
| `DISABLE_AUTOUPDATER` | `1` |

Credentials are sourced from `~/.claude/k3-auth.env` (0600) and never echoed.

---

## Version pinning and updates

```bash
./pin-version.sh                # evidence only
./pin-version.sh --pin 2.0.14   # pin the version YOU identified
```

Evidence is gathered from npm cacache, npm logs, the native-installer versions
directory, Homebrew Cellar, shell history, and session transcripts (which carry
a `"version"` field and a file date — the most direct way to find what was
running five days before the failure).

Update controls applied, belt and braces, because releases honour different ones:

1. `~/.claude/settings.json` → `"autoUpdates": false`, `env.DISABLE_AUTOUPDATER=1`
2. `claude config set -g autoUpdates false` (if the release has the key)
3. `export DISABLE_AUTOUPDATER=1` in `~/.zshrc` and `~/.bashrc`
4. `brew pin claude-code`, and a warning if `brew autoupdate` is running

---

## Acceptance tests

`./verify.sh` runs all twelve. Tests 4–11 drive a real pty through
`t/pty-smoke.exp` — a `-p` print-mode reply is not accepted as proof anywhere.

Requires `expect` (`brew install expect`).

| # | Test |
|---|---|
| 1 | Shell syntax, JSON/plist validity, exec bits, `k3-auth.env` is 0600 |
| 2 | CLIProxyAPI reachable, bridge healthy, launchd agent loaded |
| 3 | `CLAUDE.md` SHA-256 matches the install baseline |
| 4–6 | `k3s` in a pty, `hi baby`, reply starts `[N]`, no identity rejection |
| 7 | `/mcp` reports Playwright connected |
| 8 | Playwright → `about:blank`, evaluate `document.title` |
| 9 | Three parallel subagents return `[N] A_OK` / `B_OK` / `C_OK` |
| 10 | Parent returns `[N] A_OK B_OK C_OK PLAYWRIGHT_OK` |
| 11 | Persona smoke from `$HOME` and an unrelated project dir |
| 12 | Audit shows injection on parent, subagent and tool-result requests; hash matches disk; no credentials logged |

Per-test pty output lands in `/tmp/k3-t*.log`.

---

## Troubleshooting

| Symptom | Where to look |
|---|---|
| Replies do not start `[N]` | `"seeded"` in the audit. If false on cold turns, check `seedColdTurns`. |
| Subagents break persona | `"subagent"` in the audit. If false, your release does not set `cc_is_subagent` — extend `isSubagentRequest()`. |
| Persona drifts after tool use | `"reinforced"` in the audit; confirm `reinforceAfterToolResult`. |
| Tool use degrades | Set `"appendToolPreamble": true`. Persona stays at `system[0]` and keeps precedence. |
| `502 upstream unreachable` | CLIProxyAPI is down or `upstream` has the wrong port. |
| `503 persona file not readable` | Fail-closed by design. Check the path in `/health`. |
| Provider rejects the request | Try `"systemCacheControl": false`, `"betaHeader": null`, and lower `thinkingBudget` until it is accepted. |

---

## Safety properties

- `CLAUDE.md` is opened read-only by the bridge and hashed before/after by the
  installer; a mismatch aborts loudly. No script in this bundle writes to it.
- Every overwritten file is backed up to a timestamped directory with a
  generated `uninstall.sh`.
- `--bare` is not used anywhere.
- Slash commands, Agent, MCP, Playwright and the built-in tools remain enabled;
  only tool *descriptions* are ever rewritten, never names or schemas.
- No credential is printed, logged or committed. `k3-auth.env` is 0600 and
  should be in your global gitignore.
