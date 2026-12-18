<script lang="ts">
  import type { Phase } from '../types';

  let { phase = 'idle', compact = false }: { phase?: Phase; compact?: boolean } = $props();
  const heights = [9, 21, 15, 31, 23, 12, 15];
</script>

<span class="waveform" class:compact data-phase={phase} aria-hidden="true">
  {#each heights as height, index}
    <i style:--bar-height={`${height}px`} style:--bar-delay={`${index * -115}ms`}></i>
  {/each}
</span>
