<script lang="ts">
  import type { Copy } from '../i18n';
  import { formatDuration, modes, type Locale, type HistoryEntry, type Snapshot } from '../types';

  let { snapshot, busy, copiedId, ui, locale, copy, clearHistory, openSettings }: {
    snapshot: Snapshot | null;
    busy: string | null;
    copiedId: number | null;
    ui: Copy;
    locale: Locale;
    copy: (entry: HistoryEntry) => void;
    clearHistory: () => Promise<boolean>;
    openSettings: () => void;
  } = $props();

  let confirming = $state(false);
  const usage = $derived(snapshot?.usage);
  const entries = $derived(snapshot?.history ?? []);
  const numbers = $derived(new Intl.NumberFormat(locale));

  async function clear() {
    if (await clearHistory()) confirming = false;
  }
</script>

<header class="page-intro">
  <h1>{ui.shell.activity}</h1>
  <p>{ui.activity.intro}</p>
</header>

<section class="settings-section" aria-labelledby="usage-heading">
  <div class="section-heading">
    <div>
      <h2 id="usage-heading">{ui.activity.usage}</h2>
      <p>{ui.activity.billing}</p>
    </div>
  </div>
  {#if usage}
    <dl class="usage-grid">
      <div><dt>{ui.activity.requests}</dt><dd>{numbers.format(usage.requests)}</dd></div>
      <div><dt>{ui.activity.recordingTime}</dt><dd>{formatDuration(usage.seconds, locale)}</dd></div>
      <div><dt>{ui.activity.characters}</dt><dd>{numbers.format(usage.characters)}</dd></div>
    </dl>
  {:else}
    <p class="quiet-block">{ui.activity.usagePreview}</p>
  {/if}
</section>

<section class="settings-section" aria-labelledby="history-heading">
  <div class="section-heading">
    <div>
      <h2 id="history-heading">{ui.activity.history}</h2>
      <p>{ui.activity.historyHelp}</p>
    </div>
    {#if entries.length && !confirming}
      <button class="button secondary" disabled={!!busy} onclick={() => confirming = true}>{ui.activity.clear}</button>
    {/if}
  </div>

  {#if entries.length && confirming}
    <div class="confirmation" role="group" aria-label={ui.activity.confirmLabel}>
      <p>{ui.activity.confirmHelp}</p>
      <button class="button danger" disabled={!!busy} onclick={clear}>{ui.activity.confirm}</button>
      <button class="button secondary" disabled={!!busy} onclick={() => confirming = false}>{ui.common.cancel}</button>
    </div>
  {/if}

  {#if entries.length}
    <ul class="history-list">
      {#each entries as entry (entry.id)}
        {@const mode = modes.find((value) => value === entry.mode)}
        <li>
          <div class="history-entry">
            <div class="entry-meta">
              <strong>{mode ? ui.mode[mode].label : ui.shell.listening}</strong>
              {#if entry.app}<span>{entry.app}</span>{/if}
              <span>{formatDuration(entry.seconds, locale)}</span>
            </div>
            <p>{entry.text}</p>
          </div>
          <button class="button secondary" disabled={!!busy || !entry.text} onclick={() => copy(entry)}>{copiedId === entry.id ? ui.common.copied : ui.activity.copy}</button>
        </li>
      {/each}
    </ul>
  {:else}
    <div class="quiet-block history-empty">
      <p>{!snapshot ? ui.activity.historyPreview : snapshot.settings.history_enabled ? ui.activity.empty : ui.activity.disabled}</p>
      {#if snapshot && !snapshot.settings.history_enabled}
        <button class="button secondary" onclick={openSettings}>{ui.common.goToSettings}</button>
      {/if}
    </div>
  {/if}
</section>
