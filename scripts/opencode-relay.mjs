#!/usr/bin/env node
// Minimal host relay for the OpenCode appliance bridge.
//
// Serves the guest oc.sh client and forwards POST requests to the OpenCode
// Console Go inference endpoint with the API key from .env (or the process
// environment). The API key is never logged or served to the guest.

import http from "node:http";
import fs from "node:fs";
import path from "node:path";
import { Readable } from "node:stream";
import { pipeline } from "node:stream/promises";
import { fileURLToPath } from "node:url";

const SCRIPT_DIR = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(SCRIPT_DIR, "..");
const ENV_FILE = process.env.OPENCODE_ENV_FILE
  ? path.resolve(process.env.OPENCODE_ENV_FILE)
  : path.join(REPO_ROOT, ".env");
const OC_SCRIPT = path.join(REPO_ROOT, "scripts", "oc.sh");

const UPSTREAM_HTTP = {
  "/relay/go/openai/v1/chat/completions":
    "https://opencode.ai/inference/go/openai/v1/chat/completions",
  "/relay/go/openai/v1/responses":
    "https://opencode.ai/inference/go/openai/v1/responses",
  "/relay/openai/v1/chat/completions":
    "https://opencode.ai/inference/openai/v1/chat/completions",
  "/relay/openai/v1/responses":
    "https://opencode.ai/inference/openai/v1/responses",
};

const UPSTREAM_STREAM = {
  "/relay/stream/go/openai/v1/chat/completions":
    "https://opencode.ai/inference/go/openai/v1/chat/completions",
  "/relay/stream/openai/v1/chat/completions":
    "https://opencode.ai/inference/openai/v1/chat/completions",
};

// Guest APK requests under /alpine/* are proxied to the Alpine mirror so the
// Linux appliance needs only the virtual gateway (10.0.2.2:8765), no guest DNS
// or TLS. Override the mirror root with OPENCODE_ALPINE_MIRROR if needed.
const ALPINE_MIRROR = (
  process.env.OPENCODE_ALPINE_MIRROR ||
  "https://dl-cdn.alpinelinux.org/alpine"
).replace(/\/+$/, "");

function loadDotEnv(file) {
  let raw;
  try {
    raw = fs.readFileSync(file, "utf8");
  } catch {
    return null;
  }
  for (const line of raw.split(/\r?\n/)) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith("#")) continue;
    const match = trimmed.match(
      /^(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$/,
    );
    if (!match) continue;
    const key = match[1];
    if (process.env[key] !== undefined && process.env[key] !== "") continue;
    let value = match[2].trim();
    if (
      (value.startsWith('"') && value.endsWith('"')) ||
      (value.startsWith("'") && value.endsWith("'"))
    ) {
      value = value.slice(1, -1);
    }
    process.env[key] = value;
  }
  return file;
}

const envSource = loadDotEnv(ENV_FILE);
const API_KEY = process.env.OPENCODE_API_KEY;
if (!API_KEY) {
  console.error(
    `opencode-relay: missing OPENCODE_API_KEY (create ${ENV_FILE} from .env.example or export it)`,
  );
  process.exit(1);
}

const HOST = process.env.OPENCODE_RELAY_HOST || "127.0.0.1";
const PORT = Number(process.env.OPENCODE_RELAY_PORT || "8765");
if (!Number.isInteger(PORT) || PORT <= 0 || PORT > 65535) {
  console.error(`opencode-relay: invalid port: ${process.env.OPENCODE_RELAY_PORT}`);
  process.exit(1);
}

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Access-Control-Allow-Headers":
    "Content-Type, Authorization, x-opencode-session, X-Opencode-Session, X-Api-Key",
};

function baseHeaders(extra = {}) {
  return {
    ...CORS_HEADERS,
    "Connection": "close",
    ...extra,
  };
}

function readBody(req, limit = 4 * 1024 * 1024) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let total = 0;
    req.on("data", (chunk) => {
      total += chunk.length;
      if (total > limit) {
        reject(new Error("request body too large"));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on("end", () => resolve(Buffer.concat(chunks).toString("utf8")));
    req.on("error", reject);
  });
}

