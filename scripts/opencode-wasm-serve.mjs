#!/usr/bin/env node
// Local dev server for the browser oc.sh console.
//
// Serves the ldlt-arm web/linux page (with a same-origin proxy for /relay/*,
// /alpine/*, /oc.sh, and /health) so the guest's virtual 10.0.2.2:8765
// requests can be backed by the host OpenCode relay without opening it to
// cross-origin pages.

import http from "node:http";
import { createReadStream, existsSync, statSync } from "node:fs";
import { extname, resolve, sep } from "node:path";

const webDir = resolve(process.env.LINUX_WASM_WEB || "../ldlt-arm/web/linux");
const port = Number(process.env.OPENCODE_WASM_PORT || 8080);
const relay = new URL(process.env.OPENCODE_RELAY_URL || "http://127.0.0.1:8765");

const MIME = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".mjs": "text/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".wasm": "application/wasm",
  ".gz": "application/gzip",
  ".dtb": "application/octet-stream",
  ".bin": "application/octet-stream",
  ".png": "image/png",
  ".svg": "image/svg+xml",
  ".txt": "text/plain; charset=utf-8",
};

function relayReady() {
  return new Promise((resolveReady) => {
    const req = http.get(new URL("/health", relay), (res) => {
      res.resume();
      resolveReady(res.statusCode === 200);
    });
    req.on("error", () => resolveReady(false));
    req.setTimeout(2000, () => {
      req.destroy();
      resolveReady(false);
    });
  });
}

function proxyRelay(req, res) {
  const target = new URL(req.url, relay);
  const headers = { ...req.headers, host: relay.host };
  const preq = http.request(
    target,
    { method: req.method, headers },
    (pres) => {
      res.writeHead(pres.statusCode || 502, pres.headers);
      pres.pipe(res);
    },
  );
  preq.on("error", (err) => {
    if (!res.headersSent) {
      res.writeHead(502, { "content-type": "text/plain; charset=utf-8" });
    }
    res.end(`relay proxy error: ${err.message}\n`);
  });
  req.pipe(preq);
}

function redirect(res, location) {
  res.writeHead(302, { location, "content-type": "text/plain; charset=utf-8" });
  res.end(`redirecting to ${location}\n`);
}

const server = http.createServer((req, res) => {
  const url = new URL(req.url || "/", `http://127.0.0.1:${port}`);
  if (
    url.pathname === "/oc.sh" ||
    url.pathname === "/health" ||
    url.pathname.startsWith("/relay/") ||
    url.pathname === "/alpine" ||
    url.pathname.startsWith("/alpine/")
  ) {
    proxyRelay(req, res);
    return;
  }

  if (url.pathname === "/" || url.pathname === "/linux") {
    redirect(res, "/linux/?opencode=1");
    return;
  }
  if (!url.pathname.startsWith("/linux/")) {
    res.writeHead(404, { "content-type": "text/plain; charset=utf-8" });
    res.end("not found\n");
    return;
  }
  if (req.method !== "GET" && req.method !== "HEAD") {
    res.writeHead(405, { "content-type": "text/plain; charset=utf-8" });
    res.end("method not allowed\n");
    return;
  }

  const relative = decodeURIComponent(url.pathname.slice("/linux/".length)) || "index.html";
  const filePath = resolve(webDir, relative);
  if (filePath !== webDir && !filePath.startsWith(webDir + sep)) {
    res.writeHead(403, { "content-type": "text/plain; charset=utf-8" });
    res.end("forbidden\n");
    return;
  }
  if (!existsSync(filePath) || !statSync(filePath).isFile()) {
    res.writeHead(404, { "content-type": "text/plain; charset=utf-8" });
    res.end("not found\n");
    return;
  }
  const stat = statSync(filePath);
  res.writeHead(200, {
    "content-type": MIME[extname(filePath).toLowerCase()] || "application/octet-stream",
    "content-length": stat.size,
    "cache-control": "no-store",
  });
  if (req.method === "HEAD") {
    res.end();
    return;
  }
  createReadStream(filePath).pipe(res);
});

const wasmPath = resolve(webDir, "linux-machine.wasm");
if (!existsSync(wasmPath)) {
  console.error(`opencode-wasm-serve: missing ${wasmPath}`);
  console.error("  run: make opencode-wasm");
  process.exit(2);
}

const ok = await relayReady();
if (!ok) {
  console.error(`opencode-wasm-serve: relay is not reachable at ${relay.origin}`);
  console.error("  start it first in another terminal with: make opencode-relay");
  process.exit(2);
}

server.listen(port, "127.0.0.1", () => {
  console.log(`OpenCode browser console: http://localhost:${port}/linux/?opencode=1`);
  console.log(`  linear output: http://localhost:${port}/linux/?opencode=1&ocui=plain`);
  console.log(`  serving ${webDir}`);
  console.log(`  proxying /relay/*, /alpine/*, /oc.sh, /health -> ${relay.origin}`);
});
