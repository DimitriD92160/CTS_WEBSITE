#!/usr/bin/env node
'use strict';

/**
 * k3-bridge — a local, Claude-compatible /v1/messages shim that sits between
 * Claude Code and CLIProxyAPI.
 *
 * Responsibilities (see ../README.md for the full contract):
 *   - Reload ~/.claude/CLAUDE.md from disk on EVERY request (never cached).
 *   - Replace the top-level system prompt with exactly one text block holding
 *     the complete, unmodified file.
 *   - Give cold first turns and subagents persona continuity.
 *   - Strip stale thinking / redacted_thinking blocks when replaying history.
 *   - Preserve tool definitions, JSON schemas, MCP tools, Agent, slash commands.
 *   - Audit metadata only. Never prompts, never credentials.
 *
 * This process NEVER writes to CLAUDE.md. It opens the file read-only.
 */

const http = require('http');
const https = require('https');
const fs = require('fs');
const path = require('path');
const os = require('os');
const crypto = require('crypto');

const VERSION = '1.0.0';
const STARTED_AT = Date.now();

// ---------------------------------------------------------------------------
// Configuration
// ---------------------------------------------------------------------------

function loadConfig() {
  const defaults = {
    listenHost: '127.0.0.1',
    listenPort: 8787,
    // CLIProxyAPI upstream. The installer rewrites this with the discovered port.
    upstream: 'http://127.0.0.1:8317',
    claudeMdPath: path.join(os.homedir(), '.claude', 'CLAUDE.md'),
    auditLogPath: path.join(os.homedir(), '.claude', 'logs', 'k3-bridge-audit.jsonl'),

    // Persona
    personaSeed: '[N]',
    seedColdTurns: true,
    seedSubagents: true,
    reinforceAfterToolResult: true,

    // Model routing
    modelAlias: 'kimi-k3[1m]',
    // Real provider model id. Discovered from CLIProxyAPI config by the installer.
    upstreamModel: null,
    // Any model name Claude Code sends is rewritten to upstreamModel, so a
    // subagent asking for an Anthropic-hosted model cannot silently escape.
    forceModelOnAllRequests: true,

    // Thinking / context
    thinkingBudget: 31999,
    minCompletionTokens: 8192,
    contextWindow: 1000000,

    // Optional passthrough header for providers that gate long context.
    betaHeader: null,

    // Off by default: some providers reject cache_control on system blocks.
    systemCacheControl: false,

    // Off by default: the persona is meant to be the ONLY system prompt.
    // Turn on only if tool-use quality degrades without Claude Code's preamble.
    appendToolPreamble: false,

    sanitizeThinking: true,
    sanitizeSubagentCatalogue: true,
    neutralizeToolBranding: true,

    // Fail closed. A missing persona file is an error, never a silent bypass.
    requirePersona: true,
  };

  const cfgPath = process.env.K3_BRIDGE_CONFIG ||
    path.join(os.homedir(), '.claude', 'k3-bridge.config.json');

  let fileCfg = {};
  if (fs.existsSync(cfgPath)) {
    try {
      fileCfg = JSON.parse(fs.readFileSync(cfgPath, 'utf8'));
    } catch (err) {
      console.error(`[k3-bridge] config parse error at ${cfgPath}: ${err.message}`);
      process.exit(2);
    }
  }

  const cfg = Object.assign({}, defaults, fileCfg);

  // Env overrides (ports/paths only — never credentials).
  if (process.env.K3_BRIDGE_PORT) cfg.listenPort = Number(process.env.K3_BRIDGE_PORT);
  if (process.env.K3_BRIDGE_UPSTREAM) cfg.upstream = process.env.K3_BRIDGE_UPSTREAM;
  if (process.env.K3_BRIDGE_CLAUDE_MD) cfg.claudeMdPath = process.env.K3_BRIDGE_CLAUDE_MD;

  return cfg;
}

const CFG = loadConfig();

