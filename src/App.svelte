<script lang="ts">
  import { getVersion } from '@tauri-apps/api/app';
  import { invoke, isTauri } from '@tauri-apps/api/core';
  import { listen, type UnlistenFn } from '@tauri-apps/api/event';
  import { onMount, tick } from 'svelte';
  import Activity from './components/Activity.svelte';
  import Hud from './components/Hud.svelte';
  import Listening from './components/Listening.svelte';
  import Preferences from './components/Preferences.svelte';
  import Waveform from './components/Waveform.svelte';
  import { previewLocale, translations } from './i18n';
  import type { HistoryEntry, HudPosition, Language, Mode, PermissionKind, Settings, ShortcutCaptureEvent, Snapshot } from './types';
  import './app.css';

  type View = 'listening' | 'settings' | 'activity';
  type Notice = { kind: 'error' | 'success'; text: string };
  type CapturePhase = 'starting' | 'listening' | 'cancelling';

  const desktop = isTauri();
  const hud = new URLSearchParams(window.location.search).has('hud');
  const navigation: View[] = ['listening', 'settings', 'activity'];
  const browserLocale = previewLocale(navigator.languages);
  const previewSettings: Settings = {
    language: 'system', mode: 'raw', shortcut: 'Ctrl+Alt+Space', activation: 'hold', microphone: '',
    model: 'whisper-1', dictionary: [], history_enabled: false, autostart: false, mute_while_recording: true,
    hud_position: 'bottom_center',
  };

  let view = $state<View>('listening');
  let snapshot = $state.raw<Snapshot | null>(null);
  let draft = $state.raw<Partial<Settings>>({});
  let draftDictionary = $state<string | null>(null);
  let microphones = $state<string[]>([]);
  let busy = $state<string | null>(null);
  let notice = $state<Notice | null>(null);
  let connectionIssue = $state<'snapshot' | 'listen' | ''>('');
  let connecting = $state(false);
  let copiedResult = $state(false);
  let copiedId = $state<number | null>(null);
  let content = $state<HTMLElement>();
  let capturePhase = $state<CapturePhase | null>(null);
  let capturePreview = $state('');
  let captureHint = $state('');
  let captureError = $state('');
  let previewLanguage = $state<Language>('system');
  let appVersion = $state<string | null>(null);

  let unsubscribe: UnlistenFn | undefined;
  let unsubscribeCapture: UnlistenFn | undefined;
  let captureStartup: Promise<void> | undefined;
  let closed = false;
  let eventRevision = 0;
  let refreshRevision = 0;
  let microphonesRevision = 0;

  const settings = $derived({ ...(snapshot?.settings ?? previewSettings), ...draft });
  const changed = $derived(Object.keys(draft).length > 0 || draftDictionary !== null);
  const locale = $derived(snapshot?.locale ?? (previewLanguage === 'system' ? browserLocale : previewLanguage));
  const ui = $derived(translations[locale]);
  const connectionError = $derived(connectionIssue ? ui.notice[connectionIssue] : '');

  $effect(() => { document.documentElement.lang = locale; });

  function applySnapshot(next: Snapshot) {
    if (closed) return;
    if (next.status.phase !== snapshot?.status.phase || next.status.text !== snapshot?.status.text) {
      copiedResult = false;
    }
    snapshot = next;
  }

  function errorDetail(error: unknown) {
    const message = typeof error === 'string' ? error : error instanceof Error ? error.message : '';
    return message.replace(/sk-[\w-]+/g, ui.notice.hiddenKey).trim();
  }

  async function readSnapshot() {
    const requestRevision = ++refreshRevision;
    const currentEvent = eventRevision;
    try {
      const next = await invoke<Snapshot>('get_snapshot');
      // 查詢結果可能比期間收到的事件舊，保留推送的狀態。
      if (requestRevision === refreshRevision && currentEvent === eventRevision) applySnapshot(next);
      if (unsubscribe && requestRevision === refreshRevision) connectionIssue = '';
    } catch (error) {
      if (closed || requestRevision !== refreshRevision || currentEvent !== eventRevision) return;
      connectionIssue = 'snapshot';
      if (!hud) {
        const detail = errorDetail(error);
        if (detail) notice = { kind: 'error', text: detail };
      }
    }
  }

  async function connect() {
    if (!desktop || closed) return;
    if (unsubscribe) {
      await readSnapshot();
      return;
    }
    if (connecting) return;
    connecting = true;
    try {
      const stop = await listen<Snapshot>('murmur-state', ({ payload }) => {
        eventRevision++;
        applySnapshot(payload);
      });
      if (closed) {
        await stop();
        return;
      }
      unsubscribe = stop;
      await readSnapshot();
    } catch {
      if (!closed) {
        await readSnapshot();
        if (!closed) connectionIssue = 'listen';
      }
    } finally {
      connecting = false;
    }
  }

  async function loadMicrophones() {
    if (!desktop) return;
    const requestRevision = ++microphonesRevision;
    try {
      const devices = await invoke<string[]>('list_microphones');
      if (!closed && requestRevision === microphonesRevision) microphones = [...new Set(devices.filter(Boolean))];
    } catch (error) {
      if (!closed && requestRevision === microphonesRevision && view === 'settings') {
        const detail = errorDetail(error);
        notice = { kind: 'error', text: `${ui.notice.listDevices} ${detail || ui.notice.scanAgain}` };
      }
    }
  }

  function handleCaptureEvent({ phase, shortcut, message }: ShortcutCaptureEvent) {
    if (closed) return;
    if (phase === 'error') {
      const text = errorDetail(message) || ui.notice.captureEnd;
      if (view === 'settings') captureError = text;
      else notice = { kind: 'error', text };
      if (capturePhase !== 'cancelling') {
        capturePhase = null;
        capturePreview = '';
      }
      return;
    }
    if (!capturePhase || capturePhase === 'cancelling') return;
    if (phase === 'listening') {
      capturePhase = 'listening';
      capturePreview = shortcut;
      captureHint = message;
      return;
    }
    if (phase === 'candidate' && shortcut.trim()) {
      const next: Partial<Settings> = { ...draft, shortcut };
      if (shortcut === snapshot?.settings.shortcut) delete next.shortcut;
      draft = next;
    } else if (phase === 'candidate') {
      captureError = errorDetail(message) || ui.notice.captureInvalid;
    }
    capturePhase = null;
    capturePreview = '';
  }

  async function beginShortcutCapture() {
    if (!desktop || !snapshot || view !== 'settings' || busy || capturePhase || captureStartup) return;
    capturePhase = 'starting';
    capturePreview = '';
    captureHint = '';
    captureError = '';
    const startup = (async () => {
      if (!unsubscribeCapture) {
        const stop = await listen<ShortcutCaptureEvent>('murmur-shortcut-capture', ({ payload }) => handleCaptureEvent(payload));
        if (closed) {
          await stop();
          return;
        }
        unsubscribeCapture = stop;
      }
      if (capturePhase === 'starting') await invoke('begin_shortcut_capture');
    })();
    captureStartup = startup;
    try {
      await startup.catch((error: unknown) => {
        if (!closed && capturePhase && capturePhase !== 'cancelling') {
          captureError = errorDetail(error) || ui.notice.captureBegin;
          capturePhase = null;
          capturePreview = '';
        }
      });
    } finally {
      captureStartup = undefined;
    }
  }

  async function cancelShortcutCapture() {
    if (!capturePhase || capturePhase === 'cancelling') return;
    capturePhase = 'cancelling';
    try {
      // 等待啟動指令完成，以免失焦後原生端才開始錄製。
      await captureStartup?.catch(() => {});
      await invoke('cancel_shortcut_capture');
    } catch (error) {
      captureError = errorDetail(error) || ui.notice.captureEnd;
    } finally {
      capturePhase = null;
      capturePreview = '';
    }
  }

  function interceptCaptureKey(event: KeyboardEvent) {
    if (!capturePhase) return;
    event.preventDefault();
    event.stopImmediatePropagation();
    if (event.type === 'keydown' && event.key === 'Escape') void cancelShortcutCapture();
  }

  function refreshOnFocus() {
    void connect();
    if (view === 'settings' && !busy && !capturePhase) void loadMicrophones();
  }

  function refreshOnVisibility() {
    if (document.visibilityState === 'visible') refreshOnFocus();
  }

  onMount(() => {
    if (!desktop) return;
    void connect();
    if (!hud) {
      void getVersion().then((version) => { if (!closed) appVersion = version; }).catch(() => {});
      window.addEventListener('focus', refreshOnFocus);
      window.addEventListener('blur', cancelShortcutCapture);
      document.addEventListener('visibilitychange', refreshOnVisibility);
      window.addEventListener('keydown', interceptCaptureKey, true);
      window.addEventListener('keyup', interceptCaptureKey, true);
    }
    return () => {
      closed = true;
      if (!hud) {
        void cancelShortcutCapture();
        window.removeEventListener('focus', refreshOnFocus);
        window.removeEventListener('blur', cancelShortcutCapture);
        document.removeEventListener('visibilitychange', refreshOnVisibility);
        window.removeEventListener('keydown', interceptCaptureKey, true);
        window.removeEventListener('keyup', interceptCaptureKey, true);
      }
      if (unsubscribe) void Promise.resolve().then(unsubscribe).catch(() => {});
      if (unsubscribeCapture) void Promise.resolve().then(unsubscribeCapture).catch(() => {});
    };
  });

  async function showView(next: View) {
    if (view === next || capturePhase) return;
    view = next;
    notice = null;
    if (next === 'settings') void loadMicrophones();
    await tick();
    content?.scrollTo(0, 0);
    content?.focus({ preventScroll: true });
  }

  async function doAction(action: string, failure: string, operation: () => Promise<void>, showDetails = true) {
    if (!desktop || busy || capturePhase) return false;
    busy = action;
    notice = null;
    try {
      await operation();
      return true;
    } catch (error) {
      const detail = showDetails ? errorDetail(error) : '';
      notice = { kind: 'error', text: detail ? `${failure} ${detail}` : failure };
      return false;
    } finally {
      busy = null;
    }
  }

  async function sendSettings(next: Settings) {
    const currentEvent = eventRevision;
    const currentRefresh = refreshRevision;
    const saved = await invoke<Snapshot>('save_settings', { settings: next });
    if (currentEvent === eventRevision && currentRefresh === refreshRevision) {
      refreshRevision++;
      applySnapshot(saved);
    } else {
      await readSnapshot();
    }
  }

  function resetDraft() {
    draft = {};
    draftDictionary = null;
  }

  async function savePreferences() {
    if (!snapshot || !changed || capturePhase) return;
    const dictionary = draftDictionary === null
      ? settings.dictionary
      : [...new Set(draftDictionary.split(/\r?\n/).map((word) => word.trim()).filter(Boolean))];
    const saved = await doAction('save_settings', ui.notice.saveFailed, () => sendSettings({ ...settings, dictionary }));
    if (saved) {
      resetDraft();
      if (!connectionError) notice = { kind: 'success', text: ui.notice.saved };
    }
  }

  async function selectMode(mode: Mode) {
    if (!snapshot || snapshot.settings.mode === mode) return;
    const next = { ...snapshot.settings, mode };
    await doAction('save_settings', ui.notice.modeFailed, () => sendSettings(next));
  }

  async function changeHudPosition(position: HudPosition) {
    if (!snapshot || snapshot.settings.hud_position === position) return;
    await doAction('set_hud_position', ui.notice.hudPositionFailed, () => invoke('set_hud_position', { position }));
  }

  async function changeLanguage(language: Language) {
    if (!desktop) {
      previewLanguage = language;
      return;
    }
    if (!snapshot || snapshot.settings.language === language) return;
    captureError = '';
    const next = { ...snapshot.settings, language };
    await doAction('save_settings', ui.notice.languageFailed, () => sendSettings(next));
  }

  async function saveKey(key: string) {
    if (!key) {
      notice = { kind: 'error', text: ui.notice.pasteKey };
      return;
    }
    const saved = await doAction('save_api_key', ui.notice.keySaveFailed, async () => {
      await invoke('save_api_key', { key });
      await readSnapshot();
    }, false);
    if (saved && !connectionError) notice = { kind: 'success', text: ui.notice.keySaved };
  }

  async function deleteKey() {
    const removed = await doAction('delete_api_key', ui.notice.keyDeleteFailed, async () => {
      await invoke('delete_api_key');
      await readSnapshot();
    }, false);
    if (removed && !connectionError) notice = { kind: 'success', text: ui.notice.keyDeleted };
    return removed;
  }

  async function openPermission(kind: PermissionKind) {
    await doAction('open_permission', ui.notice.permissionFailed, async () => {
      await invoke('open_permission', { kind });
      await readSnapshot();
    });
  }

  async function copy(text: string, id: number | null = null) {
    const copied = await doAction('copy_result', ui.notice.copyFailed, () => invoke('copy_result', { text }));
    if (!copied) return;
    copiedResult = id === null && snapshot?.status.phase === 'ready' && snapshot.status.text === text;
    copiedId = id;
    notice = { kind: 'success', text: ui.notice.copied };
  }

  async function clearHistory() {
    const cleared = await doAction('clear_history', ui.notice.historyFailed, async () => {
      await invoke('clear_history');
      await readSnapshot();
    });
    if (cleared) {
      copiedId = null;
      if (!connectionError) notice = { kind: 'success', text: ui.notice.historyCleared };
    }
    return cleared;
  }

  async function handleSession(action: 'cancel' | 'retry') {
    await doAction(action, action === 'retry' ? ui.notice.retryFailed : ui.notice.cancelFailed, async () => {
      await invoke(action);
      await readSnapshot();
    });
  }
