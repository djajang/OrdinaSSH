<script lang="ts">
  import { onDestroy, onMount } from "svelte";
  import {
    X,
    Upload,
    Download,
    ShieldCheck,
    Code2,
    Copy,
    Check,
    FolderOpen,
  } from "@lucide/svelte";
  import { api } from "../api/tauri";
  import { vaultStore } from "../stores/vault.svelte";
  import { settingsStore } from "../stores/settings.svelte";
  import type { ImportSummary, PickedBackupFile } from "../types";

  interface Props {
    initialTab?: "export" | "import";
    onClose: () => void;
  }

  let { initialTab = "export", onClose }: Props = $props();

  const MIN_PASSPHRASE_LEN = 10;

  let activeTab = $state<"export" | "import">("export");
  let exportFormat = $state<"encrypted" | "openssh">("encrypted");

  let exportPassphrase = $state("");
  let exportConfirm = $state("");
  let includeCredentials = $state(true);
  let includeSnippets = $state(true);
  let includeSettings = $state(true);

  let opensshPreview = $state("");
  let copiedConfig = $state(false);

  let pickedFile = $state<PickedBackupFile | null>(null);
  let importPassphrase = $state("");
  let importSummary = $state<ImportSummary | null>(null);

  let busy = $state(false);
  let error = $state<string | null>(null);
  let successMsg = $state<string | null>(null);

  onMount(() => {
    activeTab = initialTab;
    loadOpensshPreview();
  });

  onDestroy(() => {
    exportPassphrase = "";
    exportConfirm = "";
    importPassphrase = "";
  });

  async function loadOpensshPreview() {
    try {
      opensshPreview = await api.previewOpensshConfig();
    } catch {
      opensshPreview = "";
    }
  }

  async function handleExportEncrypted(e: SubmitEvent) {
    e.preventDefault();
    error = null;
    successMsg = null;

    if (exportPassphrase.length < MIN_PASSPHRASE_LEN) {
      error = `Passphrase backup minimal ${MIN_PASSPHRASE_LEN} karakter.`;
      return;
    }
    if (exportPassphrase !== exportConfirm) {
      error = "Konfirmasi passphrase tidak cocok.";
      return;
    }

    busy = true;
    try {
      const savedPath = await api.exportEncryptedBackup(
        exportPassphrase,
        includeCredentials,
        includeSnippets,
        includeSettings,
      );
      if (savedPath) {
        exportPassphrase = "";
        exportConfirm = "";
        successMsg = `Backup terenkripsi disimpan ke: ${savedPath}`;
      }
    } catch (err) {
      error = typeof err === "string" ? err : String(err);
    } finally {
      busy = false;
    }
  }

  async function handleExportOpensshFile() {
    error = null;
    successMsg = null;
    busy = true;
    try {
      const savedPath = await api.exportOpensshConfigFile();
      if (savedPath) {
        successMsg = `OpenSSH config disimpan ke: ${savedPath}`;
      }
    } catch (err) {
      error = typeof err === "string" ? err : String(err);
    } finally {
      busy = false;
    }
  }

  async function handleCopyOpenssh() {
    if (!opensshPreview) return;
    try {
      await api.clipboardWrite(opensshPreview);
    } catch {
      await navigator.clipboard.writeText(opensshPreview).catch(() => {});
    }
    copiedConfig = true;
    setTimeout(() => (copiedConfig = false), 1500);
  }

  async function handlePickBackup() {
    error = null;
    successMsg = null;
    importSummary = null;
    try {
      const picked = await api.pickBackupFile();
      if (picked) {
        pickedFile = picked;
      }
    } catch (err) {
      error = typeof err === "string" ? err : String(err);
    }
  }

  async function handleImportEncrypted(e: SubmitEvent) {
    e.preventDefault();
    error = null;
    successMsg = null;
    importSummary = null;

    if (!pickedFile) {
      error = "Pilih file backup (.ordina) atau file OpenSSH config terlebih dahulu.";
      return;
    }
    if (pickedFile.format === "ordina" && !importPassphrase) {
      error = "Masukkan passphrase backup.";
      return;
    }

    busy = true;
    try {
      const summary = await api.importEncryptedBackup(
        pickedFile.path,
        pickedFile.format === "ordina" ? importPassphrase : "",
      );
      importPassphrase = "";
      importSummary = summary;
      await Promise.all([vaultStore.loadAll(), settingsStore.load()]);
      await loadOpensshPreview();
      successMsg = "Backup berhasil diimpor ke vault lokal!";
    } catch (err) {
      error = typeof err === "string" ? err : String(err);
    } finally {
      busy = false;
    }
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
    aria-labelledby="modal-export-title"
    class="flex max-h-[88vh] w-full max-w-2xl flex-col gap-4 overflow-hidden rounded-[20px] border p-6"
    style="background-color: var(--ord-card); border-color: var(--ord-outline-variant); box-shadow: var(--ord-shadow-pop);"
    onclick={(e) => e.stopPropagation()}
  >
    <!-- Modal Header -->
    <header
      class="flex items-center justify-between gap-3 border-b pb-3"
      style="border-color: var(--ord-outline-variant);"
    >
      <div class="flex items-center gap-2">
        <Upload class="h-4 w-4 shrink-0" style="color: var(--ord-primary);" />
        <h1
          id="modal-export-title"
          class="ord-display text-[20px] font-semibold leading-7"
          style="color: var(--ord-on-surface);"
        >
          Export &amp; Import Koneksi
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

    <!-- Segmented Pill Tabs -->
    <div
      role="tablist"
      aria-label="Mode Export atau Import"
      class="grid grid-cols-2 gap-1 rounded-full border p-1 text-[13px]"
      style="background-color: var(--ord-container-low); border-color: var(--ord-outline-variant);"
    >
      <button
        role="tab"
        aria-selected={activeTab === "export"}
        type="button"
        class="inline-flex items-center justify-center gap-1.5 rounded-full px-3 py-2 font-semibold transition-colors"
        style={activeTab === "export"
          ? "background-color: var(--ord-card); color: var(--ord-primary); box-shadow: var(--ord-shadow-card);"
          : "color: var(--ord-on-surface-variant);"}
        onclick={() => {
          activeTab = "export";
          error = null;
          successMsg = null;
        }}
      >
        <Upload class="h-3.5 w-3.5" />
        <span>Export Koneksi</span>
      </button>

      <button
        role="tab"
        aria-selected={activeTab === "import"}
        type="button"
        class="inline-flex items-center justify-center gap-1.5 rounded-full px-3 py-2 font-semibold transition-colors"
        style={activeTab === "import"
          ? "background-color: var(--ord-card); color: var(--ord-primary); box-shadow: var(--ord-shadow-card);"
          : "color: var(--ord-on-surface-variant);"}
        onclick={() => {
          activeTab = "import";
          error = null;
          successMsg = null;
        }}
      >
        <Download class="h-3.5 w-3.5" />
        <span>Import Backup / Config</span>
      </button>
    </div>

    <div class="min-h-0 flex-1 overflow-y-auto pr-1 text-[13px]">
      {#if activeTab === "export"}
        <!-- Export Format Selection Cards -->
        <div class="mb-4 grid grid-cols-2 gap-3">
          <button
            type="button"
            class="flex flex-col items-start gap-1 rounded-[12px] border p-4 text-left transition-colors"
            style={exportFormat === "encrypted"
              ? "background-color: var(--ord-container-low); border-color: var(--ord-primary);"
              : "background-color: var(--ord-container-low); border-color: var(--ord-outline-variant);"}
            onclick={() => {
              exportFormat = "encrypted";
              error = null;
              successMsg = null;
            }}
          >
            <ShieldCheck class="h-4 w-4" style="color: var(--ord-primary);" />
            <span class="text-[14px] font-semibold" style="color: var(--ord-on-surface);">
              Backup Terenkripsi (.ordina)
            </span>
            <span class="text-[13px]" style="color: var(--ord-on-surface-variant);">
              AES-256-GCM + Argon2id, aman untuk pindah laptop.
            </span>
          </button>

          <button
            type="button"
            class="flex flex-col items-start gap-1 rounded-[12px] border p-4 text-left transition-colors"
            style={exportFormat === "openssh"
              ? "background-color: var(--ord-container-low); border-color: var(--ord-primary);"
              : "background-color: var(--ord-container-low); border-color: var(--ord-outline-variant);"}
            onclick={() => {
              exportFormat = "openssh";
              error = null;
              successMsg = null;
              loadOpensshPreview();
            }}
          >
            <Code2 class="h-4 w-4" style="color: var(--ord-success);" />
            <span class="text-[14px] font-semibold" style="color: var(--ord-on-surface);">
              OpenSSH Config
            </span>
            <span class="text-[13px]" style="color: var(--ord-on-surface-variant);">
              Format ~/.ssh/config tanpa password &amp; private key.
            </span>
          </button>
        </div>

        {#if exportFormat === "encrypted"}
          <form onsubmit={handleExportEncrypted} class="flex flex-col gap-4">
            <div
              class="flex flex-col gap-2 rounded-[12px] border p-4"
              style="background-color: var(--ord-container-low); border-color: var(--ord-outline-variant); color: var(--ord-on-surface);"
            >
              <span class="text-[14px] font-semibold">
                Data yang disertakan ({vaultStore.hosts.length} host, {vaultStore.groups.length} folder):
              </span>
              <label class="flex cursor-pointer items-center gap-2">
                <input
                  type="checkbox"
                  bind:checked={includeCredentials}
                  class="h-4 w-4 rounded accent-[#3525CD]"
                />
                <span>Sertakan Password &amp; SSH Private Keys ({vaultStore.sshKeys.length} key)</span>
              </label>
              <label class="flex cursor-pointer items-center gap-2">
                <input
                  type="checkbox"
                  bind:checked={includeSnippets}
                  class="h-4 w-4 rounded accent-[#3525CD]"
                />
                <span>Sertakan Snippets ({vaultStore.snippets.length} snippet)</span>
              </label>
              <label class="flex cursor-pointer items-center gap-2">
                <input
                  type="checkbox"
                  bind:checked={includeSettings}
                  class="h-4 w-4 rounded accent-[#3525CD]"
                />
                <span>Sertakan Pengaturan Terminal &amp; Tema</span>
              </label>
            </div>

            <div class="grid grid-cols-2 gap-3">
              <label class="flex flex-col gap-1">
                <span class="text-xs font-medium" style="color: var(--ord-on-surface);">
                  Passphrase Backup (min. {MIN_PASSPHRASE_LEN} kar.)
                </span>
                <input
                  type="password"
                  bind:value={exportPassphrase}
                  placeholder="Minimal 10 karakter..."
                  class="ord-input-pill w-full px-4 py-2 text-[13px]"
                />
              </label>

              <label class="flex flex-col gap-1">
                <span class="text-xs font-medium" style="color: var(--ord-on-surface);">
                  Konfirmasi Passphrase
                </span>
                <input
                  type="password"
                  bind:value={exportConfirm}
                  placeholder="Ulangi passphrase..."
                  class="ord-input-pill w-full px-4 py-2 text-[13px]"
                />
              </label>
            </div>

            <div class="flex justify-end">
              <button
                type="submit"
                disabled={busy}
                class="ord-btn-primary inline-flex items-center gap-2 px-6 py-2 text-[13px] disabled:opacity-50"
              >
                <Upload class="h-4 w-4" />
                <span>{busy ? "Mengenkripsi..." : "Simpan File Backup (.ordina)"}</span>
              </button>
            </div>
          </form>
        {:else}
          <div class="flex flex-col gap-3">
            <pre
              class="ord-mono max-h-60 overflow-auto rounded-[12px] border p-3 text-xs"
              style="background-color: var(--ord-surface); border-color: var(--ord-outline-variant); color: var(--ord-on-surface);"
            >{opensshPreview || "# Belum ada host untuk diekspor."}</pre>

            <div class="flex justify-end gap-2">
              <button
                type="button"
                class="ord-btn-secondary inline-flex items-center gap-1.5 px-4 py-2 text-xs"
                onclick={handleCopyOpenssh}
              >
                {#if copiedConfig}
                  <Check class="h-3.5 w-3.5" style="color: var(--ord-success);" />
                  <span>Tersalin</span>
                {:else}
                  <Copy class="h-3.5 w-3.5" />
                  <span>Salin ke Clipboard</span>
                {/if}
              </button>

              <button
                type="button"
                disabled={busy || vaultStore.hosts.length === 0}
                class="ord-btn-primary inline-flex items-center gap-1.5 px-5 py-2 text-[13px] disabled:opacity-50"
                onclick={handleExportOpensshFile}
              >
                <Upload class="h-4 w-4" />
                <span>Simpan ke File</span>
              </button>
            </div>
          </div>
        {/if}
      {:else}
        <!-- Import Tab -->
        <form onsubmit={handleImportEncrypted} class="flex flex-col gap-4">
          <div
            class="flex items-center justify-between gap-4 rounded-[12px] border p-4"
            style="background-color: var(--ord-container-low); border-color: var(--ord-outline-variant);"
          >
            <div class="flex min-w-0 flex-col gap-1">
              <span class="text-[14px] font-semibold" style="color: var(--ord-on-surface);">
                {pickedFile ? pickedFile.filename : "Belum ada file backup dipilih"}
              </span>
              <span class="ord-mono truncate text-xs" style="color: var(--ord-on-surface-variant);">
                {pickedFile
                  ? `${pickedFile.format === "ordina" ? "[Backup Terenkripsi]" : "[OpenSSH Config]"} · ${pickedFile.path}`
                  : "Pilih file .ordina atau .sshconfig hasil export sebelumnya..."}
              </span>
            </div>
            <button
              type="button"
              class="ord-btn-secondary inline-flex shrink-0 items-center gap-1.5 px-4 py-2 text-[13px]"
              onclick={handlePickBackup}
            >
              <FolderOpen class="h-4 w-4" />
              <span>Pilih File</span>
            </button>
          </div>

          {#if !pickedFile || pickedFile.format === "ordina"}
            <label class="flex w-full flex-col gap-1">
              <span class="text-xs font-medium" style="color: var(--ord-on-surface);">
                Passphrase Backup
              </span>
              <input
                type="password"
                bind:value={importPassphrase}
                placeholder="Masukkan passphrase saat export..."
                class="ord-input-pill w-full px-4 py-2 text-[13px]"
              />
            </label>
          {:else}
            <div
              class="rounded-[12px] border px-3 py-2 text-xs"
              style="background-color: var(--ord-secondary-container-soft); border-color: var(--ord-primary-border); color: var(--ord-on-secondary-container);"
            >
              File <strong>OpenSSH Config</strong> terdeteksi — tidak memerlukan passphrase dan siap langsung diimpor ke daftar host.
            </div>
          {/if}

          {#if importSummary}
            <div
              class="rounded-[12px] border p-3.5 text-xs"
              style="background-color: var(--ord-success-container); border-color: var(--ord-success); color: var(--ord-on-success-container);"
            >
              <div class="mb-1 font-semibold">Ringkasan Import:</div>
              <div class="grid grid-cols-2 gap-1">
                <span>Folder ditambahkan: <strong>{importSummary.groups_added}</strong></span>
                <span>Host ditambahkan: <strong>{importSummary.hosts_added}</strong></span>
                <span>SSH Key ditambahkan: <strong>{importSummary.keys_added}</strong></span>
                <span>Host duplikat dilewati: <strong>{importSummary.hosts_skipped}</strong></span>
                <span>Snippet ditambahkan: <strong>{importSummary.snippets_added}</strong></span>
                <span>Settings dipulihkan: <strong>{importSummary.settings_restored ? "Ya" : "Tidak"}</strong></span>
              </div>
            </div>
          {/if}

          <div class="flex justify-end">
            <button
              type="submit"
              disabled={busy || !pickedFile}
              class="ord-btn-primary inline-flex items-center gap-2 px-6 py-2 text-[13px] disabled:opacity-50"
            >
              <Download class="h-4 w-4" />
              <span>{busy ? "Mengimpor..." : "Import & Gabungkan ke Vault"}</span>
            </button>
          </div>
        </form>
      {/if}

      {#if error}
        <div
          class="mt-3 rounded-[12px] border px-3 py-2 text-xs"
          style="background-color: var(--ord-error-bg); border-color: var(--ord-error-border); color: var(--ord-on-error-container);"
        >
          {error}
        </div>
      {/if}

      {#if successMsg}
        <div
          class="mt-3 rounded-[12px] border px-3 py-2 text-xs break-all"
          style="background-color: var(--ord-success-container); border-color: var(--ord-success); color: var(--ord-on-success-container);"
        >
          {successMsg}
        </div>
      {/if}
    </div>
  </div>
</div>