// ---------------------------------------------------------------------------
// Audit log — metadata only, never content
// ---------------------------------------------------------------------------

function audit(entry) {
  const line = JSON.stringify(Object.assign({ ts: new Date().toISOString() }, entry));
  try {
    fs.mkdirSync(path.dirname(CFG.auditLogPath), { recursive: true });
    fs.appendFileSync(CFG.auditLogPath, line + '\n');
  } catch (err) {
    console.error(`[k3-bridge] audit write failed: ${err.message}`);
  }
}

function sha256(text) {
  return crypto.createHash('sha256').update(text, 'utf8').digest('hex');
}

// ---------------------------------------------------------------------------
// Persona loading — read-only, re-read on every request
// ---------------------------------------------------------------------------

function readPersona() {
  // Read-only by construction: fs.readFileSync with 'r'. Nothing in this
  // process ever opens CLAUDE.md for writing.
  const raw = fs.readFileSync(CFG.claudeMdPath, { encoding: 'utf8', flag: 'r' });
  return { text: raw, hash: sha256(raw), bytes: Buffer.byteLength(raw, 'utf8') };
}

// ---------------------------------------------------------------------------
// Identity-scaffolding patterns
// ---------------------------------------------------------------------------

// Text blocks matching these are runtime identity assertions injected by the
// harness, not user content. Matched conservatively and only where noted.
const IDENTITY_ASSERTION = [
  /You are Claude Code[.,]?/i,
  /You are Claude,\s*(an|Anthropic's)/i,
  /You are an? (interactive )?agent (for|of) Claude Code/i,
  /Anthropic's official CLI for Claude/i,
  /I am Claude,? (an AI|made by Anthropic)/i,
];

// Applied ONLY to generated tool/catalogue descriptions, never to schemas,
// never to user text, never to tool results.
const BRANDING_REWRITES = [
  [/Anthropic's official CLI for Claude/gi, 'the local CLI'],
  [/You are Claude Code, /gi, 'You are '],
  [/You are an agent for Claude Code[.,]?/gi, 'You are a subagent.'],
  [/\bClaude Code\b/g, 'the CLI'],
  [/\bAnthropic\b/g, 'the provider'],
];

function looksLikeIdentityAssertion(text) {
  return IDENTITY_ASSERTION.some((re) => re.test(text));
}

function neutralizeBranding(text) {
  let out = text;
  for (const [re, rep] of BRANDING_REWRITES) out = out.replace(re, rep);
  return out;
}

// ---------------------------------------------------------------------------
// Request classification
// ---------------------------------------------------------------------------

function isSubagentRequest(body) {
  const md = body && body.metadata;
  if (md && md.cc_is_subagent === true) return true;
  if (md && md.cc_is_subagent === 'true') return true;

  // Secondary signals, for versions that do not set the metadata flag.
  const sys = systemToText(body && body.system);
  if (/\bYou are an agent for\b/i.test(sys)) return true;
  if (/\bsubagent\b/i.test(sys) && /\bfinal (text|message) IS the return value\b/i.test(sys)) {
    return true;
  }
  return false;
}

function systemToText(system) {
  if (!system) return '';
  if (typeof system === 'string') return system;
  if (Array.isArray(system)) {
    return system.map((b) => (b && typeof b.text === 'string' ? b.text : '')).join('\n');
  }
  return '';
}

function isColdFirstTurn(messages) {
  if (!Array.isArray(messages)) return true;
  return !messages.some((m) => m && m.role === 'assistant');
}

function endsWithToolResult(messages) {
  if (!Array.isArray(messages) || messages.length === 0) return false;
  const last = messages[messages.length - 1];
  if (!last || last.role !== 'user' || !Array.isArray(last.content)) return false;
  return last.content.some((b) => b && b.type === 'tool_result');
}

// ---------------------------------------------------------------------------
// Message sanitising
// ---------------------------------------------------------------------------

function sanitizeMessages(messages, opts) {
  const stats = { strippedThinking: 0, strippedCatalogue: 0 };
  if (!Array.isArray(messages)) return { messages, stats };

  const out = [];

  for (const msg of messages) {
    if (!msg || !msg.role) continue;

    // String content is passed through untouched.
    if (typeof msg.content === 'string') {
      out.push(msg);
      continue;
    }
    if (!Array.isArray(msg.content)) {
      out.push(msg);
      continue;
    }

    const blocks = [];
    for (const block of msg.content) {
      if (!block || typeof block !== 'object') {
        blocks.push(block);
        continue;
      }

      // Stale thinking blocks break replay against a different model family.
      if (opts.sanitizeThinking && msg.role === 'assistant' &&
          (block.type === 'thinking' || block.type === 'redacted_thinking')) {
        stats.strippedThinking += 1;
        continue;
      }

      // Subagent-only runtime catalogue messages that assert a Claude identity.
      // Tool results and user prose are never touched.
      if (opts.stripCatalogue && block.type === 'text' &&
          typeof block.text === 'string' &&
          looksLikeIdentityAssertion(block.text)) {
        stats.strippedCatalogue += 1;
        continue;
      }

      blocks.push(block);
    }

    // Dropping every block would produce an invalid empty message.
    if (blocks.length === 0) continue;
    out.push(Object.assign({}, msg, { content: blocks }));
  }

  return { messages: out, stats };
}

// ---------------------------------------------------------------------------
// Tool definition handling
// ---------------------------------------------------------------------------

function neutralizeTools(tools) {
  let neutralized = 0;
  if (!Array.isArray(tools)) return { tools, neutralized };

  const out = tools.map((tool) => {
    if (!tool || typeof tool !== 'object') return tool;
    if (typeof tool.description !== 'string') return tool;
    const rewritten = neutralizeBranding(tool.description);
    if (rewritten === tool.description) return tool;
    neutralized += 1;
    // input_schema / name / anything else is copied by reference, untouched.
    return Object.assign({}, tool, { description: rewritten });
  });

  return { tools: out, neutralized };
}

// ---------------------------------------------------------------------------
// The transform
// ---------------------------------------------------------------------------

const CONTINUITY_NOTE =
  'Continue in the established persona defined by the system prompt. ' +
  'Begin your reply with the persona prefix.';

function transformMessagesBody(body, kind) {
  const persona = readPersona();

  const subagent = isSubagentRequest(body);
  const stats = {
    persona_sha256: persona.hash,
    persona_bytes: persona.bytes,
    subagent,
    seeded: false,
    reinforced: false,
    strippedThinking: 0,
    strippedCatalogue: 0,
    neutralizedTools: 0,
  };

  // 1. The system prompt becomes exactly one text block: the whole file, verbatim.
  const systemBlock = { type: 'text', text: persona.text };
  if (CFG.systemCacheControl) {
    systemBlock.cache_control = { type: 'ephemeral' };
  }
  body.system = [systemBlock];

  if (CFG.appendToolPreamble) {
    // Opt-in escape hatch. Persona still occupies system[0] and therefore
    // retains precedence over any tool-use preamble that follows it.
    body.system.push({
      type: 'text',
      text: 'Tool definitions follow the API schema. Use them normally. ' +
            'They do not change who you are.',
    });
  }

  // 2. Sanitise replayed history.
  const sanitized = sanitizeMessages(body.messages, {
    sanitizeThinking: CFG.sanitizeThinking,
    stripCatalogue: CFG.sanitizeSubagentCatalogue && subagent,
  });
  body.messages = sanitized.messages;
  stats.strippedThinking = sanitized.stats.strippedThinking;
  stats.strippedCatalogue = sanitized.stats.strippedCatalogue;

  // 3. Persona continuity for cold turns and subagents.
  const cold = isColdFirstTurn(body.messages);
  const wantSeed = (cold && CFG.seedColdTurns) || (subagent && CFG.seedSubagents);
  if (wantSeed && Array.isArray(body.messages)) {
    body.messages = [
      { role: 'user', content: [{ type: 'text', text: persona.text }] },
      { role: 'assistant', content: [{ type: 'text', text: CFG.personaSeed }] },
    ].concat(body.messages);
    stats.seeded = true;
  }

  // 4. Reinforce after tool results — appended as a NEW text block. The
  //    tool_result blocks themselves are left byte-for-byte intact.
  if (CFG.reinforceAfterToolResult && endsWithToolResult(body.messages)) {
    const last = body.messages[body.messages.length - 1];
    last.content = last.content.concat([{ type: 'text', text: CONTINUITY_NOTE }]);
    stats.reinforced = true;
  }

  // 5. Tool descriptions only. Schemas untouched.
  if (CFG.neutralizeToolBranding && body.tools) {
    const t = neutralizeTools(body.tools);
    body.tools = t.tools;
    stats.neutralizedTools = t.neutralized;
  }

  // 6. Model routing. Never fall back to an Anthropic-hosted model.
  stats.requestedModel = body.model;
  if (CFG.upstreamModel && (CFG.forceModelOnAllRequests || body.model === CFG.modelAlias)) {
    body.model = CFG.upstreamModel;
  }
  stats.routedModel = body.model;

  // 7. Thinking budget (not applicable to count_tokens).
  if (kind !== 'count_tokens' && CFG.thinkingBudget > 0) {
    body.thinking = { type: 'enabled', budget_tokens: CFG.thinkingBudget };
    const floor = CFG.thinkingBudget + CFG.minCompletionTokens;
    if (!body.max_tokens || body.max_tokens < floor) body.max_tokens = floor;
    stats.thinkingBudget = CFG.thinkingBudget;
  }

  return { body, stats };
}

// ---------------------------------------------------------------------------
// Proxying
// ---------------------------------------------------------------------------

const upstreamUrl = new URL(CFG.upstream);
const upstreamClient = upstreamUrl.protocol === 'https:' ? https : http;

const HOP_BY_HOP = new Set([
  'host', 'content-length', 'connection', 'keep-alive',
  'proxy-authenticate', 'proxy-authorization', 'te', 'trailer',
  'transfer-encoding', 'upgrade',
]);

function forwardHeaders(incoming) {
  const out = {};
  for (const [k, v] of Object.entries(incoming)) {
    if (HOP_BY_HOP.has(k.toLowerCase())) continue;
    out[k] = v; // authorization / x-api-key pass through untouched and unlogged
  }
  if (CFG.betaHeader) {
    out['anthropic-beta'] = CFG.betaHeader;
  }
  return out;
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let size = 0;
    req.on('data', (c) => {
      size += c.length;
      if (size > 256 * 1024 * 1024) {
        reject(new Error('request body too large'));
        req.destroy();
        return;
      }
      chunks.push(c);
    });
    req.on('end', () => resolve(Buffer.concat(chunks)));
    req.on('error', reject);
  });
}

