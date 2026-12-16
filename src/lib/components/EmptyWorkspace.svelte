<script lang="ts">
  import { Plus, Terminal, Download, Search, ArrowUpRight } from "@lucide/svelte";
  import { vaultStore } from "../stores/vault.svelte";
  import { sessionsStore } from "../stores/sessions.svelte";
  import OrdinaLogo from "./OrdinaLogo.svelte";

  interface Props {
    onNewHost: () => void;
    onOpenImport: () => void;
    onOpenCommandPalette: () => void;
  }

  let { onNewHost, onOpenImport, onOpenCommandPalette }: Props = $props();

  const recentHosts = $derived(
    [...vaultStore.hosts]
      .sort((a, b) =>
        (b.last_connected_at ?? "").localeCompare(a.last_connected_at ?? ""),
      )
      .slice(0, 6),
  );
</script>

<div
  class="flex h-full w-full flex-col items-center justify-center overflow-y-auto p-6"
  style="background-color: var(--ord-surface);"
>
  <div class="flex w-full max-w-xl flex-col gap-6">
    <!-- Brand Welcome Header -->
    <div class="flex items-center gap-3">
      <OrdinaLogo size={44} />
      <div class="flex flex-col gap-1">
        <h1
          class="ord-display text-[24px] font-semibold leading-8"
          style="color: var(--ord-on-surface);"
        >
          Ordina SSH
        </h1>
        <p class="text-[13px] leading-5" style="color: var(--ord-on-surface-variant);">
          Pilih server dari sidebar, buka shell lokal, atau tekan
          <kbd
            class="ord-mono rounded-[8px] border px-1.5 py-0.5 text-[12px]"
            style="background-color: var(--ord-card); border-color: var(--ord-outline-variant); color: var(--ord-on-surface);"
          >
            Ctrl+K
          </kbd>
          untuk konek cepat.
        </p>
      </div>
    </div>

    <!-- 4 Quick Action Cards (Stitch tonal cards) -->
    <div class="grid grid-cols-2 gap-3 sm:grid-cols-4">
      <button
        type="button"
        class="flex flex-col items-start gap-3 rounded-[12px] border p-4 text-left transition-colors hover:border-[var(--ord-primary)] hover:bg-[var(--ord-container-low)]"
        style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
        onclick={onNewHost}
      >
        <span
          class="inline-flex h-8 w-8 items-center justify-center rounded-[8px]"
          style="background-color: var(--ord-secondary-container); color: var(--ord-primary);"
        >
          <Plus class="h-4 w-4" />
        </span>
        <span class="text-[13px] font-semibold" style="color: var(--ord-on-surface);">
          Tambah Host
        </span>
      </button>

      <button
        type="button"
        class="flex flex-col items-start gap-3 rounded-[12px] border p-4 text-left transition-colors hover:border-[var(--ord-primary)] hover:bg-[var(--ord-container-low)]"
        style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
        onclick={() => sessionsStore.openLocalTab()}
      >
        <span
          class="inline-flex h-8 w-8 items-center justify-center rounded-[8px]"
          style="background-color: var(--ord-success-container); color: var(--ord-success);"
        >
          <Terminal class="h-4 w-4" />
        </span>
        <span class="text-[13px] font-semibold" style="color: var(--ord-on-surface);">
          Local Shell
        </span>
      </button>

      <button
        type="button"
        class="flex flex-col items-start gap-3 rounded-[12px] border p-4 text-left transition-colors hover:border-[var(--ord-primary)] hover:bg-[var(--ord-container-low)]"
        style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
        onclick={onOpenImport}
      >
        <span
          class="inline-flex h-8 w-8 items-center justify-center rounded-[8px]"
          style="background-color: var(--ord-warning-container); color: var(--ord-warning);"
        >
          <Download class="h-4 w-4" />
        </span>
        <span class="text-[13px] font-semibold" style="color: var(--ord-on-surface);">
          Import Config
        </span>
      </button>

      <button
        type="button"
        class="flex flex-col items-start gap-3 rounded-[12px] border p-4 text-left transition-colors hover:border-[var(--ord-primary)] hover:bg-[var(--ord-container-low)]"
        style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
        onclick={onOpenCommandPalette}
      >
        <span
          class="inline-flex h-8 w-8 items-center justify-center rounded-[8px]"
          style="background-color: var(--ord-container); color: var(--ord-on-surface-variant);"
        >
          <Search class="h-4 w-4" />
        </span>
        <span class="text-[13px] font-semibold" style="color: var(--ord-on-surface);">
          Cari Cepat
        </span>
      </button>
    </div>

    <!-- Koneksi Cepat List -->
    {#if recentHosts.length > 0}
      <section aria-label="Koneksi cepat" class="flex flex-col gap-2">
        <h2
          class="text-[11px] font-medium uppercase tracking-wider"
          style="color: var(--ord-on-surface-variant);"
        >
          KONEKSI CEPAT
        </h2>
        <div
          class="divide-y overflow-hidden rounded-[12px] border"
          style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
        >
          {#each recentHosts as host (host.id)}
            <button
              type="button"
              class="group flex w-full items-center justify-between gap-3 px-4 py-2 text-left transition-colors hover:bg-[var(--ord-container-low)]"
              style="border-color: var(--ord-outline-variant);"
              onclick={() => sessionsStore.openSshTab(host)}
            >
              <div class="flex min-w-0 items-center gap-3">
                <span
                  class="h-2 w-2 shrink-0 rounded-full"
                  style:background-color={host.color || "var(--ord-primary)"}
                ></span>
                <span
                  class="shrink-0 text-[14px] font-semibold"
                  style="color: var(--ord-on-surface);"
                >
                  {host.label}
                </span>
                <span
                  class="ord-mono truncate text-[12px]"
                  style="color: var(--ord-on-surface-variant);"
                >
                  {host.username}@{host.hostname}:{host.port}
                </span>
              </div>
              <ArrowUpRight
                class="h-4 w-4 shrink-0 transition-transform group-hover:translate-x-0.5"
                style="color: var(--ord-primary);"
              />
            </button>
          {/each}
        </div>
      </section>
    {/if}

    <!-- Keyboard Shortcuts Footer -->
    <div
      class="grid grid-cols-2 gap-x-6 gap-y-2 border-t pt-2 text-[13px] sm:grid-cols-3"
      style="border-color: var(--ord-outline-variant); color: var(--ord-on-surface-variant);"
    >
      <div class="flex items-center justify-between gap-2">
        <span>Toggle sidebar</span>
        <kbd
          class="ord-mono rounded-[8px] border px-1.5 py-0.5 text-[12px]"
          style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
        >
          Ctrl+Shift+B
        </kbd>
      </div>
      <div class="flex items-center justify-between gap-2">
        <span>Cari cepat</span>
        <kbd
          class="ord-mono rounded-[8px] border px-1.5 py-0.5 text-[12px]"
          style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
        >
          Ctrl+K
        </kbd>
      </div>
      <div class="flex items-center justify-between gap-2">
        <span>Snippets</span>
        <kbd
          class="ord-mono rounded-[8px] border px-1.5 py-0.5 text-[12px]"
          style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
        >
          Ctrl+Shift+S
        </kbd>
      </div>
      <div class="flex items-center justify-between gap-2">
        <span>Split kanan</span>
        <kbd
          class="ord-mono rounded-[8px] border px-1.5 py-0.5 text-[12px]"
          style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
        >
          Ctrl+Shift+D
        </kbd>
      </div>
      <div class="flex items-center justify-between gap-2">
        <span>Split bawah</span>
        <kbd
          class="ord-mono rounded-[8px] border px-1.5 py-0.5 text-[12px]"
          style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
        >
          Ctrl+Shift+E
        </kbd>
      </div>
      <div class="flex items-center justify-between gap-2">
        <span>Cari di terminal</span>
        <kbd
          class="ord-mono rounded-[8px] border px-1.5 py-0.5 text-[12px]"
          style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
        >
          Ctrl+Shift+F
        </kbd>
      </div>
    </div>
  </div>
</div>
