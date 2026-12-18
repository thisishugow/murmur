// 實機測試：在自己建立的 Electron 視窗中，以正式 macos.m（paste-probe）連續模擬聽寫。
// 用法：electron electron-paste-harness.cjs <probe> <result.jsonl> <rounds-per-scenario> [forced]
// 前景測試會搶焦點，只在使用者閒置時執行；每輪前檢查閒置時間，使用者回來就中止。
// 判定以 DOM 為準：paste 事件次數與欄位實際文字，不以 AX 讀回為裁判。
const { app, BrowserWindow } = require('electron');
const { spawn, execFileSync } = require('node:child_process');
const { appendFileSync, writeFileSync } = require('node:fs');
const readline = require('node:readline');

const [probePath, resultPath, roundsArg, mode] = process.argv.slice(2);
const rounds = Number(roundsArg || 5);
if (mode === 'forced') app.commandLine.appendSwitch('force-renderer-accessibility');
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const hex = (text) => Buffer.from(text, 'utf8').toString('hex');

// 使用者操作中就等待；等不到閒置就放棄，不搶焦點。閒置門檻預設 60 秒，可用 MURMUR_IDLE_SECONDS 調整。
const IDLE_MIN = Number(process.env.MURMUR_IDLE_SECONDS || 60);
async function waitIdle(maxSeconds = 900) {
  for (let waited = 0; waited < maxSeconds; waited++) {
    if (idleSeconds() >= IDLE_MIN) return true;
    await sleep(1000);
  }
  return false;
}

function idleSeconds() {
  const out = execFileSync('/usr/sbin/ioreg', ['-c', 'IOHIDSystem'], { encoding: 'utf8' });
  const match = out.match(/"HIDIdleTime" = (\d+)/);
  return match ? Number(match[1]) / 1e9 : 0;
}

const PAGE = `<!doctype html><meta charset=utf-8><title>MURMUR_PASTE_HARNESS</title>
<style>body{font:16px sans-serif;margin:20px}#ed,#ed2{border:1px solid #888;min-height:60px;padding:8px;margin:8px 0}
#ed:empty::before{content:attr(aria-placeholder);color:#999}.chip{background:#cde;padding:2px 6px;border-radius:4px}
textarea{width:100%;height:60px}</style>
<div id=ed contenteditable=true role=textbox aria-multiline=true aria-placeholder="輸入訊息…"></div>
<div id=ed2 contenteditable=true role=textbox aria-multiline=true></div>
<textarea id=ta></textarea><input id=pw type=password>
<script>
window.pasteCount = 0;
document.addEventListener('paste', () => { window.pasteCount++; }, true);
window.place = (id, html, caret) => {
  const el = document.getElementById(id);
  if (el.tagName === 'TEXTAREA') el.value = html; else el.innerHTML = html;
  el.focus();
  const range = document.createRange();
  if (el.tagName === 'TEXTAREA') { const n = caret === 'start' ? 0 : caret === 'mid' ? 3 : el.value.length; el.setSelectionRange(n, n); }
  else {
    range.selectNodeContents(el);
    if (caret === 'mid' && el.firstChild && el.firstChild.nodeType === 3) range.setStart(el.firstChild, 3), range.collapse(true);
    else range.collapse(caret === 'start');
    const sel = getSelection(); sel.removeAllRanges(); sel.addRange(range);
  }
  window.pasteCount = 0;
};
window.fieldText = (id) => { const el = document.getElementById(id); return el.tagName === 'TEXTAREA' ? el.value : el.innerText; };
</script>`;

let probe, probeLines, win;
const pending = [];
function send(line) { probe.stdin.write(line + '\n'); }
function next() {
  return new Promise((resolve) => pending.push(resolve));
}
async function ask(line) {
  send(line);
  return next();
}

const SCENARIOS = {
  empty: { id: 'ed', html: '', caret: 'end' },
  multiline: { id: 'ed', html: '<div>第一行</div><div>第二行</div><div>第三行</div>', caret: 'end' },
  trailing: { id: 'ed', html: '<div>abc</div><div><br></div>', caret: 'end' },
  existing: { id: 'ed', html: '已有的文字內容', caret: 'mid' },
  attachment: { id: 'ed', html: '已有<span contenteditable="false" class="chip">📎 report.pdf</span> 後文', caret: 'end' },
  textarea: { id: 'ta', html: '既有文字\n第二行', caret: 'end' },
};
const TEXTS = ['你好，這是測試。', '第一句。\n第二句。', 'Hello, this is a dictation test.'];

async function focusWindow() {
  app.focus({ steal: true });
  win.show();
  win.focus();
  win.webContents.focus();
  for (let i = 0; i < 20; i++) {
    const front = (await ask('front')).split(' ');
    if (Number(front[1]) === process.pid) return true;
    await sleep(100);
  }
  return false;
}

