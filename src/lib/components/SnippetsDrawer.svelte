<script lang="ts">
  import { Code2, Plus, Search, Play, Copy, Check, Pencil, X } from "@lucide/svelte";
  import { api } from "../api/tauri";
  import { vaultStore } from "../stores/vault.svelte";
  import { sessionsStore } from "../stores/sessions.svelte";
  import type { Snippet } from "../types";

  interface Props {
    onClose: () => void;
    onAddSnippet: () => void;
    onEditSnippet: (snippet: Snippet) => void;
  }

  let { onClose, onAddSnippet, onEditSnippet }: Props = $props();
  let query = $state("");
  let copiedId = $state<string | null>(null);

  const filtered = $derived.by(() => {
    const q = query.trim().toLowerCase();
    if (!q) return vaultStore.snippets;
    return vaultStore.snippets.filter((s) =>
      `${s.name} ${s.command} ${s.tags.join(" ")}`.toLowerCase().includes(q),
    );
  });

  function runInTerminal(s: Snippet) {
    sessionsStore.sendToActiveTerminal(
      s.auto_execute ? `${s.command}\r` : s.command,
    );
  }

  async function copySnippet(s: Snippet) {
    try {
      await api.clipboardWrite(s.command);
    } catch {
      await navigator.clipboard.writeText(s.command).catch(() => {});
    }
    copiedId = s.id;
    setTimeout(() => {
      if (copiedId === s.id) copiedId = null;
    }, 1400);
  }
</script>

<aside
  class="flex h-full w-72 shrink-0 flex-col border-l"
  style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
>
  <div
    class="flex items-center justify-between gap-2 border-b px-4 py-3"
    style="border-color: var(--ord-outline-variant);"
  >
    <div class="flex items-center gap-2">
      <Code2 class="h-4 w-4 shrink-0" style="color: var(--ord-primary);" />
      <h2
        class="text-[14px] font-semibold leading-5"
        style="color: var(--ord-on-surface);"
      >
        Snippets
      </h2>
    </div>

    <div class="flex items-center gap-1">
      <button
        type="button"
        class="ord-btn-primary inline-flex items-center gap-1 rounded-[8px] px-2.5 py-1 text-[11px]"
        title="Tambah snippet"
        onclick={onAddSnippet}
      >
        <Plus class="h-3.5 w-3.5" />
        <span>Tambah</span>
      </button>

      <button
        type="button"
        aria-label="Tutup panel snippets"
        class="inline-flex h-7 w-7 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-on-surface)]"
        style="color: var(--ord-on-surface-variant);"
        onclick={onClose}
      >
        <X class="h-3.5 w-3.5" />
      </button>
    </div>
  </div>

  <div class="flex min-h-0 flex-1 flex-col gap-3 overflow-y-auto p-3">
    <div class="relative flex items-center">
      <Search
        class="pointer-events-none absolute left-2.5 h-3.5 w-3.5"
        style="color: var(--ord-on-surface-variant);"
      />
      <input
        type="search"
        bind:value={query}
        placeholder="Cari snippet..."
        class="ord-input w-full py-1.5 pr-2.5 pl-8 text-[13px]"
      />
    </div>

    <div class="flex flex-col gap-2">
      {#each filtered as s (s.id)}
        <div
          class="flex flex-col gap-2 rounded-[12px] border p-3"
          style="background-color: var(--ord-container-low); border-color: var(--ord-outline-variant);"
        >
          <div class="flex items-center justify-between gap-2">
            <span
              class="truncate text-[14px] font-semibold leading-5"
              style="color: var(--ord-on-surface);"
            >
              {s.name}
            </span>

            <div class="flex shrink-0 items-center gap-1">
              <button
                type="button"
                disabled={!sessionsStore.activeSessionId}
                class="ord-btn-primary inline-flex items-center gap-1 px-2.5 py-0.5 text-[11px] disabled:opacity-40"
                title={sessionsStore.activeSessionId
                  ? s.auto_execute
                    ? "Jalankan di terminal aktif"
                    : "Tempel ke terminal aktif"
                  : "Buka tab terminal terlebih dahulu"}
                onclick={() => runInTerminal(s)}
              >
                <Play class="h-3 w-3" />
                <span>Run</span>
              </button>

              <button
                type="button"
                aria-label="Salin snippet"
                title="Salin perintah"
                class="inline-flex h-6 w-6 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-card)] hover:text-[var(--ord-on-surface)]"
                style="color: var(--ord-on-surface-variant);"
                onclick={() => copySnippet(s)}
              >
                {#if copiedId === s.id}
                  <Check class="h-3 w-3" style="color: var(--ord-success);" />
                {:else}
                  <Copy class="h-3 w-3" />
                {/if}
              </button>

              <button
                type="button"
                aria-label="Edit snippet"
                title="Edit snippet"
                class="inline-flex h-6 w-6 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-card)] hover:text-[var(--ord-on-surface)]"
                style="color: var(--ord-on-surface-variant);"
                onclick={() => onEditSnippet(s)}
              >
                <Pencil class="h-3 w-3" />
              </button>
            </div>
          </div>

          <code
            class="ord-mono truncate rounded-[8px] border px-2 py-1 text-xs"
            style="background-color: var(--ord-card); border-color: var(--ord-outline-variant); color: var(--ord-on-surface-variant);"
          >
            {s.command}
          </code>
        </div>
      {/each}
    </div>
  </div>
</aside>
