<script lang="ts">
  import { onMount } from "svelte";
  import { Download, X, CheckSquare, Square } from "@lucide/svelte";
  import { api } from "../api/tauri";
  import { vaultStore } from "../stores/vault.svelte";
  import type { ImportedSshHost } from "../types";

  interface Props {
    onClose: () => void;
  }

  let { onClose }: Props = $props();

  let discovered = $state<ImportedSshHost[]>([]);
  let selected = $state<Record<string, boolean>>({});
  let loading = $state(true);
  let importing = $state(false);
  let error = $state<string | null>(null);

  onMount(async () => {
    try {
      discovered = await api.parseSshConfig();
      const map: Record<string, boolean> = {};
      for (const h of discovered) {
        map[h.alias] = true;
      }
      selected = map;
    } catch (err) {
      error = typeof err === "string" ? err : String(err);
    } finally {
      loading = false;
    }
  });

  async function importSelected() {
    importing = true;
    error = null;
    try {
      const keyMap = new Map<string, string>();
      for (const k of vaultStore.sshKeys) {
        if (k.source_path) keyMap.set(k.source_path, k.id);
      }

      for (const h of discovered) {
        if (!selected[h.alias]) continue;

        let keyId: string | null = null;
        let authType: "agent" | "key" = "agent";

        if (h.identity_file) {
          if (keyMap.has(h.identity_file)) {
            keyId = keyMap.get(h.identity_file)!;
            authType = "key";
          } else {
            try {
              const filename =
                h.identity_file.split("/").pop() || "Imported Key";
              const savedKey = await vaultStore.saveSshKey({
                name: filename,
                source_path: h.identity_file,
              });
              keyMap.set(h.identity_file, savedKey.id);
              keyId = savedKey.id;
              authType = "key";
            } catch {
              authType = "agent";
            }
          }
        }

        await vaultStore.saveHost({
          group_id: null,
          label: h.alias,
          hostname: h.hostname,
          port: h.port,
          username: h.username,
          auth_type: authType,
          key_id: keyId,
          tags: ["ssh-config"],
          color: "#4F46E5",
          keepalive_secs: 30,
          startup_command: "",
        });
      }
      onClose();
    } catch (err) {
      error = typeof err === "string" ? err : String(err);
    } finally {
      importing = false;
    }
  }

  const selectedCount = $derived(
    discovered.filter((h) => selected[h.alias]).length,
  );
</script>

<!-- svelte-ignore a11y_click_events_have_key_events -->
<!-- svelte-ignore a11y_no_static_element_interactions -->
<div
  class="fixed inset-0 z-50 flex items-center justify-center p-6"
  style="background-color: var(--ord-scrim);"
  onclick={onClose}
>
  <div
    class="flex max-h-[85vh] w-full max-w-lg flex-col rounded-[20px] border p-6"
    style="background-color: var(--ord-card); border-color: var(--ord-outline-variant); box-shadow: var(--ord-shadow-pop);"
    onclick={(e) => e.stopPropagation()}
  >
    <div
      class="mb-4 flex items-center justify-between border-b pb-3"
      style="border-color: var(--ord-outline-variant);"
    >
      <div class="flex items-center gap-2">
        <Download class="h-4 w-4" style="color: var(--ord-primary);" />
        <h2 class="ord-display text-lg font-bold" style="color: var(--ord-on-surface);">
          Import dari ~/.ssh/config
        </h2>
      </div>
      <button
        type="button"
        class="rounded-full p-1.5 hover:bg-[var(--ord-container-low)]"
        style="color: var(--ord-on-surface-variant);"
        onclick={onClose}
      >
        <X class="h-4 w-4" />
      </button>
    </div>

    {#if loading}
      <div class="py-10 text-center text-xs" style="color: var(--ord-on-surface-variant);">
        Memindai ~/.ssh/config...
      </div>
    {:else if discovered.length === 0}
      <div
        class="rounded-[14px] border p-6 text-center text-xs"
        style="background-color: var(--ord-container-low); border-color: var(--ord-outline-variant); color: var(--ord-on-surface-variant);"
      >
        Tidak ada host ditemukan di <code class="ord-mono">~/.ssh/config</code>.
      </div>
    {:else}
      <div class="min-h-0 flex-1 space-y-1.5 overflow-y-auto pr-1">
        {#each discovered as h (h.alias)}
          <button
            type="button"
            class="flex w-full items-center gap-3 rounded-[12px] border px-3 py-2.5 text-left transition-colors"
            style={selected[h.alias]
              ? "background-color: var(--ord-primary-tint); border-color: var(--ord-primary);"
              : "background-color: var(--ord-container-low); border-color: var(--ord-outline-variant);"}
            onclick={() => (selected[h.alias] = !selected[h.alias])}
          >
            {#if selected[h.alias]}
              <CheckSquare class="h-4 w-4 shrink-0" style="color: var(--ord-primary);" />
            {:else}
              <Square class="h-4 w-4 shrink-0" style="color: var(--ord-outline);" />
            {/if}
            <div class="min-w-0 flex-1">
              <div class="truncate text-xs font-semibold" style="color: var(--ord-on-surface);">
                {h.alias}
              </div>
              <div class="ord-mono truncate text-[11px]" style="color: var(--ord-on-surface-variant);">
                {h.username}@{h.hostname}:{h.port}
                {#if h.identity_file}
                  <span style="color: var(--ord-secondary);"> · {h.identity_file.split("/").pop()}</span>
                {/if}
              </div>
            </div>
          </button>
        {/each}
      </div>
    {/if}

    {#if error}
      <div
        class="mt-3 rounded-[12px] border px-3 py-2 text-xs"
        style="background-color: var(--ord-error-bg); border-color: var(--ord-error-border); color: var(--ord-error);"
      >
        {error}
      </div>
    {/if}

    <div
      class="mt-4 flex justify-end gap-2 border-t pt-3.5 text-xs"
      style="border-color: var(--ord-outline-variant);"
    >
      <button type="button" class="ord-btn-secondary px-4 py-2" onclick={onClose}>
        Tutup
      </button>
      {#if discovered.length > 0}
        <button
          type="button"
          disabled={importing || selectedCount === 0}
          class="ord-btn-primary px-5 py-2 disabled:opacity-50"
          onclick={importSelected}
        >
          {importing ? "Mengimpor..." : `Import ${selectedCount} Host`}
        </button>
      {/if}
    </div>
  </div>
</div>