async function round(name, index, perturb) {
  const spec = SCENARIOS[name] ?? SCENARIOS.empty;
  const text = TEXTS[index % TEXTS.length];
  const record = { scenario: perturb ? `${name}+${perturb}` : name, index, text };
  if (!(await waitIdle())) { record.aborted = 'user active'; return record; }
  if (!(await focusWindow())) { record.aborted = 'cannot foreground'; return record; }
  await win.webContents.executeJavaScript(`place(${JSON.stringify(spec.id)}, ${JSON.stringify(spec.html)}, ${JSON.stringify(spec.caret)})`);
  await sleep(500);
  record.capture = Number((await ask('capture 0')).split(' ')[1]);
  if (record.capture !== 0 && !process.env.BASE_PROBE) record.dump = await ask('dump');
  await sleep(1500 + Math.floor(Math.random() * 1000)); // 模擬錄音與轉錄時間
  if (perturb === 'typing') {
    await win.webContents.executeJavaScript(`document.execCommand('insertText', false, '使用者另外打的字')`);
  } else if (perturb === 'blurfocus') {
    win.blur(); await sleep(150); await focusWindow(); await win.webContents.executeJavaScript(`document.getElementById(${JSON.stringify(spec.id)}).focus()`); await sleep(250);
  } else if (perturb === 'rerender') {
    await win.webContents.executeJavaScript(`(()=>{const el=document.getElementById('ed');const c=el.cloneNode(true);el.replaceWith(c);c.focus();const r=document.createRange();r.selectNodeContents(c);r.collapse(false);getSelection().removeAllRanges();getSelection().addRange(r);})()`);
    await sleep(250);
  } else if (perturb === 'otherfield') {
    await win.webContents.executeJavaScript(`place('ed2','別的欄位','end')`);
    await sleep(250);
  } else if (perturb === 'otherapp') {
    execFileSync('/usr/bin/open', ['-a', 'Finder']);
    await sleep(700);
  } else if (perturb === 'clipboard') {
    await ask('copy');
  }
  if (!process.env.BASE_PROBE) record.focusSame = await ask('focus');
  const before = await win.webContents.executeJavaScript(`window.pasteCount`);
  record.insert = Number((await ask(`insert ${hex(text)}`)).split(' ')[1]);
  await sleep(300);
  record.pasteCount = await win.webContents.executeJavaScript(`window.pasteCount`) - before;
  record.fieldText = await win.webContents.executeJavaScript(`fieldText(${JSON.stringify(perturb === 'otherfield' ? 'ed2' : spec.id)})`);
  const probeParts = text.split('\n');
  record.landed = probeParts.every((part) => record.fieldText.includes(part));
  return record;
}

app.whenReady().then(async () => {
  writeFileSync(resultPath, '');
  win = new BrowserWindow({ width: 640, height: 420, show: false, webPreferences: { backgroundThrottling: false } });
  await win.loadURL('data:text/html;charset=utf-8,' + encodeURIComponent(PAGE));
  probe = spawn(probePath, [], { stdio: ['pipe', 'pipe', 'inherit'] });
  const lines = readline.createInterface({ input: probe.stdout });
  let ready;
  const readyPromise = new Promise((resolve) => (ready = resolve));
  lines.on('line', (line) => {
    if (line === 'ready') ready();
    else if (pending.length) pending.shift()(line);
  });
  await readyPromise;
  const originalFront = (await ask('front')).split(' ');
  if (Number(originalFront[1]) === process.pid) originalFront.length = 0;
  // 視窗先穩定在前景，之後的第一次 AX 查詢才是真正的冷啟動查詢。
  if (!(await waitIdle()) || !(await focusWindow())) throw new Error('cannot start');
  await win.webContents.executeJavaScript(`place('ed', '', 'end')`);
  await sleep(2500);
  const plan = [
    ...Object.keys(SCENARIOS).flatMap((name) => Array.from({ length: rounds }, (_, i) => [name, i, null])),
    ...['typing', 'blurfocus', 'rerender', 'otherfield', 'otherapp', 'clipboard'].flatMap((p) => Array.from({ length: Math.max(2, rounds - 2) }, (_, i) => ['existing', i, p])),
  ];
  for (const [name, index, perturb] of plan) {
    const record = await round(name, index, perturb);
    appendFileSync(resultPath, JSON.stringify(record) + '\n');
    if (record.aborted) break;
  }
  // 密碼欄位：擷取應回報安全欄位，之後不得貼上。
  if ((await waitIdle()) && (await focusWindow())) {
    for (let i = 0; i < 3; i++) {
      await win.webContents.executeJavaScript(`document.getElementById('pw').focus(); window.pasteCount = 0;`);
      await sleep(250);
      const capture = Number((await ask('capture 0')).split(' ')[1]);
      const insert = Number((await ask(`insert ${hex('密碼欄位不應收到')}`)).split(' ')[1]);
      await sleep(300);
      const pasteCount = await win.webContents.executeJavaScript(`window.pasteCount`);
      appendFileSync(resultPath, JSON.stringify({ scenario: 'password', index: i, capture, insert, pasteCount }) + '\n');
    }
  }
  await ask('quit').catch(() => {});
  if (originalFront.length > 2) execFileSync('/usr/bin/open', ['-a', originalFront.slice(2).join(' ')]);
  app.quit();
});