</script>

{#if hud}
  <Hud position={snapshot?.settings.hud_position ?? 'bottom_center'} status={snapshot?.status} {desktop} {connectionError} {ui} {locale} />
{:else}
  <div class="app-shell">
    <aside class="sidebar">
      <div class="brand" role="group" aria-label={ui.shell.brand}>
        <span class="brand-mark"><Waveform compact /></span>
        <div>
          <strong>Murmur</strong>
          <small>Colosscious</small>
          <small class="brand-version">
            <span class="visually-hidden">{appVersion ? `${ui.shell.appVersion} ${appVersion}` : desktop ? ui.shell.versionUnavailable : ui.shell.versionPreview}</span>
            <span aria-hidden="true">{appVersion ? `v${appVersion}` : desktop ? '—' : ui.shell.versionPreview}</span>
          </small>
        </div>
      </div>
      <nav class="navigation" aria-label={ui.shell.navigation}>
        {#each navigation as item}
          <button class="nav-button" aria-current={view === item ? 'page' : undefined} disabled={!!capturePhase} onclick={() => showView(item)}>
            <span class="nav-symbol" class:listen-symbol={item === 'listening'} class:settings-symbol={item === 'settings'} class:activity-symbol={item === 'activity'} aria-hidden="true"></span>
            {ui.shell[item]}
          </button>
        {/each}
      </nav>
      <div class="sidebar-end">
        <button class="button text-button hide-window" disabled={!desktop || !!busy || !!capturePhase} onclick={() => doAction('hide_window', ui.notice.hideFailed, () => invoke('hide_window'))}>{ui.shell.hide}</button>
      </div>
    </aside>

    <main class="main-panel" bind:this={content} tabindex="-1">
      <div class="main-content">
        {#if !desktop}
          <div class="preview-banner"><strong>{ui.shell.preview}</strong><span>{ui.shell.previewHelp}</span></div>
        {:else if connectionError}
          <div class="notice error" role="alert">
            <span>{connectionError}</span>
            <button class="button secondary" disabled={connecting || !!capturePhase} onclick={() => { notice = null; void connect(); }}>{ui.shell.reconnect}</button>
          </div>
        {/if}
        {#if notice}
          <div class="notice" class:error={notice.kind === 'error'} role={notice.kind === 'error' ? 'alert' : 'status'}>
            <span>{notice.text}</span>
            <button class="button text-button" onclick={() => notice = null} aria-label={ui.shell.closeNotice}>{ui.common.close}</button>
          </div>
        {/if}

        {#if view === 'settings'}
          <Preferences {snapshot} {settings} {ui} {desktop} language={snapshot?.settings.language ?? previewLanguage} {changeLanguage} {changeHudPosition}
            dictionaryText={draftDictionary ?? settings.dictionary.join('\n')} {microphones} {busy} {changed}
            capture={{ active: !!capturePhase, cancelling: capturePhase === 'cancelling', preview: capturePreview, hint: captureHint, error: captureError, begin: beginShortcutCapture, cancel: cancelShortcutCapture }}
            update={(patch) => draft = { ...draft, ...patch }} updateDictionary={(text) => draftDictionary = text}
            save={savePreferences} reset={resetDraft} {saveKey} {deleteKey} {openPermission}
            refresh={() => { notice = null; void connect(); }} refreshMicrophones={() => { notice = null; void loadMicrophones(); }} />
        {:else if view === 'activity'}
          <Activity {snapshot} {busy} {copiedId} {ui} {locale} copy={(entry: HistoryEntry) => copy(entry.text, entry.id)} {clearHistory} openSettings={() => showView('settings')} />
        {:else}
          <Listening {snapshot} {desktop} {busy} {ui} {locale} copied={copiedResult} {selectMode} openSettings={() => showView('settings')}
            cancel={() => handleSession('cancel')} retry={() => handleSession('retry')} {copy} />
        {/if}
      </div>
    </main>
  </div>
{/if}
