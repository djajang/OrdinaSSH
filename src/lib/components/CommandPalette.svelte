<script lang="ts">
  import { onMount } from "svelte";
  import { Search, Server, Terminal, Code2, Columns2, FolderSync } from "@lucide/svelte";
  import { vaultStore } from "../stores/vault.svelte";
  import { sessionsStore } from "../stores/sessions.svelte";
  import type { Host, Snippet, SplitDirection } from "../types";

  interface Props {
    splitDirection?: SplitDirection | null;
    onClose: () => void;
    onExecuted?: () => void;
  }

  let { splitDirection = null, onClose, onExecuted }: Props = $props();

  let query = $state("");
  let inputEl: HTMLInputElement | undefined = $state();
  let selectedIdx = $state(0);

  type PaletteItem =
    | { kind: "local"; id: string; title: string; subtitle: string }
    | { kind: "host"; id: string; title: string; subtitle: string; host: Host }
    | { kind: "sftp"; id: string; title: string; subtitle: string; host: Host }
    | {
        kind: "snippet";
        id: string;
        title: string;
        subtitle: string;
        snippet: Snippet;
      };

  const items = $derived.by<PaletteItem[]>(() => {
    const q = query.trim().toLowerCase();
    const list: PaletteItem[] = [];

    if (!q || "local terminal shell bash".includes(q)) {
      list.push({
        kind: "local",
        id: "__local__",
        title: splitDirection
          ? `Split ${splitDirection === "horizontal" ? "Kanan" : "Bawah"}: Local Shell`
          : "Buka Local Shell",
        subtitle: "Shell lokal sistem ($SHELL)",
      });
    }

    for (const h of vaultStore.hosts) {
      const hay =
        `${h.label} ${h.hostname} ${h.username} ${h.tags.join(" ")}`.toLowerCase();
      if (!q || hay.includes(q)) {
        list.push({
          kind: "host",
          id: h.id,
          title: h.label,
          subtitle: `${h.username}@${h.hostname}:${h.port}`,
          host: h,
        });
      }
      if (!splitDirection) {
        const sftpHay = `sftp file transfer ${hay}`;
        if (!q || sftpHay.includes(q)) {
          list.push({
            kind: "sftp",
            id: `sftp-${h.id}`,
            title: `SFTP: ${h.label}`,
            subtitle: `${h.username}@${h.hostname}:${h.port}`,
            host: h,
          });
        }
      }
    }

    if (
      !splitDirection &&
      sessionsStore.activeSessionId &&
      sessionsStore.activeSession?.kind !== "sftp"
    ) {
      for (const s of vaultStore.snippets) {
        const folderPrefix = (s.folder ?? "").trim();
        const hay =
          `${folderPrefix} ${s.name} ${s.command} ${s.tags.join(" ")}`.toLowerCase();
        if (!q || hay.includes(q)) {
          list.push({
            kind: "snippet",
            id: s.id,
            title: folderPrefix ? `${folderPrefix} / ${s.name}` : s.name,
            subtitle: s.command,
            snippet: s,
          });
        }
      }
    }

    return list;
  });

  $effect(() => {
    void query;
    selectedIdx = 0;
  });

  onMount(() => {
    inputEl?.focus();
  });

  function execute(item: PaletteItem) {
    if (item.kind === "local") {
      if (splitDirection) {
        sessionsStore.splitActivePane(splitDirection, { kind: "local" });
      } else {
        sessionsStore.openLocalTab();
      }
    } else if (item.kind === "host") {
      if (splitDirection) {
        sessionsStore.splitActivePane(splitDirection, {
          kind: "ssh",
          host: item.host,
        });
      } else {
        sessionsStore.openSshTab(item.host);
      }
    } else if (item.kind === "sftp") {
      sessionsStore.openSftpTab(item.host);
    } else if (item.kind === "snippet") {
      const payload = item.snippet.auto_execute
        ? `${item.snippet.command}\r`
        : item.snippet.command;
      sessionsStore.sendToActiveTerminal(payload);
    }
    onExecuted?.();
    onClose();
  }

  function handleKeydown(e: KeyboardEvent) {
    if (e.key === "Escape") {
      onClose();
    } else if (e.key === "ArrowDown") {
      e.preventDefault();
      if (items.length > 0) selectedIdx = (selectedIdx + 1) % items.length;
    } else if (e.key === "ArrowUp") {
      e.preventDefault();
      if (items.length > 0)
        selectedIdx = (selectedIdx - 1 + items.length) % items.length;
    } else if (e.key === "Enter") {
      e.preventDefault();
      const target = items[selectedIdx];
      if (target) execute(target);
    }
  }
