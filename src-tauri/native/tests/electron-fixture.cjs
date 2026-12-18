// 僅在隔離 Electron 執行，使用臨時 profile 與本機合成頁面。
const { app, BrowserWindow, session } = require('electron');

app.setPath('userData', process.env.MURMUR_FIXTURE_PROFILE);
app.commandLine.appendSwitch('remote-debugging-port', '0');
app.commandLine.appendSwitch('disable-background-networking');
app.commandLine.appendSwitch('disable-component-update');
app.commandLine.appendSwitch('disable-updater-scheduler');
app.commandLine.appendSwitch('force-renderer-accessibility');

let window;
function focusFixture() {
  if (!window || window.isDestroyed()) return;
  app.focus({ steal: true });
  window.focus();
}
process.on('SIGUSR2', focusFixture);
app.whenReady().then(async () => {
  session.defaultSession.webRequest.onBeforeRequest({ urls: ['http://*/*', 'https://*/*'] }, (_details, callback) => {
    callback({ cancel: true });
  });
  window = new BrowserWindow({ width: 720, height: 500, title: 'MURMUR_SYNTHETIC_AX_FIXTURE' });
  await window.loadURL('about:blank');
  focusFixture();
  console.log(`Electron ${process.versions.electron} / Chromium ${process.versions.chrome}`);
}).catch((error) => {
  console.error(error.message);
  app.exit(1);
});
