<script lang="ts">
  import { tick } from "svelte";
  import {
    Code2,
    Plus,
    FolderPlus,
    Folder,
    ChevronRight,
    ChevronDown,
    Search,
    Play,
    Copy,
    Check,
    Pencil,
    Trash2,
    X,
  } from "@lucide/svelte";
  import { api } from "../api/tauri";
  import { vaultStore } from "../stores/vault.svelte";
  import { sessionsStore } from "../stores/sessions.svelte";
  import type { Snippet } from "../types";

  interface Props {
    onClose: () => void;
    onAddSnippet: (defaultFolder?: string) => void;
    onEditSnippet: (snippet: Snippet) => void;
  }

  let { onClose, onAddSnippet, onEditSnippet }: Props = $props();

  let query = $state("");
  let copiedId = $state<string | null>(null);
  let collapsedFolders = $state<Record<string, boolean>>({});

  let addingFolder = $state(false);
  let newFolderName = $state("");
  let newFolderInputEl: HTMLInputElement | undefined = $state();

  let renamingFolder = $state<string | null>(null);
  let renameFolderValue = $state("");
  let renameFolderInputEl: HTMLInputElement | undefined = $state();

  const q = $derived(query.trim().toLowerCase());

  function matchesSnippet(s: Snippet): boolean {
    if (!q) return true;
    const folder = (s.folder ?? "").trim();
    return `${folder} ${s.name} ${s.command} ${s.description} ${s.tags.join(" ")}`
      .toLowerCase()
      .includes(q);
  }

  function snippetsInFolder(folderName: string): Snippet[] {
    const key = folderName.trim().toLowerCase();
    return vaultStore.snippets.filter(
      (s) => (s.folder ?? "").trim().toLowerCase() === key && matchesSnippet(s),
    );
  }

  const ungroupedSnippets = $derived(
    vaultStore.snippets.filter(
      (s) => !(s.folder ?? "").trim() && matchesSnippet(s),
    ),
  );

  const totalMatchingCount = $derived(
    vaultStore.snippets.filter(matchesSnippet).length,
  );

  function toggleFolder(folderName: string) {
    const key = folderName.toLowerCase();
    collapsedFolders = {
      ...collapsedFolders,
      [key]: !collapsedFolders[key],
    };
  }

  async function toggleAddingFolder() {
    addingFolder = !addingFolder;
    if (addingFolder) {
      newFolderName = "";
      await tick();
      newFolderInputEl?.focus();
    }
  }

  async function submitNewFolder(e: SubmitEvent) {
    e.preventDefault();
    const clean = newFolderName.trim();
    if (!clean) return;
    await vaultStore.addSnippetFolder(clean);
    newFolderName = "";
    addingFolder = false;
  }

  async function startRenameFolder(folderName: string) {
    renamingFolder = folderName;
    renameFolderValue = folderName;
    await tick();
    requestAnimationFrame(() => {
      renameFolderInputEl?.focus();
      renameFolderInputEl?.select();
    });
  }

  async function commitRenameFolder() {
    const oldName = renamingFolder;
    if (!oldName) return;
    const nextName = renameFolderValue.trim();
    renamingFolder = null;
    if (nextName && nextName !== oldName) {
      await vaultStore.renameSnippetFolder(oldName, nextName);
    }
  }

  function cancelRenameFolder() {
    renamingFolder = null;
  }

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

