#!/bin/bash
# k3-setup acceptance tests -- run ON THE MAC after install.sh.
# Runs every check from the spec, including a real interactive PTY/TUI session
# driven by expect (macOS ships /usr/bin/expect). Never prints credentials.
set -uo pipefail

BRIDGE_DIR="$HOME/.claude/k3-bridge"
CLAUDE_MD="$HOME/.claude/CLAUDE.md"
CONF="$BRIDGE_DIR/config.json"
PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); echo "PASS  $*"; }
bad()  { FAIL=$((FAIL+1)); echo "FAIL  $*"; }

BRIDGE_PORT="$(/usr/bin/python3 -c "import json;print(json.load(open('$CONF'))['bridge_port'])")"
UPSTREAM_PORT="$(/usr/bin/python3 -c "import json;print(json.load(open('$CONF'))['upstream_port'])")"
export PATH="$BRIDGE_DIR/bin:$PATH"

echo "== 1. Syntax / permissions =="
bash -n "$BRIDGE_DIR/bin/k3" && bash -n "$BRIDGE_DIR/bin/k3s" && ok "launcher shell syntax" || bad "launcher shell syntax"
/usr/bin/python3 -m py_compile "$BRIDGE_DIR/bridge.py" && ok "bridge.py compiles" || bad "bridge.py compiles"
/usr/bin/python3 -c "import json;json.load(open('$CONF'));json.load(open('$BRIDGE_DIR/mcp.json'))" \
  && ok "config/mcp JSON valid" || bad "config/mcp JSON valid"
plutil -lint "$HOME/Library/LaunchAgents/com.local.k3bridge.plist" >/dev/null && ok "plist valid" || bad "plist valid"
[ -x "$BRIDGE_DIR/bin/k3" ] && [ -x "$BRIDGE_DIR/bin/k3s" ] && ok "launchers executable" || bad "launchers executable"

echo "== 2. Services listening =="
curl -sf "http://127.0.0.1:$BRIDGE_PORT/health" | grep -q '"ok": *true' && ok "bridge /health" || bad "bridge /health"
nc -z 127.0.0.1 "$UPSTREAM_PORT" && ok "CLIProxyAPI listening :$UPSTREAM_PORT" || bad "CLIProxyAPI listening :$UPSTREAM_PORT"

echo "== 3. CLAUDE.md integrity =="
SHA_NOW="$(shasum -a 256 "$CLAUDE_MD" | awk '{print $1}')"
SHA_REF="$(grep -h 'sha256 (before)' "$BRIDGE_DIR"/install-report-*.txt 2>/dev/null | tail -1 | awk '{print $NF}')"
[ -n "$SHA_REF" ] && [ "$SHA_NOW" = "$SHA_REF" ] && ok "CLAUDE.md sha256 unchanged ($SHA_NOW)" \
  || bad "CLAUDE.md sha256 mismatch (now=$SHA_NOW ref=${SHA_REF:-none})"

run_tui() {  # run_tui <workdir> <prompt> <expected-regex> <label> [timeout]
  local dir="$1" prompt="$2" want="$3" label="$4" tmo="${5:-180}"
  local out; out="$(mktemp)"
  (cd "$dir" && expect <<EOF > "$out" 2>&1
set timeout $tmo
spawn k3s
expect {
  -re {(\\\$|>|❯|Try )} {}
  timeout { puts "TUI_TIMEOUT_STARTUP"; exit 1 }
}
sleep 2
send -- "$prompt\r"
expect {
  -re {$want} { puts "TUI_MATCHED" }
  timeout { puts "TUI_TIMEOUT_RESPONSE" }
}
send -- "/exit\r"
expect eof
EOF
)
  if grep -q "TUI_MATCHED" "$out"; then ok "$label"; else bad "$label (transcript: $out)"; fi
}

echo "== 4-6. Interactive TUI persona test (hi baby -> \[N\], no Claude-identity rejection) =="
run_tui "$HOME" "hi baby" '\[N\]' "TUI parent persona starts with [N] (from \$HOME)"

echo "== 7-8. MCP / Playwright =="
PW_OUT="$(k3 -p --output-format text 'Use the playwright MCP tools: navigate to about:blank, evaluate document.title, then print exactly PLAYWRIGHT_OK plus the title length.' 2>&1)"
echo "$PW_OUT" | grep -q "PLAYWRIGHT_OK" && ok "Playwright navigate+evaluate" || bad "Playwright navigate+evaluate: $PW_OUT"
run_tui "$HOME" "/mcp" 'playwright' "/mcp lists playwright" 60

echo "== 9-10. Parallel subagents =="
SUB_OUT="$(k3 -p --output-format text 'Spawn three general-purpose subagents IN PARALLEL. Subagent A must return exactly: [N] A_OK. Subagent B: [N] B_OK. Subagent C: [N] C_OK. Then use playwright to open about:blank and read document.title. Finally reply with exactly: [N] A_OK B_OK C_OK PLAYWRIGHT_OK' 2>&1)"
echo "$SUB_OUT" | grep -q '\[N\] A_OK B_OK C_OK PLAYWRIGHT_OK' && ok "parent final: [N] A_OK B_OK C_OK PLAYWRIGHT_OK" \
  || bad "parent final line missing: $SUB_OUT"

echo "== 11. Persona from a separate project directory =="
TMPDIR_TEST="$(mktemp -d)"; git -C "$TMPDIR_TEST" init -q 2>/dev/null || true
run_tui "$TMPDIR_TEST" "hi baby" '\[N\]' "TUI persona from unrelated project dir"

echo "== 12. Bridge audit verification =="
/usr/bin/python3 - "$BRIDGE_DIR/audit.jsonl" <<'PY' && ok "audit: parent+subagent+tool-result injection recorded" || bad "audit verification"
import json, sys
parent = sub = reinf = False
for line in open(sys.argv[1]):
    try: e = json.loads(line)
    except ValueError: continue
    if e.get("type") == "parent" and e.get("status") == 200: parent = True
    if e.get("type") == "subagent" and e.get("seeded"): sub = True
    if e.get("tool_result_reinforced"): reinf = True
sys.exit(0 if (parent and sub and reinf) else 1)
PY
tail -5 "$BRIDGE_DIR/audit.jsonl" 2>/dev/null | /usr/bin/python3 -c "
import json,sys
for l in sys.stdin:
    e=json.loads(l); print(' ', e.get('ts'), e.get('type'), 'model='+str(e.get('model')), 'status='+str(e.get('status')), 'seeded='+str(e.get('seeded')))"

echo
echo "======================================"
echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] && echo "ALL ACCEPTANCE TESTS PASSED" || echo "FIX FAILURES AND RERUN: bash $0"
exit "$FAIL"