async function relayAlpine(req, res, url) {
  const suffix = url.pathname.slice("/alpine".length) || "/";
  const target = `${ALPINE_MIRROR}${suffix}${url.search}`;
  const started = Date.now();
  console.log(`[alpine] ${req.method} ${target}`);

  const controller = new AbortController();
  res.on("close", () => {
    if (!res.writableEnded) controller.abort();
  });

  try {
    const upstream = await fetch(target, {
      method: req.method,
      headers: {
        "Accept": req.headers.accept || "*/*",
        // Keep bytes/length identical for tarballs and indexes.
        "Accept-Encoding": "identity",
        "User-Agent": "lodolite-alpine-proxy/1.0",
      },
      redirect: "follow",
      signal: controller.signal,
    });

    const headers = baseHeaders();
    for (const name of [
      "content-type",
      "content-length",
      "cache-control",
      "last-modified",
      "etag",
      "expires",
    ]) {
      const value = upstream.headers.get(name);
      if (value !== null) headers[name] = value;
    }
    if (!headers["content-type"]) {
      headers["content-type"] = "application/octet-stream";
    }

    res.writeHead(upstream.status, headers);
    if (
      req.method === "HEAD" ||
      !upstream.body ||
      upstream.status === 204 ||
      upstream.status === 304
    ) {
      res.end();
    } else {
      await pipeline(Readable.fromWeb(upstream.body), res);
    }
    console.log(
      `[alpine] ${req.method} ${target} status=${upstream.status} ` +
        `bytes=${headers["content-length"] || "stream"} ms=${Date.now() - started}`,
    );
  } catch (err) {
    if (controller.signal.aborted) {
      console.log(
        `[alpine] ${req.method} ${target} client disconnected ms=${Date.now() - started}`,
      );
      return;
    }
    console.error(`[alpine] upstream error for ${target}:`, err);
    if (!res.headersSent) {
      const text = JSON.stringify({
        error: "alpine_upstream_error",
        message: String((err && err.message) || err),
      });
      res.writeHead(
        502,
        baseHeaders({
          "Content-Type": "application/json",
          "Content-Length": String(Buffer.byteLength(text)),
        }),
      );
      res.end(text);
    } else if (!res.writableEnded) {
      res.destroy(err);
    }
  }
}

async function relayPost(req, res, targetUrl) {
  let body;
  try {
    body = await readBody(req);
  } catch (err) {
    const text = JSON.stringify({
      error: "relay_bad_request",
      message: String((err && err.message) || err),
    });
    res.writeHead(
      413,
      baseHeaders({
        "Content-Type": "application/json",
        "Content-Length": String(Buffer.byteLength(text)),
      }),
    );
    res.end(text);
    return;
  }

  const session = req.headers["x-opencode-session"] || "relay-session-1";
  const contentType = req.headers["content-type"] || "application/json";
  const started = Date.now();
  console.log(`[relay] POST ${targetUrl} session=${session} bytes=${body.length}`);

  try {
    const upstream = await fetch(targetUrl, {
      method: "POST",
      headers: {
        "Authorization": `Bearer ${API_KEY}`,
        "Content-Type": contentType,
        "User-Agent": "my-coding-agent/1.0",
        "x-opencode-session": session,
      },
      body,
    });
    const text = await upstream.text();
    console.log(
      `[relay] upstream status=${upstream.status} ms=${Date.now() - started}`,
    );
    const headers = baseHeaders({
      "Content-Type": upstream.headers.get("content-type") || "application/json",
      "Content-Length": String(Buffer.byteLength(text)),
      "X-Relay-Upstream-Status": String(upstream.status),
      "X-Relay-Upstream-Ms": String(Date.now() - started),
    });
    for (const name of ["x-opencode-log-id", "x-zen-model"]) {
      const value = upstream.headers.get(name);
      if (value) headers[`X-Relay-${name}`] = value;
    }
    res.writeHead(upstream.status, headers);
    res.end(text);
  } catch (err) {
    console.error("[relay] upstream error:", err);
    const text = JSON.stringify({
      error: "relay_upstream_error",
      message: String((err && err.message) || err),
    });
    res.writeHead(
      502,
      baseHeaders({
        "Content-Type": "application/json",
        "Content-Length": String(Buffer.byteLength(text)),
      }),
    );
    res.end(text);
  }
}

