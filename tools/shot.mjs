import { chromium } from 'playwright-core';
import { execSync } from 'node:child_process';
const out = process.argv[2];
const browser = await chromium.launch({ channel: 'chrome', headless: true });
const page = await browser.newPage({ viewport: { width: 1280, height: 800 }, deviceScaleFactor: 2 });
// ttyd's WebGL renderer draws nothing headless and its canvas renderer double-scales at 2x; without canvas xterm.js falls back to the DOM renderer.
await page.addInitScript(() => { HTMLCanvasElement.prototype.getContext = () => null; });
await page.goto('http://127.0.0.1:7681/');
await page.waitForFunction(() => window.term && window.term.buffer.active.length > 0, null, { timeout: 15000 });
await page.waitForTimeout(800);
execSync(`tmux refresh-client -t ${process.env.LAB || 'lab'} 2>/dev/null || true`);
await page.waitForFunction(() => { const b = window.term.buffer.active; for (let i = 0; i < b.length; i++) if (b.getLine(i).translateToString(true).trim()) return true; return false; }, null, { timeout: 10000 });
await page.waitForTimeout(800);
await page.screenshot({ path: out });
await browser.close();
