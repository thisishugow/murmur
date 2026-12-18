// 從 Rust 重放測試讀取已本地化的事件，以 headless Chromium 驗證 HUD。
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { resolve } from 'node:path';

const [payloadPath, base, playwrightPath, executablePath] = process.argv.slice(2);
const origin = new URL(base).origin;
assert.equal(new URL(origin).hostname, '127.0.0.1');
const require = createRequire(import.meta.url);
const { chromium } = require(resolve(playwrightPath));
const payloads = JSON.parse(await readFile(payloadPath, 'utf8'));
assert.equal(payloads.length, 24);

const browser = await chromium.launch({ headless: true, executablePath });
try {
  const page = await browser.newPage({ viewport: { width: 350, height: 90 } });
  const failures = [];
  const external = [];
  page.on('pageerror', (error) => failures.push(error.message));
  await page.route('**/*', (route) => {
    if (new URL(route.request().url()).origin === origin) return route.continue();
    external.push(true);
    return route.abort();
  });
  await page.addInitScript((initial) => {
    const snapshot = {
      locale: initial.locale,
      status: initial.status,
      settings: { language: 'system' },
      has_key: false,
      permissions: { accessibility: false, microphone: 0 },
      usage: { requests: 0, seconds: 0, characters: 0 },
      history: [],
    };
    let subscribe;
    const handlers = new Map();
    let next = 0;
    window.isTauri = true;
    window.__TAURI_EVENT_PLUGIN_INTERNALS__ = { unregisterListener() {} };
    window.__TAURI_INTERNALS__ = {
      transformCallback(handler) { handlers.set(++next, handler); return next; },
      async invoke(command, args) {
        if (command === 'get_snapshot') return structuredClone(snapshot);
        if (command === 'plugin:event|listen' && args.event === 'murmur-state') {
          subscribe = handlers.get(args.handler);
          return 1;
        }
        if (command === 'plugin:event|unlisten') return;
        throw new Error(`未預期的模擬命令 ${command}`);
      },
    };
    window.replayMonitorStatus = ({ locale, status }) => {
      subscribe({ event: 'murmur-state', id: 1, payload: { ...snapshot, locale, status } });
    };
  }, payloads[0]);
  await page.goto(`${origin}/?hud`);
  const hud = page.getByRole('status');
  await hud.getByText(payloads[0].status.message, { exact: true }).waitFor();
  for (const payload of payloads) {
    await page.evaluate((state) => window.replayMonitorStatus(state), payload);
    await hud.getByText(payload.locale === 'en' ? 'Transcription ready' : '轉錄完成', { exact: true }).waitFor();
    const reason = hud.getByText(payload.status.message, { exact: true });
    await reason.waitFor();
    assert.equal(await hud.getByText(payload.status.text, { exact: true }).count(), 0);
    assert.ok(await reason.evaluate((element) => {
      const bounds = element.getBoundingClientRect();
      return bounds.top >= 0 && bounds.bottom <= innerHeight && bounds.left >= 0 && bounds.right <= innerWidth
        && element.scrollHeight === element.clientHeight && element.scrollWidth === element.clientWidth;
    }), `HUD 文字超出視窗：${payload.code} ${payload.locale}`);
  }
  assert.deepEqual(external, []);
  assert.deepEqual(failures, []);
  console.log(`HUD mock IPC: ${payloads.length} cases, 350×90, exact text and no clipping`);
} finally {
  await browser.close();
}
