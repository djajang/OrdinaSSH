<script lang="ts">
  import { tick } from "svelte";
  import {
    Code2,
    Plus,
    FolderPlus,
    Folder,
    ChevronDown,
    ChevronRight,
    Pencil,
    Trash2,
    Play,
    ClipboardPaste,
    Search,
  } from "@lucide/svelte";
  import { vaultStore } from "../stores/vault.svelte";
  import { sessionsStore } from "../stores/sessions.svelte";
  import type { Snippet } from "../types";
  import CustomSelect, { type SelectOption } from "./CustomSelect.svelte";

  interface Props {
    onRunInTerminal?: () => void;
  }

  let { onRunInTerminal }: Props = $props();

  let search = $state("");
  let editing = $state<Snippet | null>(null);
  let formOpen = $state(false);
  let collapsedFolders = $state<Record<string, boolean>>({});

  let addingFolder = $state(false);
  let newFolderInput = $state("");

  let name = $state("");
  let command = $state("");
  let description = $state("");
  let selectedFolder = $state("");
  let customNewFolder = $state("");
  let tagsInput = $state("");
  let autoExecute = $state(true);

  const NEW_FOLDER_SENTINEL = "__create_new_folder__";

  const folderOptions = $derived<SelectOption[]>([
    { value: "", label: "Tanpa folder" },
    ...vaultStore.allSnippetFolders.map((f) => ({ value: f, label: f })),
    { value: NEW_FOLDER_SENTINEL, label: "+ Buat folder baru..." },
  ]);

  const q = $derived(search.trim().toLowerCase());

  function matchesSnippet(s: Snippet): boolean {
    if (!q) return true;
    return `${s.folder ?? ""} ${s.name} ${s.command} ${s.description} ${s.tags.join(" ")}`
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

  function toggleFolder(folderName: string) {
    const key = folderName.toLowerCase();
    collapsedFolders = { ...collapsedFolders, [key]: !collapsedFolders[key] };
  }

  async function submitNewFolder(e: SubmitEvent) {
    e.preventDefault();
    const clean = newFolderInput.trim();
    if (!clean) return;
    await vaultStore.addSnippetFolder(clean);
    newFolderInput = "";
    addingFolder = false;
  }

  function openNew(presetFolder = "") {
    editing = null;
    name = "";
    command = "";
    description = "";
    selectedFolder = presetFolder;
    customNewFolder = "";
    tagsInput = "";
    autoExecute = true;
    formOpen = true;
  }

  function openEdit(s: Snippet) {
    editing = s;
    name = s.name;
    command = s.command;
    description = s.description;
    selectedFolder = (s.folder ?? "").trim();
    customNewFolder = "";
    tagsInput = s.tags.join(", ");
    autoExecute = s.auto_execute;
    formOpen = true;
  }

  async function save(e: SubmitEvent) {
    e.preventDefault();
    if (!name.trim() || !command.trim()) return;
    const finalFolder =
      selectedFolder === NEW_FOLDER_SENTINEL
        ? customNewFolder.trim()
        : selectedFolder.trim();
    const tags = tagsInput
      .split(",")
      .map((t) => t.trim())
      .filter(Boolean);
    await vaultStore.saveSnippet({
      id: editing?.id ?? null,
      name: name.trim(),
      command,
      description: description.trim(),
      folder: finalFolder,
      tags,
      auto_execute: autoExecute,
    });
    formOpen = false;
  }

  let renamingFolder = $state<string | null>(null);
  let renameFolderValue = $state("");
  let renameInputEl: HTMLInputElement | undefined = $state();

  async function startRenameFolder(folderName: string) {
    renamingFolder = folderName;
    renameFolderValue = folderName;
    await tick();
    renameInputEl?.focus();
    renameInputEl?.select();
  }

  async function commitRenameFolder() {
    const oldName = renamingFolder;
    if (!oldName) return;
    const next = renameFolderValue.trim();
    renamingFolder = null;
    if (next && next !== oldName) {
      await vaultStore.renameSnippetFolder(oldName, next);
    }
  }

  function runSnippet(s: Snippet, execute: boolean) {
    if (sessionsStore.tabs.length === 0) return;
    if (!sessionsStore.activeTabId) {
      sessionsStore.setActiveTab(sessionsStore.tabs[0].id);
    }
    onRunInTerminal?.();
    setTimeout(() => {
      sessionsStore.sendToActiveTerminal(execute ? `${s.command}\r` : s.command);
    }, 30);
  }
</script>

{#snippet snippetRow(s: Snippet)}
  <div
    class="flex flex-col gap-2.5 px-4 py-4 transition-colors hover:bg-[var(--ord-container-low)]"
    style="border-color: var(--ord-outline-variant);"
  >
    <div class="flex items-start justify-between gap-3">
      <div class="min-w-0 flex-1">
        <div class="flex flex-wrap items-center gap-2">
          <Code2 class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-primary);" />
          <span class="text-xs font-semibold" style="color: var(--ord-on-surface);">
            {s.name}
          </span>
          <span
            class="rounded-full px-2 py-0.5 text-[10px] font-medium"
            style={s.auto_execute
              ? "background-color: var(--ord-secondary-tint); color: var(--ord-secondary);"
              : "background-color: var(--ord-tertiary-tint); color: var(--ord-tertiary);"}
          >
            {s.auto_execute ? "Auto-Enter" : "Tempel saja"}
          </span>
          {#each s.tags as tag}
            <span class="text-[11px]" style="color: var(--ord-outline);">#{tag}</span>
          {/each}
        </div>
        {#if s.description}
          <p class="mt-0.5 text-xs" style="color: var(--ord-on-surface-variant);">
            {s.description}
          </p>
        {/if}
      </div>

      <div class="flex shrink-0 items-center gap-1">
        {#if sessionsStore.tabs.length > 0}
          <button
            type="button"
            class="ord-btn-primary flex items-center gap-1 px-2.5 py-1 text-[11px]"
            title="Jalankan di terminal aktif"
            onclick={() => runSnippet(s, true)}
          >
            <Play class="h-3 w-3" /> Jalankan
          </button>
          <button
            type="button"
            class="rounded-full p-1.5 hover:bg-[var(--ord-container)]"
            style="color: var(--ord-on-surface-variant);"
            title="Tempel ke terminal tanpa Enter"
            onclick={() => runSnippet(s, false)}
          >
            <ClipboardPaste class="h-3.5 w-3.5" />
          </button>
        {/if}
        <button
          type="button"
          class="rounded-full p-1.5 hover:bg-[var(--ord-container)]"
          style="color: var(--ord-on-surface-variant);"
          onclick={() => openEdit(s)}
        >
          <Pencil class="h-3.5 w-3.5" />
        </button>
        <button
          type="button"
          class="rounded-full p-1.5 hover:bg-[var(--ord-error-bg)] hover:text-[var(--ord-error)]"
          style="color: var(--ord-on-surface-variant);"
          onclick={() => vaultStore.deleteSnippet(s.id)}
        >
          <Trash2 class="h-3.5 w-3.5" />
        </button>
      </div>
    </div>

    <pre
      class="ord-mono overflow-x-auto rounded-[12px] border px-3 py-2 text-xs"
      style="background-color: var(--ord-surface); border-color: var(--ord-outline-variant); color: var(--ord-on-surface);"
    >{s.command}</pre>
  </div>
{/snippet}

<div class="flex h-full flex-col overflow-hidden" style="background-color: var(--ord-surface);">
  <div
    class="flex items-center justify-between border-b px-6 py-4"
    style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
  >
    <div>
      <h1 class="ord-display text-xl font-bold" style="color: var(--ord-on-surface);">
        Snippets
      </h1>
      <p class="text-xs" style="color: var(--ord-on-surface-variant);">
        Perintah shell siap pakai yang terorganisir per folder — tekan Ctrl+Shift+S di terminal untuk akses cepat.
      </p>
    </div>

    <div class="flex items-center gap-2">
      <div
        class="flex w-52 items-center gap-2 rounded-full border px-3 py-1.5"
        style="background-color: var(--ord-container-low); border-color: var(--ord-outline-variant);"
      >
        <Search class="h-3.5 w-3.5" style="color: var(--ord-outline);" />
        <input
          bind:value={search}
          placeholder="Cari snippet / folder..."
          class="w-full bg-transparent text-xs outline-none placeholder:text-[var(--ord-outline)]"
          style="color: var(--ord-on-surface);"
        />
      </div>

      <button
        type="button"
        class="ord-btn-secondary flex items-center gap-1.5 px-3 py-1.5 text-xs"
        onclick={() => (addingFolder = !addingFolder)}
      >
        <FolderPlus class="h-3.5 w-3.5" />
        Folder Baru
      </button>

      <button
        type="button"
        class="ord-btn-primary flex items-center gap-1.5 px-3.5 py-1.5 text-xs"
        onclick={() => openNew("")}
      >
        <Plus class="h-3.5 w-3.5" />
        Tambah Snippet
      </button>
    </div>
  </div>

  <div class="min-h-0 flex-1 overflow-y-auto p-6">
    <div class="mx-auto flex max-w-4xl flex-col gap-4">
      {#if addingFolder}
        <form
          onsubmit={submitNewFolder}
          class="flex items-center gap-2 rounded-[14px] border p-3.5 text-xs"
          style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
        >
          <Folder class="h-4 w-4 shrink-0" style="color: var(--ord-primary);" />
          <input
            type="text"
            bind:value={newFolderInput}
            placeholder="Nama folder baru (mis. Docker, Nginx, Database)..."
            class="ord-input flex-1 px-3 py-1.5"
          />
          <button
            type="button"
            class="ord-btn-secondary px-3 py-1.5"
            onclick={() => (addingFolder = false)}
          >
            Batal
          </button>
          <button type="submit" class="ord-btn-primary px-4 py-1.5">
            Buat Folder
          </button>
        </form>
      {/if}

      {#if formOpen}
        <form
          onsubmit={save}
          class="space-y-3.5 rounded-[16px] border p-5 text-xs"
          style="background-color: var(--ord-card); border-color: var(--ord-outline-strong); box-shadow: var(--ord-shadow-card);"
        >
          <h3 class="ord-display text-base font-bold" style="color: var(--ord-on-surface);">
            {editing ? "Ubah Snippet" : "Snippet Baru"}
          </h3>

          <div class="grid grid-cols-1 gap-3 md:grid-cols-3">
            <label class="block">
              <span class="mb-1 block font-medium" style="color: var(--ord-on-surface-variant);">
                Nama *
              </span>
              <input
                bind:value={name}
                placeholder="mis. Restart Nginx"
                required
                class="ord-input w-full px-3 py-2"
              />
            </label>

            <div class="block">
              <span class="mb-1 block font-medium" style="color: var(--ord-on-surface-variant);">
                Folder / Grup
              </span>
              <CustomSelect
                value={selectedFolder}
                options={folderOptions}
                onchange={(v) => (selectedFolder = v)}
              />
            </div>

            <label class="block">
              <span class="mb-1 block font-medium" style="color: var(--ord-on-surface-variant);">
                Tag (pisahkan dengan koma)
              </span>
              <input
                bind:value={tagsInput}
                placeholder="nginx, ops, logs"
                class="ord-input w-full px-3 py-2"
              />
            </label>
          </div>

          {#if selectedFolder === NEW_FOLDER_SENTINEL}
            <label class="block">
              <span class="mb-1 block font-medium" style="color: var(--ord-on-surface-variant);">
                Nama Folder Baru *
              </span>
              <input
                bind:value={customNewFolder}
                placeholder="mis. Docker, Nginx..."
                required
                class="ord-input w-full px-3 py-2"
              />
            </label>
          {/if}

          <label class="block">
            <span class="mb-1 block font-medium" style="color: var(--ord-on-surface-variant);">
              Perintah *
            </span>
            <textarea
              bind:value={command}
              rows="3"
              required
              placeholder="sudo systemctl restart nginx && sudo systemctl status nginx --no-pager"
              class="ord-input ord-mono w-full p-2.5 text-xs"
            ></textarea>
          </label>

          <label class="block">
            <span class="mb-1 block font-medium" style="color: var(--ord-on-surface-variant);">
              Deskripsi
            </span>
            <input
              bind:value={description}
              placeholder="Catatan singkat kegunaan perintah ini..."
              class="ord-input w-full px-3 py-2"
            />
          </label>

          <label class="flex cursor-pointer items-center gap-2" style="color: var(--ord-on-surface-variant);">
            <input
              type="checkbox"
              bind:checked={autoExecute}
              class="h-4 w-4 accent-[#4F46E5]"
            />
            Eksekusi langsung (tekan Enter otomatis saat dijalankan)
          </label>

          <div class="flex justify-end gap-2">
            <button
              type="button"
              class="ord-btn-secondary px-4 py-1.5"
              onclick={() => (formOpen = false)}
            >
              Batal
            </button>
            <button type="submit" class="ord-btn-primary px-4 py-1.5">
              {editing ? "Simpan Perubahan" : "Simpan Snippet"}
            </button>
          </div>
        </form>
      {/if}

      {#each vaultStore.allSnippetFolders as folderName (folderName)}
        {@const items = snippetsInFolder(folderName)}
        {@const collapsed = !!collapsedFolders[folderName.toLowerCase()] && !q}
        {#if !q || items.length > 0}
          <section
            class="overflow-hidden rounded-[16px] border"
            style="background-color: var(--ord-card); border-color: var(--ord-outline-variant); box-shadow: var(--ord-shadow-card);"
          >
            <div
              class="flex items-center justify-between border-b px-4 py-3"
              style="background-color: var(--ord-container-low); border-color: var(--ord-outline-variant);"
            >
              {#if renamingFolder === folderName}
                <div class="flex items-center gap-2">
                  <Folder class="h-4 w-4" style="color: var(--ord-primary);" />
                  <input
                    bind:this={renameInputEl}
                    type="text"
                    bind:value={renameFolderValue}
                    class="ord-input px-2.5 py-1 text-xs"
                    onblur={commitRenameFolder}
                    onkeydown={(e) => {
                      if (e.key === "Enter") commitRenameFolder();
                      if (e.key === "Escape") renamingFolder = null;
                    }}
                  />
                </div>
              {:else}
                <button
                  type="button"
                  class="flex items-center gap-2 text-left text-xs font-semibold"
                  style="color: var(--ord-on-surface);"
                  onclick={() => toggleFolder(folderName)}
                >
                  {#if collapsed}
                    <ChevronRight class="h-4 w-4" style="color: var(--ord-on-surface-variant);" />
                  {:else}
                    <ChevronDown class="h-4 w-4" style="color: var(--ord-on-surface-variant);" />
                  {/if}
                  <Folder class="h-4 w-4" style="color: var(--ord-primary);" />
                  <span>{folderName}</span>
                  <span
                    class="ord-mono rounded-full px-2 py-0.5 text-[10.5px]"
                    style="background-color: var(--ord-card); color: var(--ord-on-surface-variant);"
                  >
                    {items.length}
                  </span>
                </button>
              {/if}

              <div class="flex items-center gap-1">
                <button
                  type="button"
                  class="rounded-full p-1.5 hover:bg-[var(--ord-card)]"
                  style="color: var(--ord-on-surface-variant);"
                  title="Tambah snippet ke folder ini"
                  onclick={() => openNew(folderName)}
                >
                  <Plus class="h-3.5 w-3.5" />
                </button>
                <button
                  type="button"
                  class="rounded-full p-1.5 hover:bg-[var(--ord-card)]"
                  style="color: var(--ord-on-surface-variant);"
                  title="Ganti nama folder"
                  onclick={() => startRenameFolder(folderName)}
                >
                  <Pencil class="h-3.5 w-3.5" />
                </button>
                <button
                  type="button"
                  class="rounded-full p-1.5 hover:bg-[var(--ord-error-bg)] hover:text-[var(--ord-error)]"
                  style="color: var(--ord-on-surface-variant);"
                  title="Hapus folder"
                  onclick={() => vaultStore.deleteSnippetFolder(folderName)}
                >
                  <Trash2 class="h-3.5 w-3.5" />
                </button>
              </div>
            </div>

            {#if !collapsed}
              {#if items.length === 0}
                <div class="px-4 py-5 text-center text-xs" style="color: var(--ord-on-surface-variant);">
                  Folder masih kosong. Klik tombol <strong>+</strong> di kanan atas folder untuk menambah snippet.
                </div>
              {:else}
                <div class="divide-y" style="border-color: var(--ord-outline-variant);">
                  {#each items as s (s.id)}
                    {@render snippetRow(s)}
                  {/each}
                </div>
              {/if}
            {/if}
          </section>
        {/if}
      {/each}

      {#if ungroupedSnippets.length > 0}
        <section
          class="overflow-hidden rounded-[16px] border"
          style="background-color: var(--ord-card); border-color: var(--ord-outline-variant); box-shadow: var(--ord-shadow-card);"
        >
          {#if vaultStore.allSnippetFolders.length > 0}
            <div
              class="border-b px-4 py-2.5 text-[11px] font-semibold uppercase tracking-wider"
              style="background-color: var(--ord-container-low); border-color: var(--ord-outline-variant); color: var(--ord-on-surface-variant);"
            >
              Tanpa Folder ({ungroupedSnippets.length})
            </div>
          {/if}
          <div class="divide-y" style="border-color: var(--ord-outline-variant);">
            {#each ungroupedSnippets as s (s.id)}
              {@render snippetRow(s)}
            {/each}
          </div>
        </section>
      {/if}
    </div>
  </div>
</div>
