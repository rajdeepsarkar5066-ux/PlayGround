#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
PORT="${PORT:-3000}"
OPENCODE_WEB_DIR="${OPENCODE_WEB_DIR:-${RUNNER_TEMP:-/tmp}/omgithub-web}"
DIST_DIR="$PROJECT_DIR/dist"

run() { /usr/bin/time -p "$@"; }

[[ "$PORT" =~ ^[0-9]+$ ]] || { echo "PORT must be numeric: $PORT" >&2; exit 1; }
run mkdir -p "$OPENCODE_WEB_DIR" "$DIST_DIR"

if [[ -f "$PROJECT_DIR/package.json" ]]; then
  if [[ -f "$PROJECT_DIR/package-lock.json" ]]; then
    run npm ci --no-audit --no-fund --prefix "$PROJECT_DIR"
  else
    run npm install --no-audit --no-fund --prefix "$PROJECT_DIR"
  fi
  run npm --prefix "$PROJECT_DIR" run build
  if [[ ! -f "$DIST_DIR/index.html" ]]; then
    echo "Build completed but did not produce $DIST_DIR/index.html" >&2
    exit 1
  fi
elif [[ -f "$PROJECT_DIR/index.html" ]]; then
  run cp "$PROJECT_DIR/index.html" "$DIST_DIR/index.html"
else
  # Keep a browsable, explicit setup page available in a fresh project that has no app source yet.
  run tee "$DIST_DIR/index.html" >/dev/null <<'HTML'
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover"><meta name="theme-color" content="#101a19"><title>PlayGround · Build Preview</title>
<style>
*{box-sizing:border-box}body{margin:0;min-height:100vh;background:#101a19;color:#eff4e8;font:16px/1.5 system-ui,-apple-system,Segoe UI,sans-serif;display:grid;place-items:center;padding:24px}.card{width:min(720px,100%);border:1px solid #ffffff20;border-radius:28px;padding:clamp(28px,7vw,64px);background:radial-gradient(ellipse at 82% 4%,#346b4a55,transparent 45%),linear-gradient(145deg,#192b28,#111b1a);box-shadow:0 28px 90px #0008}.tag{color:#a6d69d;text-transform:uppercase;letter-spacing:.18em;font-size:12px;font-weight:800}.blocks{height:104px;display:flex;align-items:end;gap:8px;margin:34px 0}.blocks i{display:block;width:48px;height:48px;background:#56834a;box-shadow:inset 0 -12px #385d3c,inset -8px 0 #477343;transform:skewY(-8deg);border-radius:3px}.blocks i:nth-child(2n){height:70px;background:#83ad5c;box-shadow:inset 0 -15px #547447,inset -8px 0 #71914e}.blocks i:nth-child(3){height:94px;background:#b49b69;box-shadow:inset 0 -16px #806b4e,inset -8px 0 #a08559}.blocks i:nth-child(4){height:60px}.blocks i:nth-child(5){height:82px}h1{font-size:clamp(34px,8vw,58px);letter-spacing:-.055em;line-height:1.04;margin:12px 0 16px}.copy{color:#b5c3b9;max-width:48ch}.status{display:inline-flex;align-items:center;gap:9px;margin-top:24px;padding:9px 13px;border:1px solid #ffffff20;border-radius:99px;color:#d9e7d6;font-size:13px}.dot{width:8px;height:8px;border-radius:50%;background:#91d879;box-shadow:0 0 14px #91d879}footer{margin-top:42px;color:#73867a;font-size:12px}@media(max-width:480px){.blocks{height:76px;margin:26px 0}.blocks i{width:38px;height:38px}.blocks i:nth-child(2n){height:55px}.blocks i:nth-child(3){height:70px}.blocks i:nth-child(4){height:48px}.blocks i:nth-child(5){height:62px}}
</style></head><body><main class="card"><div class="tag">PlayGround · Project Preview</div><div class="blocks" aria-hidden="true"><i></i><i></i><i></i><i></i><i></i></div><h1>Your world<br>starts here.</h1><p class="copy">The preview server is running, but no app entry point was found. Add an <code>index.html</code> or a package build that outputs <code>dist/index.html</code> to replace this setup screen.</p><div class="status"><span class="dot"></span> Static preview is online</div><footer>Built and served locally · mobile-ready viewport</footer></main></body></html>
HTML
fi

run node -e 'const fs=require("node:fs");const project=process.argv[1],directory=process.argv[2];fs.writeFileSync(process.argv[3],JSON.stringify({project,directory},null,2)+"\n")' "$PROJECT_DIR" "$DIST_DIR" "$OPENCODE_WEB_DIR/deployment-output.json"
echo "Serving $DIST_DIR on 0.0.0.0:$PORT"
run node - "$DIST_DIR" "$PORT" <<'NODE'
const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const root = path.resolve(process.argv[2]);
const port = Number(process.argv[3]);
const types = {'.html':'text/html; charset=utf-8','.css':'text/css; charset=utf-8','.js':'application/javascript; charset=utf-8','.json':'application/json','.svg':'image/svg+xml','.png':'image/png','.jpg':'image/jpeg','.webp':'image/webp'};
const server = http.createServer((req,res) => {
  let pathname;
  try { pathname = decodeURIComponent(new URL(req.url, 'http://localhost').pathname); } catch { res.writeHead(400).end('Bad request'); return; }
  let file = path.resolve(root, '.' + pathname);
  if (file !== root && !file.startsWith(root + path.sep)) { res.writeHead(403).end('Forbidden'); return; }
  try { if (fs.statSync(file).isDirectory()) file = path.join(file, 'index.html'); }
  catch { if (!path.extname(pathname)) file = path.join(root, 'index.html'); }
  fs.readFile(file, (error, content) => {
    if (error) { res.writeHead(404).end('Not found'); return; }
    res.writeHead(200, {'Content-Type':types[path.extname(file)] || 'application/octet-stream','Cache-Control':'no-store'});
    res.end(content);
  });
});
server.listen(port, '0.0.0.0');
for (const signal of ['SIGINT','SIGTERM']) process.on(signal, () => server.close(() => process.exit(0)));
NODE
