<script lang="ts">
  import type { Copy } from '../i18n';
  import Waveform from './Waveform.svelte';
  import {
    formatDuration, modes, shortcutLabels, type Locale, type Mode, type Snapshot,
  } from '../types';

  let { snapshot, desktop, busy, copied, ui, locale, selectMode, openSettings, cancel, retry, copy }: {
    snapshot: Snapshot | null;
    desktop: boolean;
    busy: string | null;
    copied: boolean;
    ui: Copy;
    locale: Locale;
    selectMode: (mode: Mode) => void;
    openSettings: () => void;
    cancel: () => void;
    retry: () => void;
    copy: (text: string) => void;
  } = $props();

  const status = $derived(snapshot?.status);
  const settings = $derived(snapshot?.settings);
  const working = $derived(status?.phase === 'recording' || status?.phase === 'transcribing' || status?.phase === 'rewriting');
  const canCopy = $derived(Boolean(status?.text && (status.phase === 'ready' || status.phase === 'error')));
  const needsSetup = $derived(snapshot && (!snapshot.has_key || snapshot.permissions.microphone !== 3 || !snapshot.permissions.accessibility));
</script>

<header class="page-intro">
  <h1>{ui.shell.listening}</h1>
  <p>{ui.listening.intro}</p>
</header>

{#if needsSetup}
  <aside class="setup-strip" aria-label={ui.listening.setup}>
    <div>
      <strong>{snapshot?.has_key ? ui.listening.setupPermissions : ui.listening.setupKey}</strong>
      <p>{snapshot?.has_key ? ui.listening.permissionsHelp : ui.listening.keyHelp}</p>
    </div>
    <button class="button primary" onclick={openSettings}>{ui.common.goToSettings}</button>
  </aside>
{/if}

<section class="session" aria-label={ui.listening.status} data-phase={status?.phase ?? 'idle'}>
  <div class="session-head">
    <span class="session-signal"><Waveform phase={status?.phase} /></span>
    <div class="session-heading">
      <h2 aria-live="polite">{status ? ui.phase[status.phase] : desktop ? ui.listening.loading : ui.listening.preview}</h2>
      {#if status?.app}
        <p>{ui.listening.target} <strong>{status.app}</strong></p>
      {:else if status?.phase === 'idle'}
        <p>{needsSetup ? ui.listening.finishSetup : ui.listening.cursor}</p>
      {/if}
    </div>
    {#if status && status.phase !== 'idle'}
      <span class="duration">{formatDuration(status.seconds, locale)}</span>
    {/if}
  </div>

  <div class="session-body">
    {#if status?.phase === 'idle' && settings}
      <div class="shortcut-line" aria-label={`${ui.listening.shortcut} ${settings.shortcut}`}>
        {#each shortcutLabels(settings.shortcut, locale) as key}
          <kbd>{key}</kbd>
        {/each}
      </div>
      <p>{settings.activation === 'hold' ? ui.listening.hold : ui.listening.toggle}</p>
      <p class="secondary-text">{ui.listening.noSend}</p>
      <p class="secondary-text"><kbd class="inline-key">Esc</kbd> {ui.listening.escapeHint}</p>
    {:else if status}
      {#if status.message}
        <p class:error-text={status.phase === 'error'}>{status.message}</p>
      {:else if status.phase === 'recording'}
        <p>{ui.listening.recording}</p>
      {:else if status.phase === 'transcribing'}
        <p>{ui.listening.transcribing}</p>
      {:else if status.phase === 'rewriting'}
        <p>{ui.listening.rewriting}</p>
      {:else if status.phase === 'error'}
        <p class="error-text">{ui.listening.failed}</p>
      {/if}
      {#if status.text}
        <div class="transcript">
          <span class="transcript-label">{status.phase === 'ready' ? ui.listening.result : status.phase === 'error' ? ui.listening.original : ui.listening.textPreview}</span>
          <p>{status.text}</p>
        </div>
      {/if}
      {#if canCopy || status.can_retry || working}
        <div class="session-actions">
          {#if canCopy}
            <button class="button primary" disabled={!!busy} onclick={() => copy(status.text)}>{status.phase === 'error' ? ui.listening.copyOriginal : copied ? ui.common.copied : ui.listening.copyResult}</button>
          {/if}
          {#if status.can_retry}
            <button class="button primary" disabled={!!busy} onclick={retry}>{ui.listening.retry}</button>
          {/if}
          {#if working || status.can_retry}
            <button class="button secondary" disabled={!!busy} onclick={cancel}>{working ? ui.listening.cancel : ui.listening.discard}</button>
          {/if}
        </div>
      {/if}
      {#if status.can_retry}
        <p class="secondary-text">{ui.listening.retryHelp}</p>
      {/if}
    {:else}
      <p>{desktop ? ui.listening.waiting : ui.listening.previewHelp}</p>
    {/if}
  </div>
</section>

<section class="mode-section" aria-labelledby="mode-heading">
  <h2 id="mode-heading">{ui.listening.mode}</h2>
  <div class="mode-grid">
    {#each modes as mode}
      <button class="mode-choice" aria-pressed={settings?.mode === mode} disabled={!snapshot || !!busy || working} onclick={() => selectMode(mode)}>
        <span class="choice-indicator" aria-hidden="true"></span>
        <span><strong>{ui.mode[mode].label}</strong><small>{ui.mode[mode].description}</small></span>
      </button>
    {/each}
  </div>
  <p class="mode-note">{settings?.mode === 'command'
    ? ui.listening.commandPrivacy
    : ui.listening.smartPrivacy}</p>
</section>
