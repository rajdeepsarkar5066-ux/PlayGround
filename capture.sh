#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
CAPTURE_URL="${CAPTURE_URL:-}"
CAPTURE_DIR="${CAPTURE_DIR:-}"
PLAYWRIGHT_ROOT="${PLAYWRIGHT_ROOT:-$HOME/.local/share/omgithub-playwright}"

run() { /usr/bin/time -p "$@"; }
[[ -n "$CAPTURE_URL" ]] || { echo 'CAPTURE_URL is required.' >&2; exit 1; }
[[ -n "$CAPTURE_DIR" ]] || { echo 'CAPTURE_DIR is required.' >&2; exit 1; }
[[ "$CAPTURE_URL" == http://* || "$CAPTURE_URL" == https://* ]] || { echo 'CAPTURE_URL must be an absolute HTTP(S) URL.' >&2; exit 1; }
run mkdir -p "$CAPTURE_DIR"

PLAYWRIGHT_ROOT="$PLAYWRIGHT_ROOT" CAPTURE_URL="$CAPTURE_URL" CAPTURE_DIR="$CAPTURE_DIR" run node - <<'NODE'
const { createRequire } = require('node:module');
const path = require('node:path');
const { performance } = require('node:perf_hooks');
const root = process.env.PLAYWRIGHT_ROOT;
const requireFromRuntime = createRequire(path.join(root, 'package.json'));
let chromium;
try { ({ chromium } = requireFromRuntime('playwright')); }
catch (error) { console.error(`Playwright runtime is unavailable: ${error.message}`); process.exit(75); }
const url = process.env.CAPTURE_URL;
const output = process.env.CAPTURE_DIR;
const views = [['desktop', 1440, 900], ['mobile', 390, 844]];
const transient = error => Object.assign(error, { exitCode: 75 });
let browser;
(async () => {
  try {
    const launchStart = performance.now();
    const configPath = path.join(root, 'linux.json');
    let launchOptions = { headless: true };
    try {
      const config = requireFromRuntime('node:fs').readFileSync(configPath, 'utf8');
      launchOptions = JSON.parse(config).browser.launchOptions;
    } catch { /* headless default keeps capture usable if optional config is missing */ }
    browser = await chromium.launch({ ...launchOptions, headless: true, timeout: 30000 }).catch(error => { throw transient(error); });
    console.log(`Browser launch: ${(performance.now() - launchStart).toFixed(0)}ms`);
    for (const [name, width, height] of views) {
      const viewStart = performance.now();
      const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: 1 });
      page.setDefaultTimeout(15000);
      const pageErrors = [];
      page.on('pageerror', error => pageErrors.push(error.message));
      let response;
      try { response = await page.goto(url, { waitUntil: 'networkidle', timeout: 45000 }); }
      catch (error) {
        await page.close().catch(() => {});
        throw transient(error);
      }
      if (!response || !response.ok()) {
        const status = response?.status();
        await page.close().catch(() => {});
        if (!status || status === 408 || status === 429 || status >= 500) throw transient(new Error(`Temporary navigation failure (HTTP ${status || 'no response'}) at ${url}`));
        throw new Error(`Preview returned HTTP ${status} at ${url}`);
      }
      try {
        await page.locator('body').waitFor({ state: 'visible', timeout: 15000 });
        await page.waitForFunction(() => document.readyState === 'complete' && document.body && (document.body.innerText.trim().length > 0 || [...document.querySelectorAll('canvas,svg,img')].some(el => { const r = el.getBoundingClientRect(); return r.width > 0 && r.height > 0; })), null, { timeout: 15000 });
        await page.evaluate(() => document.fonts?.ready);
        if (pageErrors.length) throw new Error(`Page script error: ${pageErrors.join('; ')}`);
        await page.screenshot({ path: path.join(output, `final-${name}.png`), fullPage: false, animations: 'disabled', timeout: 30000 });
      } catch (error) {
        await page.close().catch(() => {});
        if (error.name === 'TimeoutError') throw new Error(`Page loaded but did not render visible content for ${name}: ${error.message}`);
        throw error;
      }
      await page.close();
      console.log(`Capture ${name} (${width}x${height}): ${(performance.now() - viewStart).toFixed(0)}ms`);
    }
  } catch (error) {
    console.error(error);
    process.exitCode = error.exitCode || 1;
  } finally {
    if (browser) {
      try { await browser.close(); console.log('Browser closed.'); }
      catch (error) { console.error(`Unable to close capture browser: ${error.message}`); process.exitCode ||= 75; }
    }
  }
})();
NODE