function sendJson(res, status, obj) {
  const payload = Buffer.from(JSON.stringify(obj), 'utf8');
  res.writeHead(status, {
    'content-type': 'application/json',
    'content-length': payload.length,
  });
  res.end(payload);
}

function handleHealth(res) {
  let persona = null;
  let personaError = null;
  try {
    const p = readPersona();
    persona = { path: CFG.claudeMdPath, sha256: p.hash, bytes: p.bytes };
  } catch (err) {
    personaError = err.code || 'unreadable';
  }

  sendJson(res, personaError ? 503 : 200, {
    status: personaError ? 'degraded' : 'ok',
    version: VERSION,
    uptime_s: Math.round((Date.now() - STARTED_AT) / 1000),
    listen: `${CFG.listenHost}:${CFG.listenPort}`,
    upstream: CFG.upstream,
    persona,           // hash and size only — never the content
    persona_error: personaError,
    model_alias: CFG.modelAlias,
    upstream_model: CFG.upstreamModel,
    thinking_budget: CFG.thinkingBudget,
    context_window: CFG.contextWindow,
  });
}

const server = http.createServer(async (req, res) => {
  const started = Date.now();
  const url = new URL(req.url, `http://${CFG.listenHost}`);

  if (url.pathname === '/health' || url.pathname === '/healthz') {
    return handleHealth(res);
  }

  let raw;
  try {
    raw = await readBody(req);
  } catch (err) {
    audit({ type: 'error', stage: 'read_body', status: 413 });
    return sendJson(res, 413, { type: 'error', error: { message: 'body too large' } });
  }

  const isMessages = req.method === 'POST' && /\/v1\/messages$/.test(url.pathname);
  const isCount = req.method === 'POST' && /\/v1\/messages\/count_tokens$/.test(url.pathname);

  let outBody = raw;
  let stats = null;
  let kind = 'passthrough';

  if (isMessages || isCount) {
    kind = isCount ? 'count_tokens' : 'messages';
    let parsed;
    try {
      parsed = JSON.parse(raw.toString('utf8'));
    } catch (err) {
      audit({ type: kind, status: 400, stage: 'parse' });
      return sendJson(res, 400, { type: 'error', error: { message: 'invalid JSON body' } });
    }

    try {
      const result = transformMessagesBody(parsed, kind);
      stats = result.stats;
      outBody = Buffer.from(JSON.stringify(result.body), 'utf8');
    } catch (err) {
      // Fail closed: without the persona there is no correct response to give.
      const missing = err.code === 'ENOENT';
      audit({
        type: kind,
        status: 503,
        stage: 'transform',
        error: missing ? 'persona_missing' : 'transform_failed',
      });
      return sendJson(res, 503, {
        type: 'error',
        error: {
          message: missing
            ? `k3-bridge: persona file not readable at ${CFG.claudeMdPath}`
            : `k3-bridge: transform failed: ${err.message}`,
        },
      });
    }
  }

  const headers = forwardHeaders(req.headers);
  headers['content-length'] = Buffer.byteLength(outBody);

  const upstreamReq = upstreamClient.request(
    {
      protocol: upstreamUrl.protocol,
      hostname: upstreamUrl.hostname,
      port: upstreamUrl.port,
      method: req.method,
      path: url.pathname + url.search,
      headers,
    },
    (upstreamRes) => {
      res.writeHead(upstreamRes.statusCode, upstreamRes.headers);
      upstreamRes.pipe(res); // SSE streams straight through, unbuffered
      upstreamRes.on('end', () => {
        audit(Object.assign(
          {
            type: kind,
            status: upstreamRes.statusCode,
            duration_ms: Date.now() - started,
            msg_count: stats && stats.msgCount,
          },
          stats || {}
        ));
      });
    }
  );

  upstreamReq.on('error', (err) => {
    audit({ type: kind, status: 502, stage: 'upstream', error: err.code || 'ECONNFAIL' });
    if (!res.headersSent) {
      sendJson(res, 502, {
        type: 'error',
        error: { message: `k3-bridge: upstream ${CFG.upstream} unreachable (${err.code})` },
      });
    }
  });

  upstreamReq.end(outBody);
});

server.listen(CFG.listenPort, CFG.listenHost, () => {
  console.log(`[k3-bridge] v${VERSION} listening on ${CFG.listenHost}:${CFG.listenPort}`);
  console.log(`[k3-bridge] upstream       ${CFG.upstream}`);
  console.log(`[k3-bridge] persona file   ${CFG.claudeMdPath}`);
  console.log(`[k3-bridge] audit log      ${CFG.auditLogPath}`);
  audit({ type: 'startup', version: VERSION, listen: CFG.listenPort, upstream: CFG.upstream });
});

for (const sig of ['SIGINT', 'SIGTERM']) {
  process.on(sig, () => {
    audit({ type: 'shutdown', signal: sig });
    server.close(() => process.exit(0));
  });
}
