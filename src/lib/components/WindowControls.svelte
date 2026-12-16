<script lang="ts">
  import { onDestroy, onMount } from "svelte";
  import { getCurrentWindow } from "@tauri-apps/api/window";
  import { Minus, Square, Copy, X } from "@lucide/svelte";

  let maximized = $state(false);
  let unlistenResize: (() => void) | null = null;

  const appWindow = getCurrentWindow();

  async function syncMaximized() {
    try {
      maximized = await appWindow.isMaximized();
    } catch {
      // Ignore outside Tauri runtime
    }
  }

  onMount(async () => {
    await syncMaximized();
    try {
      unlistenResize = await appWindow.onResized(() => {
        syncMaximized();
      });
    } catch {
      // Ignore outside Tauri runtime
    }
  });

  onDestroy(() => {
    unlistenResize?.();
  });

  function minimize() {
    appWindow.minimize().catch(() => {});
  }

  async function toggleMaximize() {
    try {
      await appWindow.toggleMaximize();
      await syncMaximized();
    } catch {
      // Ignore
    }
  }

  function closeWindow() {
    appWindow.close().catch(() => {});
  }
</script>

<div class="flex shrink-0 items-center gap-1" role="group" aria-label="Kontrol jendela">
  <button
    type="button"
    class="flex h-7 w-7 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-on-surface)]"
    style="color: var(--ord-on-surface-variant);"
    title="Minimize"
    aria-label="Minimize"
    onclick={minimize}
  >
    <Minus class="h-3.5 w-3.5" />
  </button>

  <button
    type="button"
    class="flex h-7 w-7 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-on-surface)]"
    style="color: var(--ord-on-surface-variant);"
    title={maximized ? "Restore" : "Maximize"}
    aria-label={maximized ? "Restore" : "Maximize"}
    onclick={toggleMaximize}
  >
    {#if maximized}
      <Copy class="h-3 w-3 -scale-x-100" />
    {:else}
      <Square class="h-3.5 w-3.5" />
    {/if}
  </button>

  <button
    type="button"
    class="flex h-7 w-7 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-error-bg)] hover:text-[var(--ord-on-error-container)]"
    style="color: var(--ord-on-surface-variant);"
    title="Tutup"
    aria-label="Tutup"
    onclick={closeWindow}
  >
    <X class="h-3.5 w-3.5" />
  </button>
</div>
