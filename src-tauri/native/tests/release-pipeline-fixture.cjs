// 執行方式：指定臨時編譯的 Murmur binary，以獨立官方 Electron 執行本檔。
const assert = require('node:assert/strict');
const { spawn } = require('node:child_process');
const { once } = require('node:events');
const { existsSync } = require('node:fs');
const { mkdtemp, writeFile, rm } = require('node:fs/promises');
const { tmpdir } = require('node:os');
const { isAbsolute, join } = require('node:path');
const { app, BrowserWindow, session } = require('electron');

const binary = process.env.MURMUR_FIXTURE_EXECUTABLE;
const scenario = process.env.MURMUR_FIXTURE_CASE || 'named';
const nativePaste = scenario === 'native-paste';
const allowGeneralPasteboard = process.argv.includes('--allow-general-pasteboard-write');
const preflightOnly = process.argv.includes('--preflight-only');
const onceRecord = process.env.MURMUR_FIXTURE_ONCE_RECORD;
const sample = nativePaste ? 'Murmur 貼上測試' : '合成回填🙂';
const editorId = nativePaste ? 'murmur-synthetic-native-paste-editor' : 'editor';
const title = nativePaste ? `MURMUR_SYNTHETIC_AX_FIXTURE_NATIVE_${process.pid}` : 'MURMUR_SYNTHETIC_AX_FIXTURE';
assert.ok(binary, 'Specify the isolated Murmur executable');
assert.ok(['named', 'unicode', 'focus', 'cancel', 'secure', 'unconfirmed', 'native-paste'].includes(scenario));
assert.ok(!(preflightOnly && allowGeneralPasteboard), 'Preflight must not authorize a clipboard write');
assert.equal(nativePaste, allowGeneralPasteboard || preflightOnly, 'Native paste needs explicit permission or a preflight-only run');
if (nativePaste) {
  assert.ok(onceRecord && isAbsolute(onceRecord), 'Set the same absolute one-shot record path used to build the fixture');
  assert.ok(!existsSync(onceRecord), 'The one-shot clipboard overwrite has already been claimed');
}
app.on('window-all-closed', () => {});

