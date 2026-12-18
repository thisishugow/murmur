// 以 open -n -j -g 啟動。只改動同一個隱藏 Electron 視窗的合成頁面。
const assert = require('node:assert/strict');
const { join, isAbsolute } = require('node:path');
const { setTimeout: delay } = require('node:timers/promises');
const { app, BrowserWindow, session } = require('electron');

const [directory] = process.argv.slice(2);
assert.ok(isAbsolute(directory));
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
  const contents = window.webContents;
  const run = (source) => contents.executeJavaScript(source);
  const assertInactive = () => assert.ok(!app.isActive() && !window.isFocused() && !window.isVisible());
  await run(`
    document.body.innerHTML = '<form><div id="editor" role="textbox" aria-multiline="true" contenteditable></div>' +
      '<span id="hint" aria-hidden="true" hidden>SYNTHETIC_GHOST · Tab</span></form>';
    window.fixtureEditor = document.getElementById('editor');
    window.originalEditor = fixtureEditor;
    window.events = { input: 0, paste: 0, enter: 0, tab: 0, submit: 0 };
    for (const type of ['input', 'paste']) fixtureEditor.addEventListener(type, () => events[type]++);
    document.addEventListener('keydown', (event) => {
      if (event.key === 'Enter') events.enter++;
      if (event.key === 'Tab') events.tab++;
    });
    document.querySelector('form').addEventListener('submit', (event) => { event.preventDefault(); events.submit++; });
    window.moveCaret = () => {
      fixtureEditor.focus({ preventScroll: true });
      const range = document.createRange();
      range.selectNodeContents(fixtureEditor);
      range.collapse(false);
      getSelection().removeAllRanges();
      getSelection().addRange(range);
    };
    fixtureEditor.innerHTML = '甲乙';
    moveCaret();
  `);
  assertInactive();
  contents.debugger.attach('1.3');
  const cdp = (method, parameters) => contents.debugger.sendCommand(method, parameters);
  const { root } = await cdp('DOM.getDocument');
  const { nodeId } = await cdp('DOM.querySelector', { nodeId: root.nodeId, selector: '#editor' });
  async function sample(stage) {
    assertInactive();
    const dom = await run(`(() => {
      const s = getSelection();
      const prefix = document.createRange();
      prefix.selectNodeContents(fixtureEditor);
      prefix.setEnd(s.anchorNode, s.anchorOffset);
      return { sameEditor: fixtureEditor === originalEditor, focused: document.activeElement === fixtureEditor,
        collapsed: s.isCollapsed, prefixLength: prefix.toString().length, rawLength: fixtureEditor.textContent.length,
        renderedLength: fixtureEditor.innerText.length, hasAttachment: !!fixtureEditor.querySelector('[contenteditable=false]'),
        hint: !document.getElementById('hint').hidden, ...events };
    })()`);
    const { nodes: [node] } = await cdp('Accessibility.getPartialAXTree', { nodeId, fetchRelatives: false });
    assert.equal(node.role.value, 'textbox');
    assert.ok(dom.sameEditor && dom.focused && dom.collapsed);
    for (const event of ['paste', 'enter', 'tab', 'submit']) assert.equal(dom[event], 0);
    const axLength = typeof node.value?.value === 'string' ? node.value.value.length : null;
    const axSelectionExposed = (node.properties || []).some(({ name }) => /selectedtext|selection(start|end)/i.test(name));
    console.log(JSON.stringify({ stage, axLength, axSelectionExposed, ...dom }));
    return dom.input;
  }
  for (let round = 1; round <= 3; round++) assert.equal(await sample(`fixed-${round}`), 0);
  let previous = 0;
  for (let round = 1; round <= 3; round++) {
    await contents.insertText(`補${round}`);
    assert.ok(await run(`fixtureEditor.textContent.endsWith('補${round}')`));
    assert.equal(await sample(`continuation-${round}`), ++previous);
  }
  await run(`fixtureEditor.replaceChildren(); moveCaret();`);
  assert.equal(await sample('empty'), previous);
  await run(`document.getElementById('hint').hidden = false; moveCaret();`);
  assert.equal(await sample('hint'), previous);
  await run(`fixtureEditor.innerHTML = '<div>甲</div><div>乙</div>'; moveCaret();`);
  assert.equal(await sample('multiline-no-attachment'), previous);
  await run(`fixtureEditor.insertAdjacentHTML('afterbegin', '<span contenteditable="false">Image #1</span>'); moveCaret();`);
  assert.equal(await sample('attachment-multiline-immediate'), previous);
  await delay(80);
  assert.equal(await sample('attachment-multiline-delayed'), previous);
  await contents.insertText('尾');
  assert.ok(await run(`fixtureEditor.textContent.endsWith('乙尾')`));
  assert.equal(await sample('attachment-multiline-continuation'), ++previous);
  assertInactive();
  window.destroy();
  app.exit(0);
}).catch((error) => { console.error(error); app.exit(1); });
