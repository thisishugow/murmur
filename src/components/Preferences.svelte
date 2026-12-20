<script lang="ts">
  import type { Copy } from '../i18n';
  import { shortcutSymbols, type Activation, hudPositions, type HudPosition, type Language, type Model, type PermissionKind, type Settings, type Snapshot } from '../types';

  let {
    snapshot, settings, desktop, ui, language, changeLanguage, changeHudPosition, dictionaryText, microphones, busy, changed, capture, update, updateDictionary,
    save, reset, saveKey, deleteKey, openPermission, refresh, refreshMicrophones,
  }: {
    snapshot: Snapshot | null;
    settings: Settings;
    desktop: boolean;
    ui: Copy;
    language: Language;
    changeLanguage: (language: Language) => void;
    changeHudPosition: (position: HudPosition) => void;
    dictionaryText: string;
    microphones: string[];
    busy: string | null;
    changed: boolean;
    capture: {
      active: boolean;
      cancelling: boolean;
      preview: string;
      hint: string;
      error: string;
      begin: () => void;
      cancel: () => void;
    };
    update: (patch: Partial<Settings>) => void;
    updateDictionary: (text: string) => void;
    save: () => void;
    reset: () => void;
    saveKey: (key: string) => void;
    deleteKey: () => Promise<boolean>;
    openPermission: (kind: PermissionKind) => void;
    refresh: () => void;
    refreshMicrophones: () => void;
  } = $props();

  let confirmingDelete = $state(false);
  const permissions = $derived(snapshot?.permissions);
  const microphoneLabels = $derived([ui.settings.notAsked, ui.settings.restricted, ui.settings.denied, ui.settings.granted]);
  const disabled = $derived(!snapshot || !!busy || capture.active);

  function submitKey(event: SubmitEvent) {
    event.preventDefault();
    if (disabled) return;
    const form = event.currentTarget as HTMLFormElement;
    const key = String(new FormData(form).get('api-key') ?? '').trim();
    form.reset();
    saveKey(key);
  }

  async function removeKey() {
    if (await deleteKey()) confirmingDelete = false;
  }
</script>

<header class="page-intro">
  <h1>{ui.shell.settings}</h1>
  <p>{ui.settings.intro}</p>
</header>

<div class="preference-row">
  <div><label for="language">{ui.common.language}</label><p id="language-help">{ui.settings.languageHelp}</p></div>
  <select id="language" class="compact-input" value={language} aria-describedby="language-help"
    disabled={(desktop && !snapshot) || !!busy || capture.active} onchange={(event) => {
      const selected = event.currentTarget.value as Language;
      event.currentTarget.value = language;
      changeLanguage(selected);
    }}>
    <option value="system">{ui.common.system}</option>
    <option value="en" lang="en">English</option>
    <option value="zh-TW" lang="zh-TW">繁體中文</option>
  </select>
</div>