(async () => {
  const directory = await mkdtemp(join(tmpdir(), 'murmur-pipeline-case-'));
  app.setPath('userData', join(directory, 'profile'));
  await require('node:fs/promises').mkdir(join(directory, 'profile'), { recursive: true });
  app.commandLine.appendSwitch('disable-background-networking');
  app.commandLine.appendSwitch('disable-updater-scheduler');
  app.commandLine.appendSwitch('force-renderer-accessibility');
  await app.whenReady();
  app.setAccessibilitySupportEnabled(true);
  session.defaultSession.webRequest.onBeforeRequest({ urls: ['http://*/*', 'https://*/*'] }, (_details, callback) => callback({ cancel: true }));
  const window = new BrowserWindow({ width: 600, height: 380, title });
  await window.loadURL('about:blank');
  await window.webContents.executeJavaScript(`
    document.title = ${JSON.stringify(title)};
    document.body.innerHTML = '<form><div role="textbox" aria-multiline="true" aria-placeholder="SYNTHETIC_PLACEHOLDER" contenteditable="true"></div>' +
      '<span id="hint" aria-hidden="true">SYNTHETIC_GHOST · Tab</span><textarea id="other"></textarea><input type="password" id="secure"></form>';
    const editor = document.querySelector('[contenteditable]');
    editor.id = ${JSON.stringify(editorId)};
    window.events = {paste: 0, trustedPaste: 0, beforeinput: 0, input: 0, pasteEdits: 0, returns: 0, tabs: 0, submit: 0};
    document.addEventListener('paste', event => {
      events.paste++;
      if (event.isTrusted && event.target === editor) events.trustedPaste++;
    });
    for (const name of ['beforeinput', 'input']) document.addEventListener(name, event => {
      events[name]++;
      if (event.isTrusted && event.target === editor && event.inputType === 'insertFromPaste') events.pasteEdits++;
    });
    document.addEventListener('keydown', event => {
      if (event.key === 'Enter') events.returns++;
      if (event.key === 'Tab') events.tabs++;
    });
    document.querySelector('form').addEventListener('submit', event => { event.preventDefault(); events.submit++; });
    (${JSON.stringify(scenario)} === 'secure' ? document.getElementById('secure') : editor).focus();
    if (document.activeElement === editor) getSelection().collapse(editor, 0);
  `);
  window.webContents.debugger.attach('1.3');
  await window.webContents.debugger.sendCommand('Accessibility.getFullAXTree');
  app.focus({ steal: true });
  window.focus();
  window.webContents.focus();
  const child = spawn(binary, ['--autostart'], {
    env: { ...process.env, MURMUR_FIXTURE_DIRECTORY: directory, MURMUR_FIXTURE_PID: String(process.pid), MURMUR_FIXTURE_CASE: scenario,
      MURMUR_FIXTURE_ALLOW_GENERAL_PASTEBOARD: nativePaste ? 'isolated-native-paste' : '',
      MURMUR_FIXTURE_PREFLIGHT_ONLY: preflightOnly ? '1' : '0' },
    stdio: ['ignore', 'pipe', 'inherit'],
  });
  const closed = once(child, 'exit');
  let stdout = '';
  let change = Promise.resolve();
  let update = Promise.resolve();
  const lines = require('node:readline').createInterface({ input: child.stdout });
  lines.on('line', (line) => {
    stdout += line + '\n';
    if (line === 'fixture-released' && scenario === 'focus') {
      change = window.webContents.executeJavaScript('document.getElementById("other").focus()');
    }
    if (line === 'fixture-consumed-named-result' && scenario === 'named') {
      update = window.webContents.insertText(sample);
    }
  });
  try {
    await new Promise((resolve) => setTimeout(resolve, 500));
    app.focus({ steal: true });
    window.focus();
    window.webContents.focus();
    if (!nativePaste) {
      // 等 AppKit 與 Chromium 都確認前景，避免 AX 擷取碰到焦點切換中的短暫空值。
      const expectedId = scenario === 'secure' ? 'secure' : editorId;
      const until = Date.now() + 1600;
      let focused = false;
      do {
        await new Promise((resolve) => setTimeout(resolve, 120));
        focused = window.isFocused() && await window.webContents.executeJavaScript(
          `document.hasFocus() && document.activeElement?.id === ${JSON.stringify(expectedId)}`);
      } while (!focused && Date.now() < until);
      assert.ok(focused, 'Isolated Electron foreground and editor focus were not ready');
    }
    await writeFile(join(directory, 'go'), '');
    const [code] = await closed;
    await Promise.all([change, update]);
    const actual = await window.webContents.executeJavaScript(`(() => {
      const value = document.getElementById(${JSON.stringify(editorId)}).innerText;
      return { exact: value === ${JSON.stringify(sample)}, empty: value === '',
        hintPreserved: document.getElementById('hint').textContent === 'SYNTHETIC_GHOST · Tab',
        otherEmpty: document.getElementById('other').value === '',
        secureEmpty: document.getElementById('secure').value === '', ...window.events };
    })()`);
    console.log(stdout.trim());
    console.log(JSON.stringify({ scenario, ...actual }));
    assert.equal(code, 0);
    for (const key of ['hintPreserved', 'otherEmpty', 'secureEmpty']) assert.ok(actual[key]);
    for (const key of ['returns', 'tabs', 'submit']) assert.equal(actual[key], 0);
    if (preflightOnly) {
      assert.ok(actual.empty && actual.paste === 0 && actual.input === 0);
      assert.ok(stdout.includes('fixture-native-preflight-ready'));
      assert.doesNotMatch(stdout, /fixture-general-write-claimed|clipboard-staged|fixture-native-paste-down/);
      assert.ok(!existsSync(onceRecord), 'Preflight unexpectedly claimed clipboard permission');
      return;
    }
    if (['named', 'unicode', 'native-paste'].includes(scenario)) {
      assert.ok(actual.exact, 'Fixture DOM did not contain the exact synthetic result');
      assert.ok(stdout.includes('fixture-finished Some(Ok(())) clipboard=true'));
      if (nativePaste) {
        assert.equal((stdout.match(/fixture-general-write-claimed/g) || []).length, 1);
        assert.equal((stdout.match(/fixture-native-paste-down/g) || []).length, 1);
        assert.equal((stdout.match(/fixture-native-paste-up/g) || []).length, 1);
        assert.doesNotMatch(stdout, /fixture-consumed-named-result/);
        assert.equal(actual.paste, 1);
        assert.equal(actual.trustedPaste, 1);
        assert.equal(actual.pasteEdits, 2);
        assert.ok(stdout.includes('fixture-clipboard-sample-verified'));
      } else {
        assert.equal((stdout.match(/fixture-cmd-v-shaped/g) || []).length, 1);
        assert.equal(actual.paste, 0);
      }
      assert.equal(actual.beforeinput, 1);
      assert.equal(actual.input, 1);
    } else {
      assert.ok(actual.empty);
      assert.equal(actual.input, 0);
      if (['cancel', 'secure'].includes(scenario)) assert.doesNotMatch(stdout, /clipboard-staged|fixture-cmd-v-shaped/);
      if (scenario === 'focus') {
        assert.doesNotMatch(stdout, /fixture-cmd-v-shaped/);
        assert.match(stdout, /fixture-finished Some\(Err\(FillFocus\)\) clipboard=true/);
      }
      if (scenario === 'unconfirmed') assert.match(stdout, /fixture-finished Some\(Err\(FillUnchanged\)\) clipboard=true/);
    }
  } finally {
    if (child.exitCode === null) child.kill();
    window.destroy();
    await rm(directory, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 });
  }
})().then(() => app.exit(0), (error) => { console.error(error); app.exit(1); });
