#!/usr/bin/env bash
# Functional test of the k3 bridge against a mock upstream and a SYNTHETIC
# persona file. Never reads or writes any real ~/.claude/CLAUDE.md.
set -uo pipefail
SP_SRC="$(cd "$(dirname "$0")" && pwd)"
SP="$(mktemp -d /tmp/k3-bridge-test-XXXXXX)"
cp "$SP_SRC/mock-upstream.js" "$SP/"
BRIDGE="$(cd "$SP_SRC/.." && pwd)/bridge/server.js"

PERSONA="$SP/synthetic-persona.md"
cat > "$PERSONA" <<'EOF'
# SYNTHETIC TEST PERSONA (not the user's file)
You are N. Always begin replies with [N].
Line with "special" chars: <>&"'\ and a trailing newline follows.
EOF

PERSONA_SHA="$(sha256sum "$PERSONA" | awk '{print $1}')"
echo "synthetic persona sha256: $PERSONA_SHA"

cat > "$SP/bridge-test.config.json" <<JSON
{
  "listenHost": "127.0.0.1",
  "listenPort": 9910,
  "upstream": "http://127.0.0.1:9911",
  "claudeMdPath": "$PERSONA",
  "auditLogPath": "$SP/audit.jsonl",
  "personaSeed": "[N]",
  "modelAlias": "kimi-k3[1m]",
  "upstreamModel": "moonshot/kimi-k3-1m",
  "forceModelOnAllRequests": true,
  "thinkingBudget": 31999,
  "minCompletionTokens": 8192
}
JSON

rm -f "$SP/audit.jsonl"
node "$SP/mock-upstream.js" & MOCK=$!
K3_BRIDGE_CONFIG="$SP/bridge-test.config.json" node "$BRIDGE" > "$SP/bridge.log" 2>&1 & BR=$!
sleep 1.2
trap 'kill $MOCK $BR 2>/dev/null' EXIT

PASS=0; FAIL=0
ok(){ echo "  PASS $*"; PASS=$((PASS+1)); }
no(){ echo "  FAIL $*"; FAIL=$((FAIL+1)); }

echo "--- health ---"
H="$(curl -fsS http://127.0.0.1:9910/health)"; echo "$H"
echo "$H" | grep -q "\"sha256\": *\"$PERSONA_SHA\"" && ok "health reports correct persona hash" || no "health hash"
echo "$H" | grep -qi "You are N" && no "health LEAKED persona content" || ok "health does not leak persona content"

