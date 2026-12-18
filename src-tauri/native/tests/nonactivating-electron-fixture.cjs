// 以 open -n -j -g 啟動獨立 Electron，所有焦點操作只作用於隱藏頁面的 DOM。
const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const { isAbsolute, join } = require('node:path');
const { app, BrowserWindow, session } = require('electron');

const [directory, probe] = process.argv.slice(2);
assert.ok(isAbsolute(directory) && isAbsolute(probe));
assert.equal(process.versions.electron, '45.6.1');
app.setPath('userData', join(directory, 'profile'));
app.commandLine.appendSwitch('disable-background-networking');
app.commandLine.appendSwitch('force-renderer-accessibility');

app.whenReady().then(async () => {
  assert.equal(app.isActive(), false);
  app.setAccessibilitySupportEnabled(true);
  session.defaultSession.webRequest.onBeforeRequest({ urls: ['http://*/*', 'https://*/*'] }, (_details, callback) => callback({ cancel: true }));
  const window = new BrowserWindow({ show: false, focusable: false, webPreferences: { focusOnNavigation: false } });
  await window.loadURL('about:blank');
  const checkInactive = () => {
    assert.equal(app.isActive(), false);
    assert.equal(window.isFocused(), false);
    assert.equal(window.isVisible(), false);
  };
  checkInactive();
  const contents = window.webContents;
  await contents.executeJavaScript(`
    document.body.innerHTML = '<div id="editor" role="textbox" aria-multiline="true" aria-placeholder="SYNTHETIC_PLACEHOLDER" contenteditable></div>' +
      '<span id="hint" aria-hidden="true">SYNTHETIC_HINT · Tab</span>';
  `);
  contents.debugger.attach('1.3');
  const cdp = (method, params) => contents.debugger.sendCommand(method, params);
  const { root } = await cdp('DOM.getDocument');
  const { nodeId } = await cdp('DOM.querySelector', { nodeId: root.nodeId, selector: '#editor' });
  for (const domFocus of [false, true]) {
    const state = await contents.executeJavaScript(`(() => {
      const editor = document.getElementById('editor');
      if (${domFocus}) editor.focus({ preventScroll: true });
      return { focused: document.activeElement === editor, empty: editor.textContent === '',
        placeholder: editor.hasAttribute('aria-placeholder'), hint: document.getElementById('hint').textContent === 'SYNTHETIC_HINT · Tab' };
    })()`);
    assert.deepEqual(state, { focused: domFocus, empty: true, placeholder: true, hint: true });
    checkInactive();
    const { nodes } = await cdp('Accessibility.getPartialAXTree', { nodeId, fetchRelatives: false });
    const root = nodes[0];
    assert.equal(root.role.value, 'textbox');
    const properties = Object.fromEntries((root.properties || []).map(({ name, value }) => [name, value.value]));
    assert.ok(properties.editable);
    console.log(JSON.stringify({ domFocus, role: root.role.value, editable: Boolean(properties.editable),
      cdpFocused: properties.focused === true, ...state }));
    process.stdout.write(execFileSync(probe, [String(process.pid)], { encoding: 'utf8', timeout: 3000 }));
    checkInactive();
  }
  window.destroy();
  app.exit(0);
}).catch((error) => { console.error(error); app.exit(1); });