{#snippet snippetCard(s: Snippet)}
  <div
    class="flex flex-col gap-2 rounded-[12px] border p-3"
    style="background-color: var(--ord-container-low); border-color: var(--ord-outline-variant);"
  >
    <div class="flex items-center justify-between gap-2">
      <span
        class="truncate text-[13px] font-semibold leading-5"
        style="color: var(--ord-on-surface);"
        title={s.description || s.name}
      >
        {s.name}
      </span>

      <div class="flex shrink-0 items-center gap-1">
        <button
          type="button"
          disabled={!sessionsStore.activeSessionId ||
            sessionsStore.activeSession?.kind === "sftp"}
          class="ord-btn-primary inline-flex items-center gap-1 px-2.5 py-0.5 text-[11px] disabled:opacity-40"
          title={sessionsStore.activeSessionId &&
          sessionsStore.activeSession?.kind !== "sftp"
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
      title={s.command}
    >
      {s.command}
    </code>
  </div>
{/snippet}

<aside
  class="flex h-full w-76 shrink-0 flex-col border-l"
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
      <span
        class="ord-mono rounded-full px-1.5 py-0.5 text-[10.5px] font-medium"
        style="background-color: var(--ord-container-low); color: var(--ord-on-surface-variant);"
      >
        {vaultStore.snippets.length}
      </span>
    </div>

    <div class="flex items-center gap-1">
      <button
        type="button"
        aria-label="Buat folder grup snippet"
        title="Buat folder grup snippet"
        class="inline-flex h-7 w-7 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-on-surface)]"
        style={addingFolder
          ? "background-color: var(--ord-secondary-container); color: var(--ord-on-secondary-container);"
          : "color: var(--ord-on-surface-variant);"}
        onclick={toggleAddingFolder}
      >
        <FolderPlus class="h-3.5 w-3.5" />
      </button>

      <button
        type="button"
        class="ord-btn-primary inline-flex items-center gap-1 rounded-[8px] px-2.5 py-1 text-[11px]"
        title="Tambah snippet"
        onclick={() => onAddSnippet("")}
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
    <div class="flex flex-col gap-2">
      <div class="relative flex items-center">
        <Search
          class="pointer-events-none absolute left-2.5 h-3.5 w-3.5"
          style="color: var(--ord-on-surface-variant);"
        />
        <input
          type="search"
          bind:value={query}
          placeholder="Cari snippet atau folder..."
          class="ord-input w-full py-1.5 pr-2.5 pl-8 text-[13px]"
        />
      </div>

      {#if addingFolder}
        <form onsubmit={submitNewFolder} class="flex items-center gap-1.5">
          <input
            bind:this={newFolderInputEl}
            type="text"
            bind:value={newFolderName}
            placeholder="Nama folder snippet..."
            class="ord-input min-w-0 flex-1 px-2.5 py-1 text-xs"
            onkeydown={(e) => {
              if (e.key === "Escape") addingFolder = false;
            }}
          />
          <button
            type="submit"
            class="ord-btn-primary rounded-[8px] px-2.5 py-1 text-[11px]"
          >
            Tambah
          </button>
        </form>
      {/if}
    </div>

    <div class="flex flex-col gap-2">
      <!-- Collapsible Snippet Folders -->
      {#each vaultStore.allSnippetFolders as folderName (folderName)}
        {@const items = snippetsInFolder(folderName)}
        {@const collapsed = !!collapsedFolders[folderName.toLowerCase()] && !q}
        {#if !q || items.length > 0}
          <div class="flex flex-col gap-1.5">
            <div
              class="group flex items-center justify-between rounded-[8px] px-1.5 py-1 text-xs font-medium transition-colors hover:bg-[var(--ord-container-low)]"
              style="color: var(--ord-on-surface);"
            >
              {#if renamingFolder === folderName}
                <div class="flex min-w-0 flex-1 items-center gap-1.5 pr-1">
                  <Folder class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-primary);" />
                  <input
                    bind:this={renameFolderInputEl}
                    type="text"
                    bind:value={renameFolderValue}
                    class="ord-input min-w-0 flex-1 px-2 py-0.5 text-xs"
                    onblur={commitRenameFolder}
                    onkeydown={(e) => {
                      e.stopPropagation();
                      if (e.key === "Enter") {
                        e.preventDefault();
                        commitRenameFolder();
                      } else if (e.key === "Escape") {
                        e.preventDefault();
                        cancelRenameFolder();
                      }
                    }}
                  />
                </div>
              {:else}
                <button
                  type="button"
                  class="flex min-w-0 flex-1 items-center gap-1.5 text-left"
                  onclick={() => toggleFolder(folderName)}
                >
                  {#if collapsed}
                    <ChevronRight
                      class="h-3.5 w-3.5 shrink-0"
                      style="color: var(--ord-on-surface-variant);"
                    />
                  {:else}
                    <ChevronDown
                      class="h-3.5 w-3.5 shrink-0"
                      style="color: var(--ord-on-surface-variant);"
                    />
                  {/if}
                  <Folder class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-primary);" />
                  <span class="truncate font-semibold">{folderName}</span>
                </button>
              {/if}

              <div class="flex shrink-0 items-center gap-1">
                <div class="hidden items-center gap-0.5 group-hover:flex">
                  <button
                    type="button"
                    class="rounded-[6px] p-0.5 hover:bg-[var(--ord-container)]"
                    style="color: var(--ord-on-surface-variant);"
                    title="Tambah snippet ke folder ini"
                    onclick={() => onAddSnippet(folderName)}
                  >
                    <Plus class="h-3 w-3" />
                  </button>
                  <button
                    type="button"
                    class="rounded-[6px] p-0.5 hover:bg-[var(--ord-container)]"
                    style="color: var(--ord-on-surface-variant);"
                    title="Ganti nama folder"
                    onclick={() => startRenameFolder(folderName)}
                  >
                    <Pencil class="h-3 w-3" />
                  </button>
                  <button
                    type="button"
                    class="rounded-[6px] p-0.5 hover:bg-[var(--ord-error-bg)] hover:text-[var(--ord-on-error-container)]"
                    style="color: var(--ord-on-surface-variant);"
                    title="Hapus folder (snippet dipindah ke Tanpa Folder)"
                    onclick={() => vaultStore.deleteSnippetFolder(folderName)}
                  >
                    <Trash2 class="h-3 w-3" />
                  </button>
                </div>
                <span
                  class="ord-mono text-xs"
                  style="color: var(--ord-on-surface-variant);"
                >
                  {items.length}
                </span>
              </div>
            </div>

            {#if !collapsed}
              {#if items.length === 0}
                <div
                  class="ml-3 rounded-[10px] border border-dashed px-3 py-2 text-[11px]"
                  style="border-color: var(--ord-outline-variant); color: var(--ord-on-surface-variant);"
                >
                  Folder kosong — klik <strong>+</strong> untuk menambah snippet.
                </div>
              {:else}
                <div class="flex flex-col gap-2 pl-2.5">
                  {#each items as s (s.id)}
                    {@render snippetCard(s)}
                  {/each}
                </div>
              {/if}
            {/if}
          </div>
        {/if}
      {/each}

      <!-- Ungrouped Snippets -->
      {#if ungroupedSnippets.length > 0}
        <div class="flex flex-col gap-2">
          {#if vaultStore.allSnippetFolders.length > 0}
            <div class="px-1.5 pt-1">
              <span
                class="text-[10.5px] font-semibold uppercase tracking-wider"
                style="color: var(--ord-on-surface-variant);"
              >
                Tanpa Folder ({ungroupedSnippets.length})
              </span>
            </div>
          {/if}

          {#each ungroupedSnippets as s (s.id)}
            {@render snippetCard(s)}
          {/each}
        </div>
      {/if}

      {#if q && totalMatchingCount === 0}
        <div
          class="rounded-[12px] border border-dashed p-4 text-center text-xs"
          style="border-color: var(--ord-outline-variant); color: var(--ord-on-surface-variant);"
        >
          Tidak ada snippet yang cocok dengan "{query}".
        </div>
      {/if}
    </div>
  </div>
</aside>
