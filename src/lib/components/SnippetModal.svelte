<script lang="ts">
  import { untrack } from "svelte";
  import { Code2, X, Trash2, Check } from "@lucide/svelte";
  import type { Snippet } from "../types";
  import { vaultStore } from "../stores/vault.svelte";
  import CustomSelect, { type SelectOption } from "./CustomSelect.svelte";

  interface Props {
    snippet?: Snippet | null;
    defaultFolder?: string;
    onClose: () => void;
  }

  let { snippet = null, defaultFolder = "", onClose }: Props = $props();

  const initial = untrack(() => snippet);
  const initialFolder = untrack(() => (snippet?.folder ?? defaultFolder ?? "").trim());

  let name = $state(initial?.name ?? "");
  let command = $state(initial?.command ?? "");
  let description = $state(initial?.description ?? "");
  let selectedFolder = $state(initialFolder);
  let customNewFolder = $state("");
  let autoExecute = $state(initial?.auto_execute ?? true);
  let saving = $state(false);
  let error = $state<string | null>(null);

  const NEW_FOLDER_SENTINEL = "__create_new_folder__";

  const folderOptions = $derived.by<SelectOption[]>(() => {
    const folders = [...vaultStore.allSnippetFolders];
    if (
      initialFolder &&
      !folders.some((f) => f.toLowerCase() === initialFolder.toLowerCase())
    ) {
      folders.push(initialFolder);
    }
    return [
      { value: "", label: "Tanpa folder" },
      ...folders.map((f) => ({ value: f, label: f })),
      { value: NEW_FOLDER_SENTINEL, label: "+ Buat folder baru..." },
    ];
  });

  async function handleSubmit(e: SubmitEvent) {
    e.preventDefault();
    error = null;
    if (!name.trim()) {
      error = "Nama snippet wajib diisi.";
      return;
    }
    if (!command.trim()) {
      error = "Perintah snippet wajib diisi.";
      return;
    }
    const finalFolder =
      selectedFolder === NEW_FOLDER_SENTINEL
        ? customNewFolder.trim()
        : selectedFolder.trim();

    if (selectedFolder === NEW_FOLDER_SENTINEL && !finalFolder) {
      error = "Nama folder baru wajib diisi (atau pilih 'Tanpa folder').";
      return;
    }

    saving = true;
    try {
      await vaultStore.saveSnippet({
        id: snippet?.id ?? null,
        name: name.trim(),
        command,
        description: description.trim(),
        folder: finalFolder,
        tags: snippet?.tags ?? [],
        auto_execute: autoExecute,
      });
      onClose();
    } catch (err) {
      error = typeof err === "string" ? err : String(err);
    } finally {
      saving = false;
    }
  }

  async function handleDelete() {
    if (!snippet) return;
    await vaultStore.deleteSnippet(snippet.id);
    onClose();
  }
</script>

<!-- svelte-ignore a11y_click_events_have_key_events -->
<!-- svelte-ignore a11y_no_static_element_interactions -->
<div
  class="fixed inset-0 z-50 flex items-center justify-center p-6"
  style="background-color: var(--ord-scrim);"
  onclick={onClose}
