<script lang="ts">
  import type { Phase } from '../types';

  let { phase = 'idle', compact = false }: { phase?: Phase; compact?: boolean } = $props();
  // assets/icon.svg 五根直條含圓頭的高度
  const heights = [240, 456, 640, 396, 208];
</script>

<span class="waveform" class:compact data-phase={phase} aria-hidden="true">
  {#each heights as height, index}
    <i style:--bar-size={height / 640} style:--bar-delay={`${index * -115}ms`}></i>
  {/each}
</span>
