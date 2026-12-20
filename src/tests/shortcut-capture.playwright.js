// 請從此檔所在目錄執行 playwright-cli run-code --filename=shortcut-capture.playwright.js，頁面先開至 Vite 預覽。
async (page) => {
  const url = page.url();
  const assert = (condition, message) => { if (!condition) throw new Error(message); };
  const failures = [];
  const externalCalls = [];
  page.on('pageerror', (error) => failures.push(error.message));
  await page.route('**/api.openai.com/**', (route) => {
    externalCalls.push(route.request().url());
    return route.abort();
  });

  await page.setViewportSize({ width: 920, height: 760 });
  await page.reload();
  await page.locator('.preview-banner').waitFor();
  await page.locator('.nav-button').nth(1).click();
  const version = page.locator('.brand-version');
  assert(await page.locator('#shortcut').isDisabled(), '一般瀏覽器預覽不得啟用快捷鍵錄製');
  await page.selectOption('#language', 'zh-TW');
  await page.getByRole('heading', { name: '設定', exact: true }).waitFor();
  assert(await version.locator('[aria-hidden="true"]').textContent() === '預覽', '繁中預覽只能顯示預覽標記');
  await page.screenshot({ path: 'settings-preview-zh-TW.png' });
  await page.selectOption('#language', 'en');
  await page.getByRole('heading', { name: 'Settings', exact: true }).waitFor();
  assert(await version.locator('[aria-hidden="true"]').textContent() === 'Preview', '英文預覽只能顯示預覽標記');
  await page.screenshot({ path: 'settings-preview-en.png' });
  await page.setViewportSize({ width: 360, height: 680 });
  assert(await page.evaluate(() => document.documentElement.scrollWidth === innerWidth), '英文窄視窗應無水平溢出');
  await page.setViewportSize({ width: 920, height: 760 });

  const catalog = await page.evaluate(async () => {
    const { translations } = await import('/src/i18n.ts');
    const paths = (value, prefix = '') => Object.entries(value).flatMap(([key, entry]) =>
      typeof entry === 'string' ? (entry.trim() ? [prefix + key] : []) : paths(entry, `${prefix}${key}.`));
    return { chinese: paths(translations['zh-TW']).sort(), english: paths(translations.en).sort() };
  });
  assert(JSON.stringify(catalog.chinese) === JSON.stringify(catalog.english), '雙語字典應有相同且非空白的 key');

  await page.addInitScript(() => {
    const settings = { language: 'system', shortcut: 'Ctrl+Alt+Space', mode: 'raw', activation: 'hold',
      microphone: '', model: 'whisper-1', dictionary: [], history_enabled: false, autostart: false, mute_while_recording: true, hud_position: 'bottom_center' };
    const snapshot = { settings, locale: 'zh-TW', has_key: true, permissions: { microphone: 2, accessibility: false },
      history: [], usage: { requests: 1234, seconds: 62, characters: 3456 },
      status: { phase: 'idle', message: '', text: '', app: '', seconds: 0, can_retry: false } };
    const callbacks = new Map();
    const listeners = new Map();
    let id = 0;
    const emit = (event, payload) => {
      for (const [listener, entry] of listeners) {
        if (entry.event === event) callbacks.get(entry.handler)?.({ event, id: listener, payload: structuredClone(payload) });
      }
    };
    const bridge = {
      snapshot, calls: [], failSave: false, failBegin: false,
      capture(phase, shortcut = '', message = '') { emit('murmur-shortcut-capture', { phase, shortcut, message }); },
      update() { emit('murmur-state', snapshot); },
    };
    window.murmurMock = bridge;
    window.isTauri = true;
    window.__TAURI_EVENT_PLUGIN_INTERNALS__ = { unregisterListener: (_event, id) => listeners.delete(id) };
    window.__TAURI_INTERNALS__ = {
      transformCallback(handler) { callbacks.set(++id, handler); return id; },
      async invoke(command, args = {}) {
        bridge.calls.push({ command, args: structuredClone(args) });
        switch (command) {
          case 'plugin:event|listen': listeners.set(++id, args); return id;
          case 'plugin:event|unlisten': return;
          case 'plugin:app|version':
            if (new URLSearchParams(location.search).has('mockVersionFailure')) throw new Error('無法讀取模擬版本。');
            return '9.8.7';
          case 'get_snapshot': {
            const value = structuredClone(snapshot);
            if (!bridge.holdSnapshot) return value;
            bridge.holdSnapshot = false;
            return new Promise((resolve) => { bridge.releaseSnapshot = () => resolve(value); });
          }
          case 'list_microphones': return [];
          case 'begin_shortcut_capture':
            if (bridge.failBegin) throw new Error('無法啟動測試錄製。');
            if (bridge.deferBegin) await new Promise((resolve) => { bridge.releaseBegin = resolve; });
            bridge.capture('listening');
            return;
          case 'cancel_shortcut_capture':
            bridge.capture('cancelled');
            return;
          case 'save_settings':
            if (bridge.failSave) throw new Error(snapshot.locale === 'en' ? 'Shortcut unavailable.' : '此快捷鍵已被占用。');
            snapshot.settings = args.settings;
            snapshot.locale = args.settings.language === 'system' ? 'zh-TW' : args.settings.language;
            bridge.update();
            return structuredClone(snapshot);
          default: throw new Error(`測試未預期的命令 ${command}`);
        }
      },
    };
    document.addEventListener('DOMContentLoaded', () => {
      const banner = document.createElement('aside');
      banner.className = 'mock-banner';
      banner.textContent = 'UI TEST · 模擬 Tauri / Mock IPC';
      banner.style.cssText = 'position:fixed;z-index:999;right:12px;bottom:9px;padding:5px 9px;background:#1d1c1a;color:#fff;border-radius:5px;font:12px sans-serif;pointer-events:none';
      document.body.append(banner);
    });
  });
  await page.goto(url);
  await page.getByRole('button', { name: '設定', exact: true }).click();
  const recorder = page.locator('#shortcut');
  const save = () => page.getByRole('button', { name: /^(儲存設定|Save settings)$/ });
  const capture = (phase, shortcut, message) => page.evaluate(({ phase, shortcut, message }) => window.murmurMock.capture(phase, shortcut, message), { phase, shortcut, message });
  const count = (name) => page.evaluate((command) => window.murmurMock.calls.filter((call) => call.command === command).length, name);
  const expectKeys = (keys) => recorder.getByText(keys, { exact: true }).waitFor();
  await version.getByText('v9.8.7', { exact: true }).waitFor();
  assert(await count('plugin:app|version') === 1, '版本應由 Tauri app API 取得');
  assert((await version.locator('.visually-hidden').textContent()).trim() === '應用程式版本 9.8.7', '繁中版本標籤應包含真實回傳值');
  await page.screenshot({ path: 'sidebar-version-mock-zh-TW.png' });

  const expectPermissions = (label) => page.waitForFunction((text) => {
    const tags = [...document.querySelectorAll('[aria-labelledby="permissions-heading"] .status-tag')];
    return tags.length === 2 && tags.every((tag) => tag.textContent.trim() === text);
  }, label);
  const setPermissions = (granted, emit = false) => page.evaluate(({ granted, emit }) => {
    const bridge = window.murmurMock;
    bridge.snapshot.permissions = { microphone: granted ? 3 : 2, accessibility: granted };
    if (emit) bridge.update();
  }, { granted, emit });
  const recheck = page.getByRole('button', { name: '重新檢查', exact: true });
  async function holdCheck() {
    await page.evaluate(() => {
      window.murmurMock.holdSnapshot = true;
      window.murmurMock.releaseSnapshot = null;
    });
    await recheck.click();
    await page.waitForFunction(() => !!window.murmurMock.releaseSnapshot);
  }
  const releaseCheck = () => page.evaluate(() => {
    window.murmurMock.releaseSnapshot();
    return new Promise((resolve) => requestAnimationFrame(resolve));
  });

  await expectPermissions('未允許');
  await setPermissions(true);
  await recheck.click();
  await expectPermissions('已允許');

  await holdCheck();
  await setPermissions(false, true);
  await expectPermissions('未允許');
  await releaseCheck();
  assert(!(await page.locator('.status-tag').allTextContents()).some((text) => text.trim() === '已允許'), '延遲查詢不得覆寫即時拒絕狀態');

  await holdCheck();
  await setPermissions(true);
  await page.evaluate(() => window.dispatchEvent(new Event('focus')));
  await expectPermissions('已允許');
  await releaseCheck();
  assert(!(await page.locator('.status-tag').allTextContents()).some((text) => text.trim() === '未允許'), '延遲查詢不得覆寫視窗取得焦點後的結果');

  await setPermissions(false);
  const beforeHidden = await count('get_snapshot');
  await page.evaluate(() => {
    Object.defineProperty(document, 'visibilityState', { value: 'hidden', configurable: true });
    document.dispatchEvent(new Event('visibilitychange'));
  });
  assert(await count('get_snapshot') === beforeHidden, '隱藏視窗時毋須更新權限');
  await page.evaluate(() => {
    delete document.visibilityState;
    document.dispatchEvent(new Event('visibilitychange'));
  });
  await expectPermissions('未允許');

  await expectKeys('⌃⌥Space');
  await recorder.focus();
  await page.keyboard.press('Enter');
  await recorder.getByText('等待按鍵…').waitFor();
  await capture('listening', 'Ctrl+Alt');
  await expectKeys('⌃⌥');
  assert(await save().isDisabled(), '錄製中應鎖定儲存');
  assert(await page.locator('#language').isDisabled(), '錄製中應鎖定語言切換');
  assert(await page.getByRole('button', { name: '聽寫', exact: true }).isDisabled(), '錄製中應鎖定導覽');
  assert(await page.getByRole('button', { name: '隱藏視窗' }).isDisabled(), '錄製中應鎖定隱藏視窗');
  const blocked = await recorder.evaluate((button) => !button.dispatchEvent(new KeyboardEvent('keydown', {
    key: 's', metaKey: true, bubbles: true, cancelable: true,
  })));
  assert(blocked, '錄製中應阻擋 DOM 快捷鍵預設行為');
  await page.screenshot({ path: 'shortcut-capture-mock-zh-TW.png' });
  await capture('candidate', 'Ctrl+Alt+KeyK');
  await expectKeys('⌃⌥K');
  assert(await count('save_settings') === 0, '候選值不得自動儲存');

  await recorder.click();
  await page.keyboard.press('Escape');
  await expectKeys('⌃⌥K');
  assert(await count('cancel_shortcut_capture') === 1, 'Esc 應取消錄製');
  await recorder.click();
  await page.locator('main').focus();
  await expectKeys('⌃⌥K');
  assert(await count('cancel_shortcut_capture') === 2, '控制項失焦應取消錄製');
  await recorder.click();
  await page.evaluate(() => window.dispatchEvent(new Event('blur')));
  await expectKeys('⌃⌥K');
  assert(await count('cancel_shortcut_capture') === 3, '視窗失焦應取消錄製');
  await recorder.click();
  await capture('cancelled');
  await capture('candidate', 'Super+KeyW');
  await expectKeys('⌃⌥K');
  await capture('error', '', '原快捷鍵恢復失敗。');
  await page.getByRole('alert').filter({ hasText: '原快捷鍵恢復失敗。' }).waitFor();
  await recorder.click();
  await capture('error', '', '無法恢復快捷鍵。');
  await page.getByRole('alert').filter({ hasText: '無法恢復快捷鍵。' }).waitFor();
  await expectKeys('⌃⌥K');
  await page.evaluate(() => { window.murmurMock.failBegin = true; });
  await recorder.click();
  await page.getByRole('alert').filter({ hasText: '無法啟動測試錄製。' }).waitFor();
  await page.evaluate(() => { window.murmurMock.failBegin = false; });

  await page.evaluate(() => { window.murmurMock.deferBegin = true; });
  await recorder.click();
  await page.waitForFunction(() => !!window.murmurMock.releaseBegin);
  await page.evaluate(() => window.dispatchEvent(new Event('blur')));
  assert(await count('cancel_shortcut_capture') === 3, '啟動進行中失焦應在啟動完成後取消');
  await capture('candidate', 'Super+KeyW');
  await page.evaluate(() => {
    window.murmurMock.deferBegin = false;
    window.murmurMock.releaseBegin();
  });
  await expectKeys('⌃⌥K');
  assert(await count('cancel_shortcut_capture') === 4, '啟動完成後應取消並忽略遲到的候選');

  await page.selectOption('#activation', 'toggle');
  await page.selectOption('#language', 'en');
  await page.getByRole('heading', { name: 'Settings', exact: true }).waitFor();
  assert(await page.locator('html').getAttribute('lang') === 'en', '語言切換應更新文件語言');
  assert((await version.locator('.visually-hidden').textContent()).trim() === 'App version 9.8.7', '英文版本無障礙標籤應同步更新');
  await page.screenshot({ path: 'sidebar-version-mock-en.png' });
  const afterLanguage = await page.evaluate(() => window.murmurMock.snapshot.settings);
  assert(afterLanguage.language === 'en' && afterLanguage.shortcut === 'Ctrl+Alt+Space' && afterLanguage.activation === 'hold', '語言應獨立儲存，不能提交其他草稿');
  assert(await page.locator('#activation').inputValue() === 'toggle', '語言切換後應保留既有設定草稿');
  await expectKeys('⌃⌥K');

  await recorder.click();
  await capture('listening', 'Ctrl+Alt', 'Press at least one modifier and another key, then release all keys. Press Esc to cancel.');
  await expectKeys('⌃⌥');
  await page.screenshot({ path: 'shortcut-capture-mock-en.png' });
  await capture('candidate', 'Ctrl+Alt+KeyK');
  await expectKeys('⌃⌥K');
  await page.evaluate(() => { window.murmurMock.failSave = true; });
  await save().click();
  await page.getByRole('alert').filter({ hasText: 'Shortcut unavailable.' }).waitFor();
  await expectKeys('⌃⌥K');
  assert(await page.evaluate(() => window.murmurMock.snapshot.settings.shortcut === 'Ctrl+Alt+Space'), '儲存失敗應保留舊設定與新草稿');
  await page.evaluate(() => { window.murmurMock.failSave = false; });
  await save().click();
  await page.getByRole('status').filter({ hasText: 'Settings saved.' }).waitFor();
  assert(await page.evaluate(() => window.murmurMock.snapshot.settings.shortcut === 'Ctrl+Alt+KeyK'), '儲存成功應提交完整 canonical 快捷鍵');
  assert(await save().isDisabled(), '草稿儲存後不應仍可提交');

  await page.getByRole('button', { name: 'History & Usage', exact: true }).click();
  await page.getByText('1,234', { exact: true }).waitFor();
  await page.getByText('1 min 2 sec', { exact: true }).waitFor();
  await page.getByRole('button', { name: 'Settings', exact: true }).click();
  await page.selectOption('#language', 'system');
  await page.getByRole('heading', { name: '設定', exact: true }).waitFor();
  assert(await page.evaluate(() => window.murmurMock.snapshot.settings.language === 'system'), '跟隨系統應使用後端解析並持久化');
  await page.evaluate(() => { window.murmurMock.snapshot.locale = 'en'; window.murmurMock.update(); });
  await page.getByRole('heading', { name: 'Settings', exact: true }).waitFor();

  await page.goto(`${url}?mockVersionFailure`);
  await page.waitForFunction(() => window.murmurMock.calls.some((call) => call.command === 'plugin:app|version'));
  await page.getByRole('button', { name: '設定', exact: true }).click();
  assert(await version.locator('[aria-hidden="true"]').textContent() === '—', '版本讀取失敗不得顯示固定版本');
  assert((await version.locator('.visually-hidden').textContent()).trim() === '無法取得應用程式版本', '版本失敗應可被輔助技術理解');

  await page.setViewportSize({ width: 350, height: 90 });
  await page.goto(`${url}?hud`);
  await page.locator('.hud-pill').waitFor();
  const transcript = '原文 stays intact.';
  const updateHud = (locale, phase, message) => page.evaluate(({ locale, phase, message, transcript }) => {
    const { snapshot, update } = window.murmurMock;
    snapshot.locale = locale;
    Object.assign(snapshot.status, { phase, message, text: transcript, app: 'TextEdit' });
    update();
  }, { locale, phase, message, transcript });
  const hud = page.getByRole('status');
  const readyCases = [
    { message: 'Inserted the text. It has not been submitted.', screenshot: 'inserted' },
    { message: 'Retry complete. Copy the result on the Dictation page.', screenshot: 'manual' },
    { message: 'The focused app or field changed. Copy the result on the Dictation page.' },
    { message: 'Could not watch the field for changes. Copy the result on the Dictation page.' },
    { message: 'The field does not expose a writable text selection. Copy the result on the Dictation page.' },
    { message: 'The target app did not confirm the text write. Check the field before pasting. Copy the result on the Dictation page.', screenshot: 'unconfirmed' },
    { message: 'The target app did not confirm the text write. Check the field before pasting. Copy the result on the Dictation page. The settings file is damaged. Save Settings again to replace it.' },
    { locale: 'zh-TW', message: '目標 App 未確認文字寫入。手動貼上前請先查看欄位。 請在聽寫頁複製結果。', screenshot: 'unconfirmed' },
  ];
  for (const { message, locale = 'en' } of readyCases) {
    await updateHud(locale, 'ready', message);
    await hud.getByText(locale === 'en' ? 'Transcription ready' : '轉錄完成', { exact: true }).waitFor();
    const reason = hud.getByText(message, { exact: true });
    await reason.waitFor();
    const fits = await reason.evaluate((element) => {
      const bounds = element.getBoundingClientRect();
      return bounds.top >= 0 && bounds.bottom <= innerHeight && element.scrollHeight === element.clientHeight;
    });
    assert(fits, `HUD 原因文字必須在 350 × 90 視窗完整顯示：${message}`);
    assert(await hud.getByText(transcript, { exact: true }).count() === 0, '完成時應顯示原因，避免轉錄預覽蓋過回填狀態');
  }
  await updateHud('en', 'error', 'Accessibility access is unavailable.');
  await hud.getByText('Accessibility access is unavailable.', { exact: true }).waitFor();
  assert(await hud.getByText(transcript, { exact: true }).count() === 0, '錯誤原因不應被轉錄文字取代');
  for (const phase of ['transcribing', 'rewriting']) {
    await updateHud('en', phase, 'Processing');
    await hud.getByText(transcript, { exact: true }).waitFor();
  }
  assert(await page.getByRole('button').count() === 0, 'HUD 不應含互動按鈕');

  // 截圖加上模擬標識的頁尾，HUD 本身維持原生尺寸。
  await page.setViewportSize({ width: 350, height: 117 });
  await page.addStyleTag({ content: '.hud-shell { height: 90px; } .mock-banner { bottom: 2px !important; }' });
  for (const { message, locale = 'en', screenshot } of readyCases) {
    if (!screenshot) continue;
    await updateHud(locale, 'ready', message);
    await hud.getByText(message, { exact: true }).waitFor();
    // 等待瀏覽器重繪，避免調整視窗尺寸後的第一張截圖仍使用舊畫面。
    await page.evaluate(() => new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve))));
    await page.screenshot({ path: `hud-${screenshot}-mock-${locale}.png`, omitBackground: true });
  }
  assert(!externalCalls.length, '測試不應存取 OpenAI');
  assert(!failures.length, failures.join('；'));
  return `版本、權限刷新、快捷鍵、雙語及 HUD 模擬驗收通過，兩語系各有 ${catalog.english.length} 個翻譯 key。`;
}