<section class="settings-section" aria-labelledby="key-heading">
  <div class="section-heading">
    <div>
      <h2 id="key-heading">OpenAI API Key</h2>
      <p id="key-help">{ui.settings.keyHelp}</p>
    </div>
    {#if snapshot}
      <span class="status-tag" class:granted={snapshot.has_key}>{snapshot.has_key ? ui.settings.keyStored : ui.settings.keyMissing}</span>
    {/if}
  </div>
  <form class="key-form" onsubmit={submitKey} autocomplete="off">
    <label class="visually-hidden" for="api-key">OpenAI API Key</label>
    <input id="api-key" name="api-key" type="password" required autocomplete="off" autocapitalize="off" spellcheck="false" aria-describedby="key-help" placeholder={snapshot?.has_key ? ui.settings.keyNew : ui.settings.keyPaste} disabled={disabled} />
    <button class="button primary" type="submit" disabled={disabled}>{snapshot?.has_key ? ui.settings.keyUpdate : ui.settings.keySave}</button>
    {#if snapshot?.has_key && !confirmingDelete}
      <button class="button text-button" type="button" disabled={disabled} onclick={() => confirmingDelete = true}>{ui.settings.keyRemove}</button>
    {/if}
  </form>
  {#if snapshot?.has_key && confirmingDelete}
    <div class="confirmation" role="group" aria-label={ui.settings.keyRemoveConfirm}>
      <p>{ui.settings.keyRemoveHelp}</p>
      <button class="button danger" disabled={disabled} onclick={removeKey}>{ui.settings.keyRemoveConfirm}</button>
      <button class="button secondary" disabled={disabled} onclick={() => confirmingDelete = false}>{ui.common.cancel}</button>
    </div>
  {/if}
</section>

<section class="settings-section" aria-labelledby="permissions-heading">
  <div class="section-heading">
    <div>
      <h2 id="permissions-heading">{ui.settings.permissions}</h2>
      <p>{ui.settings.permissionHelp}</p>
    </div>
    <button class="button text-button" disabled={disabled} onclick={refresh}>{ui.settings.recheck}</button>
  </div>
  <div class="preference-rows">
    <div class="preference-row">
      <div><h3>{ui.settings.microphone}</h3><p>{ui.settings.microphoneHelp}</p></div>
      <div class="permission-action">
        {#if permissions}
          <span class="status-tag" class:granted={permissions.microphone === 3}>{microphoneLabels[permissions.microphone]}</span>
        {/if}
        {#if permissions?.microphone !== 3}
          <button class="button secondary" disabled={disabled} onclick={() => openPermission('microphone')}>{permissions?.microphone === 0 ? ui.settings.requestMicrophone : ui.settings.openMicrophone}</button>
        {/if}
      </div>
    </div>
    <div class="preference-row">
      <div><h3>{ui.settings.accessibility}</h3><p>{ui.settings.accessibilityHelp}</p></div>
      <div class="permission-action">
        {#if permissions}
          <span class="status-tag" class:granted={permissions.accessibility}>{permissions.accessibility ? ui.settings.granted : ui.settings.denied}</span>
        {/if}
        {#if !permissions?.accessibility}
          <button class="button secondary" disabled={disabled} onclick={() => openPermission('accessibility')}>{ui.settings.openAccessibility}</button>
        {/if}
      </div>
    </div>
  </div>
</section>

<form onsubmit={(event) => { event.preventDefault(); if (!disabled) save(); }}>
  <section class="settings-section" aria-labelledby="input-heading">
    <h2 id="input-heading">{ui.settings.input}</h2>
    <div class="preference-rows">
      <div class="preference-row">
        <div>
          <label for="shortcut">{ui.settings.shortcut}</label>
          <p id="shortcut-help" aria-live="polite">{capture.active ? capture.hint || ui.settings.captureHelp : ui.settings.shortcutHelp}</p>
          {#if capture.error}<p class="shortcut-error" role="alert">{capture.error}</p>{/if}
        </div>
        <button class="button secondary shortcut-recorder" class:capturing={capture.active}
          id="shortcut" type="button" disabled={!snapshot || !!busy} aria-disabled={capture.cancelling}
          aria-label={capture.active ? ui.settings.cancelCaptureLabel : ui.settings.captureLabel}
          aria-describedby="shortcut-help shortcut-value"
          onclick={(event) => {
            if (capture.active) capture.cancel();
            else {
              event.currentTarget.focus({ preventScroll: true });
              capture.begin();
            }
          }}
          onblur={() => { if (capture.active) capture.cancel(); }}>
          {#if !capture.active || capture.preview}
            <kbd aria-hidden="true">{#each (capture.active ? capture.preview : settings.shortcut).split('+') as key}<span>{shortcutSymbols(key)}</span>{/each}</kbd>
            <span id="shortcut-value" class="visually-hidden">{capture.active ? capture.preview : settings.shortcut}</span>
          {:else}
            <span id="shortcut-value" class="waiting-keys">{ui.settings.waitingKeys}</span>
          {/if}
          <span class="recorder-action">{capture.cancelling ? ui.settings.cancelling : capture.active ? ui.common.cancel : ui.settings.capture}</span>
        </button>
      </div>
      <div class="preference-row">
        <div><label for="activation">{ui.settings.activation}</label><p id="activation-help">{settings.activation === 'hold' ? ui.listening.hold : ui.listening.toggle}</p></div>
        <select class="compact-input" id="activation" value={settings.activation} disabled={disabled} aria-describedby="activation-help" onchange={(event) => update({ activation: event.currentTarget.value as Activation })}>
          <option value="hold">{ui.settings.hold}</option>
          <option value="toggle">{ui.settings.toggle}</option>
        </select>
      </div>
      <div class="preference-row">
        <div><label for="microphone">{ui.settings.device}</label><p>{ui.settings.deviceHelp}</p></div>
        <div class="device-picker">
          <select class="compact-input" id="microphone" value={settings.microphone} disabled={disabled} onchange={(event) => update({ microphone: event.currentTarget.value })}>
            <option value="">{ui.settings.defaultDevice}</option>
            {#if settings.microphone && !microphones.includes(settings.microphone)}
              <option value={settings.microphone}>{settings.microphone} ({ui.settings.missingDevice})</option>
            {/if}
            {#each microphones as microphone}<option value={microphone}>{microphone}</option>{/each}
          </select>
          <button class="button text-button" type="button" disabled={disabled} onclick={refreshMicrophones}>{ui.settings.scan}</button>
        </div>
      </div>
      <div class="preference-row">
        <div><label for="hud-position">{ui.settings.hudPosition}</label><p>{ui.settings.hudPositionHelp}</p></div>
        <select class="compact-input" id="hud-position" value={settings.hud_position} disabled={disabled} onchange={(event) => changeHudPosition(event.currentTarget.value as HudPosition)}>
          {#each hudPositions as position}<option value={position}>{ui.settings.hudPositions[position]}</option>{/each}
        </select>
      </div>
    </div>
  </section>

  <details class="advanced-panel">
    <summary>{ui.settings.advanced}</summary>
    <div class="preference-rows">
      <div class="preference-row">
        <div><label for="model">{ui.settings.model}</label><p id="model-help">{settings.model === 'gpt-transcribe' ? ui.settings.streaming : ui.settings.whisper}</p></div>
        <select class="compact-input" id="model" value={settings.model} disabled={disabled} aria-describedby="model-help" onchange={(event) => update({ model: event.currentTarget.value as Model })}>
          <option value="gpt-transcribe">GPT Transcribe</option>
          <option value="whisper-1">Whisper</option>
        </select>
      </div>
      <div class="dictionary-row">
        <label for="dictionary">{ui.settings.dictionary}</label>
        <p id="dictionary-help">{ui.settings.dictionaryHelp}</p>
        <textarea id="dictionary" rows="3" value={dictionaryText} disabled={disabled} aria-describedby="dictionary-help" placeholder={ui.settings.dictionaryPlaceholder} oninput={(event) => updateDictionary(event.currentTarget.value)}></textarea>
      </div>
      <label class="preference-row checkbox-row" for="history-enabled">
        <span><strong>{ui.settings.history}</strong><small>{ui.settings.historyHelp}</small></span>
        <input type="checkbox" id="history-enabled" checked={settings.history_enabled} disabled={disabled} onchange={(event) => update({ history_enabled: event.currentTarget.checked })} />
      </label>
      <label class="preference-row checkbox-row" for="mute-while-recording">
        <span><strong>{ui.settings.muteWhileRecording}</strong><small>{ui.settings.muteWhileRecordingHelp}</small></span>
        <input type="checkbox" id="mute-while-recording" checked={settings.mute_while_recording} disabled={disabled} onchange={(event) => update({ mute_while_recording: event.currentTarget.checked })} />
      </label>
      <label class="preference-row checkbox-row" for="autostart">
        <span><strong>{ui.settings.autostart}</strong><small>{ui.settings.autostartHelp}</small></span>
        <input type="checkbox" id="autostart" checked={settings.autostart} disabled={disabled} onchange={(event) => update({ autostart: event.currentTarget.checked })} />
      </label>
    </div>
  </details>
  <div class="form-actions">
    {#if changed}
      <button class="button secondary" type="button" disabled={disabled} onclick={reset}>{ui.settings.discard}</button>
    {/if}
    <button class="button primary" type="submit" disabled={disabled || !changed}>{ui.settings.save}</button>
  </div>
</form>