</script>

<!-- svelte-ignore a11y_click_events_have_key_events -->
<!-- svelte-ignore a11y_no_static_element_interactions -->
<div
  class="fixed inset-0 z-50 flex items-start justify-center pt-[12vh]"
  style="background-color: var(--ord-scrim);"
  onclick={onClose}
>
  <div
    class="w-full max-w-xl overflow-hidden rounded-[20px] border"
    style="background-color: var(--ord-card); border-color: var(--ord-outline-variant); box-shadow: var(--ord-shadow-pop);"
    onclick={(e) => e.stopPropagation()}
  >
    <div
      class="flex items-center gap-2.5 border-b px-4 py-3.5"
      style="border-color: var(--ord-outline-variant);"
    >
      {#if splitDirection}
        <Columns2 class="h-4 w-4" style="color: var(--ord-primary);" />
      {:else}
        <Search class="h-4 w-4" style="color: var(--ord-outline);" />
      {/if}
      <input
        bind:this={inputEl}
        bind:value={query}
        placeholder={splitDirection
          ? `Pilih host atau local shell untuk split ${splitDirection === "horizontal" ? "kanan" : "bawah"}...`
          : "Cari host, local shell, atau snippet..."}
        class="w-full bg-transparent text-sm outline-none placeholder:text-[var(--ord-outline)]"
        style="color: var(--ord-on-surface);"
        onkeydown={handleKeydown}
      />
      <kbd
        class="ord-mono rounded-full border px-2 py-0.5 text-[10px]"
        style="background-color: var(--ord-container-low); border-color: var(--ord-outline-variant); color: var(--ord-outline);"
      >
        ESC
      </kbd>
    </div>

    <div class="max-h-80 overflow-y-auto p-2">
      {#if items.length === 0}
        <div class="py-8 text-center text-xs" style="color: var(--ord-outline);">
          Tidak ada host atau perintah yang cocok.
        </div>
      {:else}
        {#each items as item, idx (item.id)}
          <button
            type="button"
            class="flex w-full items-center gap-3 rounded-[12px] px-3 py-2 text-left transition-colors"
            style={idx === selectedIdx
              ? "background-color: var(--ord-primary-tint);"
              : "background-color: transparent;"}
            onmouseenter={() => (selectedIdx = idx)}
            onclick={() => execute(item)}
          >
            {#if item.kind === "local"}
              <Terminal class="h-4 w-4 shrink-0" style="color: var(--ord-success);" />
            {:else if item.kind === "host"}
              <Server class="h-4 w-4 shrink-0" color={item.host.color} />
            {:else if item.kind === "sftp"}
              <FolderSync class="h-4 w-4 shrink-0" style="color: var(--ord-primary);" />
            {:else}
              <Code2 class="h-4 w-4 shrink-0" style="color: var(--ord-primary);" />
            {/if}

            <div class="min-w-0 flex-1">
              <div
                class="truncate text-xs font-semibold"
                style="color: var(--ord-on-surface);"
              >
                {item.title}
              </div>
              <div
                class="ord-mono truncate text-[11px]"
                style="color: var(--ord-on-surface-variant);"
              >
                {item.subtitle}
              </div>
            </div>

            <span
              class="ord-mono rounded-full px-2 py-0.5 text-[10px] font-medium"
              style="background-color: var(--ord-container-low); color: var(--ord-on-surface-variant);"
            >
              {item.kind}
            </span>
          </button>
        {/each}
      {/if}
    </div>
  </div>
</div>