async function relayStreamPost(req, res, targetUrl) {
  let body;
  try {
    body = await readBody(req);
  } catch (err) {
    const text = JSON.stringify({
      error: "relay_bad_request",
      message: String((err && err.message) || err),
    });
    res.writeHead(
      413,
      baseHeaders({
        "Content-Type": "application/json",
        "Content-Length": String(Buffer.byteLength(text)),
      }),
    );
    res.end(text);
    return;
  }

  let parsed;
  try {
    parsed = JSON.parse(body);
  } catch (err) {
    const text = JSON.stringify({
      error: "relay_bad_json",
      message: String((err && err.message) || err),
    });
    res.writeHead(
      400,
      baseHeaders({
        "Content-Type": "application/json",
        "Content-Length": String(Buffer.byteLength(text)),
      }),
    );
    res.end(text);
    return;
  }

  parsed.stream = true;
  parsed.stream_options = {
    ...(parsed.stream_options || {}),
    include_usage: true,
  };

  const session = req.headers["x-opencode-session"] || "relay-session-1";
  const contentType = req.headers["content-type"] || "application/json";
  const started = Date.now();
  console.log(
    `[relay] STREAM POST ${targetUrl} session=${session} bytes=${body.length}`,
  );

  const controller = new AbortController();
  res.on("close", () => {
    if (!res.writableEnded) controller.abort();
  });

  try {
    const upstream = await fetch(targetUrl, {
      method: "POST",
      headers: {
        "Authorization": `Bearer ${API_KEY}`,
        "Content-Type": contentType,
        "User-Agent": "my-coding-agent/1.0",
        "x-opencode-session": session,
      },
      body: JSON.stringify(parsed),
      signal: controller.signal,
    });

    if (!upstream.ok || !upstream.body) {
      const text = await upstream.text();
      console.log(
        `[relay] STREAM upstream status=${upstream.status} ms=${Date.now() - started}`,
      );
      res.writeHead(
        upstream.status || 502,
        baseHeaders({
          "Content-Type": upstream.headers.get("content-type") || "application/json",
          "Content-Length": String(Buffer.byteLength(text)),
        }),
      );
      res.end(text);
      return;
    }

    if (res.socket) res.socket.setNoDelay(true);
    res.writeHead(
      200,
      baseHeaders({
        "Content-Type": "application/x-ndjson; charset=utf-8",
        "Cache-Control": "no-store",
      }),
    );
    res.flushHeaders();

    const writeEvent = (event) => {
      res.write(JSON.stringify(event) + "\n");
    };

    const reader = upstream.body.getReader();
    const decoder = new TextDecoder();
    let buffer = "";
    let full = "";
    let sawDone = false;
    let failed = false;

    const handleLine = (line) => {
      if (!line.startsWith("data:")) return;
      const data = line.slice(5).trim();
      if (!data) return;
      if (data === "[DONE]") {
        sawDone = true;
        return;
      }
      let event;
      try {
        event = JSON.parse(data);
      } catch {
        return;
      }
      if (event.error) {
        failed = true;
        writeEvent({
          type: "error",
          message:
            event.error.message || JSON.stringify(event.error),
        });
        return;
      }
      const delta = event.choices?.[0]?.delta;
      const text = delta && delta.content;
      if (typeof text === "string" && text.length > 0) {
        full += text;
        writeEvent({ type: "delta", text });
      }
    };

    while (!sawDone) {
      const { value, done } = await reader.read();
      if (done) break;
      buffer += decoder.decode(value, { stream: true });
      let newline;
      while ((newline = buffer.indexOf("\n")) !== -1) {
        const line = buffer.slice(0, newline).replace(/\r$/, "");
        buffer = buffer.slice(newline + 1);
        handleLine(line);
        if (sawDone) break;
      }
    }
    const tailLine = buffer.replace(/\r$/, "");
    if (tailLine) handleLine(tailLine);

    if (!failed) {
      writeEvent({ type: "complete", content: full });
    }
    res.end();
    console.log(
      `[relay] STREAM done ms=${Date.now() - started} chars=${full.length}${failed ? " (error)" : ""}`,
    );
  } catch (err) {
    if (controller.signal.aborted) {
      console.log(`[relay] STREAM client disconnected ms=${Date.now() - started}`);
      return;
    }
    console.error("[relay] stream upstream error:", err);
    if (!res.headersSent) {
      const text = JSON.stringify({
        error: "relay_upstream_error",
        message: String((err && err.message) || err),
      });
      res.writeHead(
        502,
        baseHeaders({
          "Content-Type": "application/json",
          "Content-Length": String(Buffer.byteLength(text)),
        }),
      );
      res.end(text);
    } else if (!res.writableEnded) {
      res.write(
        JSON.stringify({
          type: "error",
          message: String((err && err.message) || err),
        }) + "\n",
      );
      res.end();
    }
  }
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, `http://${req.headers.host || "127.0.0.1"}`);

  if (req.method === "OPTIONS") {
    res.writeHead(204, baseHeaders());
    res.end();
    return;
  }

  if (req.method === "GET" && url.pathname === "/health") {
    const text = JSON.stringify({
      ok: true,
      relay: "opencode-localhost",
      keyConfigured: true,
    });
    res.writeHead(
      200,
      baseHeaders({
        "Content-Type": "application/json",
        "Content-Length": String(Buffer.byteLength(text)),
      }),
    );
    res.end(text);
    return;
  }

  if (req.method === "GET" && url.pathname === "/oc.sh") {
    fs.readFile(OC_SCRIPT, (err, data) => {
      if (err) {
        const text = JSON.stringify({
          error: "oc_sh_missing",
          message: err.message,
        });
        res.writeHead(
          404,
          baseHeaders({
            "Content-Type": "application/json",
            "Content-Length": String(Buffer.byteLength(text)),
          }),
        );
        res.end(text);
        return;
      }
      res.writeHead(
        200,
        baseHeaders({
          "Content-Type": "text/plain; charset=utf-8",
          "Content-Length": String(data.length),
          "Cache-Control": "no-store",
        }),
      );
      res.end(data);
    });
    return;
  }

  if (url.pathname === "/alpine" || url.pathname.startsWith("/alpine/")) {
    if (req.method !== "GET" && req.method !== "HEAD") {
      const text = JSON.stringify({
        error: "method_not_allowed",
        allow: ["GET", "HEAD"],
      });
      res.writeHead(
        405,
        baseHeaders({
          "Allow": "GET, HEAD",
          "Content-Type": "application/json",
          "Content-Length": String(Buffer.byteLength(text)),
        }),
      );
      res.end(text);
      return;
    }
    await relayAlpine(req, res, url);
    return;
  }

  if (req.method === "POST" && UPSTREAM_HTTP[url.pathname]) {
    await relayPost(req, res, UPSTREAM_HTTP[url.pathname]);
    return;
  }

  if (req.method === "POST" && UPSTREAM_STREAM[url.pathname]) {
    await relayStreamPost(req, res, UPSTREAM_STREAM[url.pathname]);
    return;
  }

  const text = JSON.stringify({ error: "not_found", path: url.pathname });
  res.writeHead(
    404,
    baseHeaders({
      "Content-Type": "application/json",
      "Content-Length": String(Buffer.byteLength(text)),
    }),
  );
  res.end(text);
});

server.listen(PORT, HOST, () => {
  console.log(`OpenCode relay listening at http://${HOST}:${PORT}/`);
  console.log(`  oc.sh: http://${HOST}:${PORT}/oc.sh`);
  console.log(`  alpine mirror: http://${HOST}:${PORT}/alpine/ -> ${ALPINE_MIRROR}/`);
  console.log(`  chat:  http://${HOST}:${PORT}/relay/go/openai/v1/chat/completions`);
  console.log(
    `  stream: http://${HOST}:${PORT}/relay/stream/go/openai/v1/chat/completions`,
  );
  console.log(
    envSource
      ? `  key:   loaded from ${envSource}`
      : "  key:   loaded from environment",
  );
});
