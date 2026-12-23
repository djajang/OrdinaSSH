<script lang="ts">
  import { onDestroy, onMount, untrack } from "svelte";
  import { FileCode2, Save, X, Check } from "@lucide/svelte";
  import { settingsStore } from "../stores/settings.svelte";

  interface Props {
    path: string;
    filename: string;
    sideLabel: string;
    initialContent: string;
    onSave: (content: string) => Promise<void>;
    onClose: () => void;
  }

  let {
    path,
    filename,
    sideLabel,
    initialContent,
    onSave,
    onClose,
  }: Props = $props();

  const startText = untrack(() => initialContent);

  let content = $state(startText);
  let savedBaseline = $state(startText);
  let saving = $state(false);
  let justSaved = $state(false);
  let savedTimer: ReturnType<typeof setTimeout> | null = null;
  let error = $state<string | null>(null);
  let confirmDiscard = $state(false);
  let textareaEl: HTMLTextAreaElement | undefined = $state();

  const encoder = new TextEncoder();
  const isDirty = $derived(content !== savedBaseline);
  const lineCount = $derived(content.split("\n").length);
  const byteSize = $derived(encoder.encode(content).length);

  function formatSize(bytes: number): string {
    if (bytes < 1024) return `${bytes} B`;
    if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
    return `${(bytes / (1024 * 1024)).toFixed(2)} MB`;
  }

  async function saveChanges(closeAfter = false) {
    if (saving) return;
    error = null;
    saving = true;
    try {
      await onSave(content);
      savedBaseline = content;
      confirmDiscard = false;
      if (closeAfter) {
        onClose();
        return;
      }
      justSaved = true;
      if (savedTimer) clearTimeout(savedTimer);
      savedTimer = setTimeout(() => {
        justSaved = false;
      }, 1600);
    } catch (err) {
      error = typeof err === "string" ? err : String(err);
    } finally {
      saving = false;
    }
  }

  function requestClose() {
    if (isDirty && !confirmDiscard) {
      confirmDiscard = true;
      return;
    }
    onClose();
  }

  function handleModalKeydown(e: KeyboardEvent) {
    if ((e.ctrlKey || e.metaKey) && !e.shiftKey && e.code === "KeyS") {
      e.preventDefault();
      e.stopPropagation();
      saveChanges(false);
      return;
    }
    if (e.key === "Escape") {
      e.preventDefault();
      e.stopPropagation();
      requestClose();
    }
  }

  function handleTextareaKeydown(e: KeyboardEvent) {
    // Allow Tab to insert 2 spaces instead of jumping focus away
    if (e.key === "Tab" && !e.ctrlKey && !e.metaKey && !e.altKey) {
      e.preventDefault();
      const el = textareaEl;
      if (!el) return;
      const start = el.selectionStart ?? 0;
      const end = el.selectionEnd ?? 0;
      content = `${content.slice(0, start)}  ${content.slice(end)}`;
      requestAnimationFrame(() => {
        el.selectionStart = start + 2;
        el.selectionEnd = start + 2;
      });
    }
  }

  onMount(() => {
    textareaEl?.focus();
  });

  onDestroy(() => {
    if (savedTimer) clearTimeout(savedTimer);
  });
</script>

<!-- svelte-ignore a11y_click_events_have_key_events -->
<!-- svelte-ignore a11y_no_static_element_interactions -->
<div
  class="fixed inset-0 z-50 flex items-center justify-center p-5"
  style="background-color: var(--ord-scrim);"
  onclick={requestClose}
  onkeydown={handleModalKeydown}
