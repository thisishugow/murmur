<script lang="ts">
  import type { Copy } from '../i18n';
  import Waveform from './Waveform.svelte';
  import { formatDuration, type HudPosition, type Locale, type Status } from '../types';

  let { position, status, desktop, connectionError, ui, locale }: {
    position: HudPosition;
    status: Status | undefined;
    desktop: boolean;
    connectionError: string;
    ui: Copy;
    locale: Locale;
  } = $props();

  const preview = $derived(status?.phase === 'transcribing' || status?.phase === 'rewriting' ? status.text : '');
</script>

<div class="hud-shell" data-position={position}>
  {#if !desktop || connectionError || status}
    <div class="hud-pill" data-phase={connectionError ? 'error' : status?.phase ?? 'idle'} role="status" aria-live="polite" aria-atomic="true">
      <div class="hud-wave"><Waveform compact phase={connectionError ? 'error' : status?.phase} /></div>
      <div class="hud-content">
        <div class="hud-heading">
          <strong>{!desktop ? ui.shell.preview : connectionError ? ui.hud.unavailable : status ? ui.phase[status.phase] : ''}</strong>
          {#if desktop && !connectionError && status?.phase === 'recording'}
            <span>{formatDuration(status.seconds, locale)}</span>
          {/if}
        </div>
        {#if !desktop}
          <p>{ui.hud.previewHelp}</p>
        {:else if connectionError}
          <p class="hud-message">{connectionError}</p>
        {:else if preview}
          <p class="hud-preview">{preview}</p>
        {:else if status?.message}
          <p class="hud-message">{status.message}</p>
        {/if}
      </div>
    </div>
  {/if}
</div>
