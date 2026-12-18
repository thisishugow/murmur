// 實際 Chromium DOM 與 AX tree 的獨立合成測試。macOS 跨程序 AX 寫入另外驗證。
import assert from 'node:assert/strict';
import { execFile, spawn } from 'node:child_process';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { once } from 'node:events';
import { promisify } from 'node:util';
import { fileURLToPath } from 'node:url';

const profile = await mkdtemp(join(tmpdir(), 'murmur-contenteditable-'));
const nativeProbe = process.argv[2] === '--native-probe' ? process.argv[3] : undefined;
const electron = process.env.MURMUR_FIXTURE_ELECTRON;
const chrome = (nativeProbe ? process.argv[4] : process.argv[2]) ?? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const chromeFlags = [
  ...(nativeProbe ? ['--app=about:blank'] : ['--headless=new', 'about:blank']),
  `--user-data-dir=${profile}`, '--remote-debugging-port=0',
  '--no-first-run', '--disable-background-networking', '--disable-component-update',
  '--disable-updater-scheduler', '--disable-crashpad-for-testing', '--disable-sync', '--force-renderer-accessibility',
];
const browser = spawn(electron || chrome, electron ? [fileURLToPath(new URL('./electron-fixture.cjs', import.meta.url))] : chromeFlags,
  { stdio: ['ignore', 'inherit', 'inherit'], env: { ...process.env, MURMUR_FIXTURE_PROFILE: profile } });
const closed = once(browser, 'exit');
const pending = new Map();
let requestId = 0;
let socket;

async function connect() {
  let address;
  for (let attempt = 0; attempt < 80; attempt++) {
    try {
      address = await readFile(join(profile, 'DevToolsActivePort'), 'utf8');
      break;
    } catch (error) {
      if (error.code !== 'ENOENT') throw error;
      if (browser.exitCode !== null) throw new Error(`Fixture exited: ${browser.exitCode}`);
      await new Promise((resolve) => setTimeout(resolve, 150));
    }
  }
    assert.ok(address, 'Isolated Chromium did not open its local debugger');
  const [port, path] = address.trim().split('\n');
  socket = new WebSocket(`ws://127.0.0.1:${port}${path}`);
  await new Promise((resolve, reject) => {
    socket.addEventListener('open', resolve, { once: true });
    socket.addEventListener('error', reject, { once: true });
  });
  socket.addEventListener('message', ({ data }) => {
    const response = JSON.parse(data);
    pending.get(response.id)?.(response);
  });
}

async function send(method, params = {}, sessionId) {
  const id = ++requestId;
  const message = await new Promise((resolve, reject) => {
    const timeout = setTimeout(() => {
      pending.delete(id);
      reject(new Error(`Chromium command timed out: ${method}`));
    }, 5_000);
    pending.set(id, (response) => {
      clearTimeout(timeout);
      pending.delete(id);
      resolve(response);
    });
    socket.send(JSON.stringify({ id, method, params, sessionId }));
  });
  assert.equal(message.error, undefined, JSON.stringify(message.error));
  return message.result;
}