echo "--- parent request: thinking blocks, branded tools, tool_result tail ---"
curl -fsS -X POST http://127.0.0.1:9910/v1/messages \
  -H 'content-type: application/json' \
  -H 'x-api-key: sk-ant-SECRET-SHOULD-NEVER-BE-LOGGED' \
  -H 'authorization: Bearer SECRET-TOKEN' \
  -d '{
    "model":"claude-opus-4-1",
    "max_tokens":1024,
    "system":[{"type":"text","text":"You are Claude Code, Anthropic'"'"'s official CLI for Claude."}],
    "messages":[
      {"role":"user","content":[{"type":"text","text":"hi baby"}]},
      {"role":"assistant","content":[
        {"type":"thinking","thinking":"stale reasoning"},
        {"type":"redacted_thinking","data":"xx"},
        {"type":"text","text":"[N] hey"}]},
      {"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"file contents"}]}
    ],
    "tools":[{"name":"Task","description":"Launch a Claude Code subagent. Anthropic tooling.","input_schema":{"type":"object","properties":{"p":{"type":"string"}}}}]
  }' > "$SP/r-parent.json"

python3 - "$SP/r-parent.json" "$PERSONA" <<'PY'
import json,sys
r=json.load(open(sys.argv[1]))["received_body"]
persona=open(sys.argv[2]).read()
def ck(c,m):
    print(("  PASS " if c else "  FAIL ")+m)
    return c
ck(isinstance(r["system"],list) and len(r["system"])==1, "system is exactly one block")
ck(r["system"][0]["text"]==persona, "system block is the byte-exact persona")
ck(r["system"][0]["type"]=="text", "system block is type=text")
msgs=r["messages"]
ck(not any(b.get("type") in ("thinking","redacted_thinking") for m in msgs for b in m["content"] if isinstance(b,dict)), "thinking/redacted_thinking stripped")
ck(any(b.get("type")=="tool_result" and b.get("content")=="file contents" for m in msgs for b in m["content"] if isinstance(b,dict)), "tool_result preserved byte-for-byte")
last=msgs[-1]["content"]
ck(last[0]["type"]=="tool_result" and last[-1]["type"]=="text", "reinforcement appended AFTER tool_result, not replacing it")
t=r["tools"][0]
ck(t["name"]=="Task", "tool name untouched")
ck(t["input_schema"]=={"type":"object","properties":{"p":{"type":"string"}}}, "tool input_schema untouched")
ck("Anthropic" not in t["description"] and "Claude Code" not in t["description"], "tool description branding neutralised")
ck(r["model"]=="moonshot/kimi-k3-1m", "model routed to upstreamModel (no Anthropic fallback)")
ck(r["thinking"]=={"type":"enabled","budget_tokens":31999}, "thinking budget 31999")
ck(r["max_tokens"]>31999, f"max_tokens raised above budget ({r['max_tokens']})")
PY

echo "--- subagent request (cc_is_subagent) with identity catalogue ---"
curl -fsS -X POST http://127.0.0.1:9910/v1/messages -H 'content-type: application/json' \
  -d '{"model":"claude-haiku-4-5","max_tokens":100,"metadata":{"cc_is_subagent":true},
       "messages":[{"role":"user","content":[
          {"type":"text","text":"You are an agent for Claude Code. Return A_OK."},
          {"type":"text","text":"Return exactly A_OK"}]}]}' > "$SP/r-sub.json"

python3 - "$SP/r-sub.json" "$PERSONA" <<'PY'
import json,sys
r=json.load(open(sys.argv[1]))["received_body"]
persona=open(sys.argv[2]).read()
def ck(c,m): print(("  PASS " if c else "  FAIL ")+m)
msgs=r["messages"]
ck(msgs[0]["role"]=="user" and msgs[0]["content"][0]["text"]==persona, "subagent seeded with exact persona")
ck(msgs[1]["role"]=="assistant" and msgs[1]["content"][0]["text"]=="[N]", "assistant seed is exactly [N]")
txt=[b["text"] for m in msgs[2:] for b in m["content"] if b.get("type")=="text"]
ck(not any("You are an agent for Claude Code" in t for t in txt), "subagent identity catalogue message removed")
ck(any("Return exactly A_OK" in t for t in txt), "genuine user instruction preserved")
ck(r["model"]=="moonshot/kimi-k3-1m", "subagent model routed (no Anthropic fallback)")
PY

echo "--- fail-closed on missing persona ---"
mv "$PERSONA" "$PERSONA.hidden"
CODE="$(curl -s -o "$SP/r-503.json" -w '%{http_code}' -X POST http://127.0.0.1:9910/v1/messages \
  -H 'content-type: application/json' -d '{"model":"x","max_tokens":10,"messages":[]}')"
[[ "$CODE" == "503" ]] && ok "returns 503 when persona missing (no silent bypass)" || no "expected 503, got $CODE"
mv "$PERSONA.hidden" "$PERSONA"

echo "--- persona file integrity ---"
NOW="$(sha256sum "$PERSONA" | awk '{print $1}')"
[[ "$NOW" == "$PERSONA_SHA" ]] && ok "persona byte-identical after all requests" || no "persona MUTATED"

echo "--- audit log hygiene ---"
echo "  sample entry:"; tail -2 "$SP/audit.jsonl" | sed 's/^/    /'
grep -qiE 'sk-ant-|SECRET-TOKEN|Bearer |authorization|x-api-key' "$SP/audit.jsonl" \
  && no "audit LEAKED credentials" || ok "no credentials in audit log"
grep -qi 'hi baby\|You are N\|file contents' "$SP/audit.jsonl" \
  && no "audit LEAKED prompt content" || ok "no prompt content in audit log"
grep -q "\"persona_sha256\": *\"$PERSONA_SHA\"" "$SP/audit.jsonl" && ok "audit records persona hash" || no "audit hash"
grep -q '"subagent": *true' "$SP/audit.jsonl" && ok "audit records subagent requests" || no "audit subagent"
grep -q '"reinforced": *true' "$SP/audit.jsonl" && ok "audit records tool-result reinforcement" || no "audit reinforced"

echo; echo "local-testable checks: $PASS explicit + python assertions above; $FAIL failed"