>
  <div
    role="dialog"
    tabindex="-1"
    aria-modal="true"
    aria-labelledby="sftp-editor-title"
    class="flex h-[84vh] w-full max-w-4xl flex-col overflow-hidden rounded-[20px] border outline-none"
    style="background-color: var(--ord-card); border-color: var(--ord-outline-variant); box-shadow: var(--ord-shadow-pop);"
    onclick={(e) => e.stopPropagation()}
  >
    <!-- Header -->
    <header
      class="flex shrink-0 items-center justify-between gap-3 border-b px-5 py-3.5"
      style="border-color: var(--ord-outline-variant);"
    >
      <div class="flex min-w-0 items-center gap-2.5">
        <FileCode2 class="h-4 w-4 shrink-0" style="color: var(--ord-primary);" />
        <div class="min-w-0">
          <div class="flex items-center gap-2">
            <h1
              id="sftp-editor-title"
              class="ord-display truncate text-[16px] font-semibold leading-6"
              style="color: var(--ord-on-surface);"
            >
              {filename}
            </h1>

            <span
              class="rounded-full px-2 py-0.5 text-[10.5px] font-medium"
              style="background-color: var(--ord-container-low); color: var(--ord-on-surface-variant);"
            >
              {sideLabel}
            </span>

            {#if isDirty}
              <span
                class="rounded-full px-2 py-0.5 text-[10.5px] font-semibold"
                style="background-color: var(--ord-warning-container); color: var(--ord-on-warning-container);"
              >
                Belum disimpan
              </span>
            {:else if justSaved}
              <span
                class="inline-flex items-center gap-1 rounded-full px-2 py-0.5 text-[10.5px] font-semibold"
                style="background-color: var(--ord-success-container); color: var(--ord-on-success-container);"
              >
                <Check class="h-3 w-3" />
                Tersimpan
              </span>
            {/if}
          </div>

          <p
            class="ord-mono truncate text-[11.5px]"
            style="color: var(--ord-on-surface-variant);"
            title={path}
          >
            {path}
          </p>
        </div>
      </div>

      <div class="flex shrink-0 items-center gap-2">
        <span
          class="ord-mono hidden text-[11px] sm:inline"
          style="color: var(--ord-on-surface-variant);"
        >
          {lineCount} baris · {formatSize(byteSize)}
        </span>

        <button
          type="button"
          aria-label="Tutup editor"
          class="inline-flex h-8 w-8 items-center justify-center rounded-full transition-colors hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-on-surface)]"
          style="color: var(--ord-on-surface-variant);"
          onclick={requestClose}
        >
          <X class="h-4 w-4" />
        </button>
      </div>
    </header>

    <!-- Unsaved changes confirmation strip -->
    {#if confirmDiscard}
      <div
        class="flex shrink-0 flex-wrap items-center justify-between gap-2 border-b px-5 py-2 text-xs"
        style="background-color: var(--ord-warning-container); border-color: var(--ord-outline-variant); color: var(--ord-on-warning-container);"
      >
        <span class="font-medium">
          Ada perubahan yang belum disimpan. Tutup tanpa menyimpan?
        </span>
        <div class="flex items-center gap-2">
          <button
            type="button"
            class="ord-btn-secondary px-3 py-1 text-xs"
            onclick={() => (confirmDiscard = false)}
          >
            Lanjut Edit
          </button>
          <button
            type="button"
            class="rounded-full px-3 py-1 text-xs font-semibold text-white"
            style="background-color: #BA1A1A;"
            onclick={onClose}
          >
            Buang Perubahan
          </button>
        </div>
      </div>
    {/if}

    {#if error}
      <div
        class="shrink-0 border-b px-5 py-2 text-xs"
        style="background-color: var(--ord-error-bg); border-color: var(--ord-error-border); color: var(--ord-on-error-container);"
      >
        {error}
      </div>
    {/if}

    <!-- Monospace Textarea Editor -->
    <div class="flex min-h-0 flex-1 flex-col p-4" style="background-color: var(--ord-surface);">
      <textarea
        bind:this={textareaEl}
        bind:value={content}
        spellcheck="false"
        autocapitalize="off"
        autocomplete="off"
        onkeydown={handleTextareaKeydown}
        class="min-h-0 flex-1 resize-none rounded-[12px] border p-4 text-[13px] leading-5 outline-none focus:border-[var(--ord-primary)]"
        style={`background-color: var(--ord-card); border-color: var(--ord-outline-variant); color: var(--ord-on-surface); font-family: "${settingsStore.terminal.fontFamily}", "Source Code Pro", monospace;`}
      ></textarea>
    </div>

    <!-- Footer Actions -->
    <footer
      class="flex shrink-0 items-center justify-between gap-3 border-t px-5 py-3 text-xs"
      style="border-color: var(--ord-outline-variant);"
    >
      <span style="color: var(--ord-on-surface-variant);">
        Tekan <kbd class="ord-mono rounded border px-1.5 py-0.5 text-[10.5px]" style="border-color: var(--ord-outline-variant);">Ctrl+S</kbd> untuk simpan cepat tanpa menutup editor.
      </span>

      <div class="flex items-center gap-2">
        <button
          type="button"
          class="ord-btn-secondary px-4 py-2 text-xs"
          onclick={requestClose}
        >
          Tutup
        </button>

        <button
          type="button"
          disabled={saving || !isDirty}
          class="ord-btn-secondary inline-flex items-center gap-1.5 px-4 py-2 text-xs disabled:opacity-45"
          onclick={() => saveChanges(false)}
        >
          <Save class="h-3.5 w-3.5" />
          <span>{saving ? "Menyimpan..." : "Simpan"}</span>
        </button>

        <button
          type="button"
          disabled={saving || !isDirty}
          class="ord-btn-primary inline-flex items-center gap-1.5 px-4 py-2 text-xs disabled:opacity-45"
          onclick={() => saveChanges(true)}
        >
          <Check class="h-3.5 w-3.5" />
          <span>Simpan &amp; Tutup</span>
        </button>
      </div>
    </footer>
  </div>
</div>