try {
  await connect();
  const { targetInfos } = await send('Target.getTargets');
  const { targetId } = targetInfos.find((entry) => entry.type === 'page' && entry.url === 'about:blank')
    ?? await send('Target.createTarget', { url: 'about:blank' });
  const { sessionId } = await send('Target.attachToTarget', { targetId, flatten: true });
  const run = (method, params) => send(method, params, sessionId);
  const evaluate = async (expression) =>
    (await run('Runtime.evaluate', { expression, returnByValue: true })).result.value;

  await evaluate(`
    document.body.innerHTML = '<div id="plain" contenteditable="true">SYNTHETIC_A</div>'
      + '<div id="textbox" contenteditable="true" role="textbox" aria-multiline="true">SYNTHETIC_B</div>'
      + '<textarea id="textarea">SYNTHETIC_C</textarea><input id="password" type="password">';
    window.enterCount = 0;
    window.tabCount = 0;
    window.edits = [];
    for (const type of ['beforeinput', 'input']) {
      document.addEventListener(type, event => window.edits.push([event.target.id, type, event.inputType, event.isTrusted]));
    }
    document.addEventListener('keydown', event => {
      if (event.key === 'Enter') window.enterCount++;
      if (event.key === 'Tab') window.tabCount++;
    });
    true
  `);
  for (const [id, original] of [['plain', 'SYNTHETIC_A'], ['textbox', 'SYNTHETIC_B'], ['textarea', 'SYNTHETIC_C']]) {
    const fixture = JSON.stringify(id);
    await evaluate(`(() => {
      const field = document.getElementById(${fixture});
      field.focus();
      if (field.tagName === 'TEXTAREA') {
        field.setSelectionRange(field.value.length, field.value.length);
      } else {
        getSelection().collapse(field.firstChild, field.firstChild.length);
      }
      return true;
    })()`);
    const { nodes } = await run('Accessibility.getFullAXTree');
    const focused = nodes.find((node) =>
      node.properties?.some((property) => property.name === 'focused' && property.value.value === true)
      && ['generic', 'textbox'].includes(node.role.value));
    assert.ok(focused, `Missing focused AX editor: ${id}`);
    assert.ok(focused.properties.some((property) => property.name === 'editable'), id);
    await run('Input.insertText', { text: '測試🙂' });
    const observed = await evaluate(`(() => {
      const field = document.getElementById(${fixture});
      const text = field.value ?? field.textContent;
      const selection = getSelection();
      const prefix = document.createRange();
      prefix.selectNodeContents(field);
      if (field.contains(selection.anchorNode)) prefix.setEnd(selection.anchorNode, selection.anchorOffset);
      const caret = field.selectionStart ?? prefix.toString().length;
      return { text, caret, collapsed: field.selectionStart != null
        ? field.selectionStart === field.selectionEnd : selection.isCollapsed };
    })()`);
    assert.deepEqual(observed, { text: original + '測試🙂', caret: original.length + '測試🙂'.length, collapsed: true });
    assert.deepEqual(await evaluate(`window.edits.filter(([id]) => id === ${fixture})`), [
      [id, 'beforeinput', 'insertText', true], [id, 'input', 'insertText', true],
    ]);
    assert.equal(await evaluate('window.enterCount'), 0);
    console.log(`${id}: AX ${focused.role.value}, editable, inserted once, caret at end, trusted beforeinput/input, no Return`);
  }
  await evaluate(`(() => {
    const editor = document.createElement('div');
    editor.contentEditable = 'true';
    editor.id = 'ack-fixture';
    editor.textContent = 'SYNTHETIC_ACK';
    document.body.append(editor);
    editor.focus();
    getSelection().collapse(editor.firstChild, editor.firstChild.length);
    window.noOpEdits = 0;
    editor.addEventListener('beforeinput', event => {
      event.preventDefault();
      window.noOpEdits++;
    }, { once: true });
    return true;
  })()`);
  await run('Input.insertText', { text: '不得出現' });
  assert.equal(await evaluate('window.noOpEdits'), 1);
  assert.equal(await evaluate('document.getElementById("ack-fixture").textContent'), 'SYNTHETIC_ACK');

  await evaluate(`(() => {
    const editor = document.getElementById('ack-fixture');
    editor.addEventListener('beforeinput', event => {
      event.preventDefault();
      window.applyDeferred = () => editor.append(document.createTextNode(event.data));
    }, { once: true });
    return true;
  })()`);
  await run('Input.insertText', { text: '延遲確認🙂' });
  assert.equal(await evaluate('document.getElementById("ack-fixture").textContent'), 'SYNTHETIC_ACK');
  assert.equal(await evaluate('window.applyDeferred(); document.getElementById("ack-fixture").textContent'), 'SYNTHETIC_ACK延遲確認🙂');
  assert.equal(await evaluate('window.enterCount'), 0);
  console.log('Chromium acknowledged no-op and deferred input before the DOM changed');

  if (nativeProbe) {
    const exec = promisify(execFile);
    const initial = 'SYNTHETIC_TEST_A';
    const fields = {
      generic: `<div id="native" contenteditable="true">${initial}</div>`,
      textbox: `<div id="native" contenteditable="true" role="textbox" aria-multiline="true">${initial}</div>`,
      textarea: `<textarea id="native">${initial}</textarea>`,
    };
    const moveFocus = () => evaluate('document.getElementById("other").focus()');
    const moveCaret = () => evaluate('document.getElementById("native").setSelectionRange(0, 0)');
    const activateAppKit = () => exec('/usr/bin/open', ['-n', '-a', join(dirname(nativeProbe), 'Murmur Synthetic AX Fixture.app'),
      '--args', '--window', '--auto-close']);
    const cases = process.env.MURMUR_FIXTURE_AX_BASELINE === '1'
      ? [['textbox', 'ax-baseline', ''], ['textarea', 'ax-baseline', '']]
      : [
        ...Object.keys(fields).flatMap((field) => [[field, 'short', '測試🙂'], [field, 'multiline', '前🙂\n後é']]),
        ['textbox', 'placeholder', '測試🙂'], ['textbox', 'placeholder-literal', '測試🙂'], ['textbox', 'placeholder-noop', ''],
        ['textbox', 'placeholder-identical', ''],
        ['textbox', 'selection', '測試🙂'], ['textarea', 'selection', '測試🙂'],
        ['textbox', 'existing-newline', '測試🙂'], ['textarea', 'existing-newline', '測試🙂'],
        ['textarea', 'replace-multiline', '測試🙂'], ['textbox', 'existing-unverified', '測試🙂'],
        ['textarea', 'long', `${'x'.repeat(4094)}🙂`], ['textarea', 'too-long', ''],
        ['textarea', 'ax-byte-limit', `${'測'.repeat(3325)}x🙂`], ['textarea', 'ax-byte-overflow', ''],
        ['textarea', 'tab', ''], ['textbox', 'cancelled', ''],
        ['textarea', 'focus', '', moveFocus], ['textarea', 'caret', '', moveCaret],
        ['textarea', 'app-switch', '', activateAppKit],
      ];
    const only = process.env.MURMUR_FIXTURE_CASES?.split(',');
    const requested = only ? cases.filter(([, scenario]) => only.includes(scenario)) : cases;
    assert.ok(requested.length, 'Select at least one native fixture scenario');
    for (const [fieldType, scenario, inserted, change] of requested) {
      await evaluate(`(() => {
        document.title = 'MURMUR_SYNTHETIC_AX_FIXTURE';
        document.body.innerHTML = ${JSON.stringify(fields[fieldType] + '<textarea id="other">SYNTHETIC_OTHER</textarea>')};
        window.edits = [];
        const field = document.getElementById('native');
        const scenario = ${JSON.stringify(scenario)};
        if (scenario === 'existing-newline' || scenario === 'replace-multiline') {
          if (field.selectionStart != null) field.value += '\\nSECOND';
          else field.insertAdjacentHTML('beforeend', '<br>SECOND');
        }
        if (scenario === 'existing-unverified') field.insertAdjacentHTML('beforeend', '<div>SECOND</div>');
        if (scenario.startsWith('placeholder')) {
          field.textContent = scenario === 'placeholder-literal' ? 'SYNTHETIC_PLACEHOLDER' : '';
          field.setAttribute('aria-placeholder', 'SYNTHETIC_PLACEHOLDER');
          field.insertAdjacentHTML('afterend', '<span id="suggestion" aria-hidden="true">SYNTHETIC_GHOST · Tab</span>');
        }
        if (scenario === 'cancelled' || scenario === 'placeholder-noop' || scenario === 'placeholder-identical') {
          field.addEventListener('beforeinput', event => event.preventDefault(), { once: true });
        }
        field.focus();
        if (field.selectionStart != null) {
          if (scenario === 'selection') field.setSelectionRange(4, 9);
          else if (scenario === 'replace-multiline') field.setSelectionRange(14, 20);
          else field.setSelectionRange(field.value.length, field.value.length);
        } else if (scenario === 'selection') {
          getSelection().setBaseAndExtent(field.firstChild, 4, field.firstChild, 9);
        } else {
          const end = scenario === 'existing-unverified' ? field.lastChild.firstChild : field.lastChild ?? field;
          getSelection().collapse(end, scenario.startsWith('placeholder') ? 0 : end.length ?? 0);
        }
      })()`);
      await run('Page.bringToFront', {});
      if (electron) browser.kill('SIGUSR2');
      await run('Accessibility.getFullAXTree', {});
      await new Promise((resolve) => setTimeout(resolve, 250));
      let refusedCoordinate = false;
      try {
        const probe = exec(nativeProbe, ['--chromium', String(browser.pid), scenario]);
        if (change) {
          const captured = new Promise((resolve, reject) => {
            probe.child.stdout.on('data', (chunk) => { if (chunk.includes('Fixture captured')) resolve(); });
            probe.child.once('close', () => reject(new Error('Probe stopped before capturing the fixture')));
          });
          await Promise.all([probe, captured.then(change)]);
        }
        const { stdout } = await probe;
        console.log(stdout.trim());
      } catch (error) {
        console.log(`Chromium ${fieldType}/${scenario}: probe exit ${error.code}; ${error.stdout ?? ''}${error.stderr ?? error.message}`);
        if (error.code === 77) {
          process.exitCode = 77;
          break;
        }
        if (error.code === 78 && (scenario.startsWith('existing-') || scenario === 'replace-multiline')) {
          refusedCoordinate = true;
        } else process.exitCode = 1;
      }
      const actual = await evaluate(`(() => {
        const field = document.getElementById('native');
        const selection = getSelection();
        const prefix = document.createRange();
        prefix.selectNodeContents(field);
        if (field.contains(selection.anchorNode)) prefix.setEnd(selection.anchorNode, selection.anchorOffset);
        return { value: field.value ?? field.innerText, caret: field.selectionStart ?? prefix.toString().length,
          other: document.getElementById('other').value, edits: window.edits,
          suggestion: document.getElementById('suggestion')?.textContent,
          focused: document.activeElement === field, enterCount: window.enterCount, tabCount: window.tabCount };
      })()`);
      const counts = Object.fromEntries(['beforeinput', 'input'].map((type) =>
        [type, actual.edits.filter(([id, event]) => id === 'native' && event === type).length]));
      const existing = `${initial}\nSECOND`;
      const expected = refusedCoordinate ? existing : scenario === 'selection' ? initial.slice(0, 4) + inserted + initial.slice(9)
        : scenario === 'replace-multiline' ? existing.slice(0, 14) + inserted + existing.slice(20)
        : scenario.startsWith('existing-') ? existing + inserted : scenario === 'placeholder-literal' ? inserted + 'SYNTHETIC_PLACEHOLDER'
        : scenario.startsWith('placeholder') ? inserted : initial + inserted;
      const exact = actual.value === expected;
      console.log(`Chromium ${fieldType}/${scenario}: ${JSON.stringify({ ...counts, exact,
        valueLength: actual.value.length, caret: actual.caret, focused: actual.focused, enter: actual.enterCount, tab: actual.tabCount })}`);
      assert.ok(exact, `${fieldType}/${scenario} must preserve the exact expected value`);
      assert.equal(actual.other, 'SYNTHETIC_OTHER');
      assert.ok(actual.edits.every(([id, , , trusted]) => id === 'native' && trusted));
      assert.equal(actual.enterCount, 0);
      assert.equal(actual.tabCount, 0);
      assert.deepEqual(counts, inserted && !refusedCoordinate ? { beforeinput: 1, input: scenario === 'multiline' ? 3 : 1 }
        : { beforeinput: scenario === 'cancelled' || scenario === 'placeholder-noop' ? 1 : 0, input: 0 });
      if (scenario === 'focus') assert.equal(actual.focused, false);
      if (scenario === 'caret') assert.equal(actual.caret, 0);
      if (scenario.startsWith('placeholder')) assert.equal(actual.suggestion, 'SYNTHETIC_GHOST · Tab');
      const start = scenario.startsWith('placeholder') ? 0
        : { selection: 4, 'replace-multiline': 14, 'existing-newline': existing.length, 'existing-unverified': existing.length }[scenario] ?? initial.length;
      if (inserted && !refusedCoordinate) {
        const prefix = expected.slice(0, start + inserted.length);
        assert.equal(actual.caret, (fieldType === 'textarea' ? prefix : prefix.replaceAll('\n', '')).length);
      }
    }
  }
} finally {
  socket?.close();
  if (browser.exitCode === null && browser.signalCode === null) browser.kill();
  await closed;
  await rm(profile, { force: true, recursive: true, maxRetries: 12, retryDelay: 150 });
}