>
  <div
    role="dialog"
    tabindex="-1"
    aria-modal="true"
    aria-labelledby="modal-snippet-title"
    class="flex w-full max-w-lg flex-col gap-4 rounded-[20px] border p-6"
    style="background-color: var(--ord-card); border-color: var(--ord-outline-variant); box-shadow: var(--ord-shadow-pop);"
    onclick={(e) => e.stopPropagation()}
  >
    <header
      class="flex items-center justify-between gap-3 border-b pb-3"
      style="border-color: var(--ord-outline-variant);"
    >
      <div class="flex items-center gap-2">
        <Code2 class="h-4 w-4 shrink-0" style="color: var(--ord-primary);" />
        <h1
          id="modal-snippet-title"
          class="ord-display text-[20px] font-semibold leading-7"
          style="color: var(--ord-on-surface);"
        >
          {snippet ? "Edit Snippet" : "Tambah Snippet"}
        </h1>
      </div>
      <button
        type="button"
        aria-label="Tutup dialog"
        class="inline-flex h-8 w-8 shrink-0 items-center justify-center rounded-full transition-colors hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-on-surface)]"
        style="color: var(--ord-on-surface-variant);"
        onclick={onClose}
      >
        <X class="h-4 w-4" />
      </button>
    </header>

    <form onsubmit={handleSubmit} class="flex flex-col gap-3.5 text-[13px]">
      <div class="grid grid-cols-1 gap-3 sm:grid-cols-2">
        <label class="flex w-full flex-col gap-1">
          <span class="text-xs font-medium" style="color: var(--ord-on-surface);">
            Nama Snippet *
          </span>
          <input
            type="text"
            bind:value={name}
            required
            placeholder="mis. Restart Nginx"
            class="ord-input-pill w-full px-4 py-2 text-[13px]"
          />
        </label>

        <div class="flex w-full flex-col gap-1">
          <span class="text-xs font-medium" style="color: var(--ord-on-surface);">
            Folder / Grup
          </span>
          <CustomSelect
            value={selectedFolder}
            options={folderOptions}
            placeholder="Tanpa folder"
            onchange={(val) => (selectedFolder = val)}
          />
        </div>
      </div>

      {#if selectedFolder === NEW_FOLDER_SENTINEL}
        <label class="flex w-full flex-col gap-1">
          <span class="text-xs font-medium" style="color: var(--ord-on-surface);">
            Nama Folder Baru *
          </span>
          <input
            type="text"
            bind:value={customNewFolder}
            placeholder="mis. Docker, Nginx, Database..."
            class="ord-input-pill w-full px-4 py-2 text-[13px]"
          />
        </label>
      {/if}

      <label class="flex w-full flex-col gap-1">
        <div class="flex items-center justify-between gap-2">
          <span class="text-xs font-medium" style="color: var(--ord-on-surface);">
            Perintah (Command) *
          </span>
          <span class="text-[11px] font-medium" style="color: var(--ord-on-surface-variant);">
            Otomatis dijalankan saat klik Run
          </span>
        </div>
        <textarea
          rows="4"
          bind:value={command}
          required
          placeholder="docker ps --format 'table &#123;&#123;.Names&#125;&#125;\t&#123;&#123;.Status&#125;&#125;'"
          class="ord-input ord-mono w-full rounded-[12px] px-4 py-3 text-[13px]"
        ></textarea>
      </label>

      <label class="flex w-full flex-col gap-1">
        <span class="text-xs font-medium" style="color: var(--ord-on-surface);">
          Deskripsi (opsional)
        </span>
        <input
          type="text"
          bind:value={description}
          placeholder="Catatan singkat kegunaan perintah ini..."
          class="ord-input-pill w-full px-4 py-2 text-[13px]"
        />
      </label>

      <label class="flex cursor-pointer items-center gap-2">
        <input
          type="checkbox"
          bind:checked={autoExecute}
          class="h-4 w-4 rounded accent-[#3525CD]"
        />
        <span class="text-[13px]" style="color: var(--ord-on-surface);">
          Kirim tombol Enter otomatis setelah ditempel ke terminal
        </span>
      </label>

      {#if error}
        <div
          class="rounded-[12px] border px-3 py-2 text-xs"
          style="background-color: var(--ord-error-bg); border-color: var(--ord-error-border); color: var(--ord-on-error-container);"
        >
          {error}
        </div>
      {/if}

      <div
        class="flex items-center justify-between gap-3 border-t pt-3"
        style="border-color: var(--ord-outline-variant);"
      >
        {#if snippet}
          <button
            type="button"
            class="inline-flex items-center gap-1.5 rounded-full px-3.5 py-2 text-xs font-medium transition-opacity hover:opacity-90"
            style="background-color: var(--ord-error-bg); color: var(--ord-on-error-container);"
            onclick={handleDelete}
          >
            <Trash2 class="h-3.5 w-3.5" />
            <span>Hapus</span>
          </button>
        {:else}
          <span></span>
        {/if}

        <button
          type="submit"
          disabled={saving}
          class="ord-btn-primary inline-flex items-center gap-1.5 px-6 py-2 text-[13px] disabled:opacity-50"
        >
          <Check class="h-4 w-4" />
          <span>{saving ? "Menyimpan..." : "Simpan Snippet"}</span>
        </button>
      </div>
    </form>
  </div>
</div>
