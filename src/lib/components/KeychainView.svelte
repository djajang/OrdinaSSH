<script lang="ts">
  import { onMount } from "svelte";
  import {
    KeyRound,
    Plus,
    Trash2,
    Copy,
    Check,
    ShieldCheck,
    FolderSearch,
  } from "@lucide/svelte";
  import { api } from "../api/tauri";
  import { vaultStore } from "../stores/vault.svelte";

  let tab = $state<"keys" | "known">("keys");
  let localPaths = $state<string[]>([]);

  let adding = $state(false);
  let name = $state("");
  let sourcePath = $state("");
  let privateKey = $state("");
  let passphrase = $state("");
  let error = $state<string | null>(null);
  let saving = $state(false);
  let copiedId = $state<string | null>(null);

  onMount(async () => {
    try {
      localPaths = await api.discoverLocalSshKeys();
    } catch {
      localPaths = [];
    }
  });

  function pickLocalPath(path: string) {
    adding = true;
    sourcePath = path;
    privateKey = "";
    name = path.split("/").pop() || "SSH Key";
  }

  async function handleSave(e: SubmitEvent) {
    e.preventDefault();
    error = null;
    if (!name.trim()) {
      error = "Nama key wajib diisi.";
      return;
    }
    if (!privateKey.trim() && !sourcePath.trim()) {
      error = "Masukkan path file key atau paste private key.";
      return;
    }
    saving = true;
    try {
      await vaultStore.saveSshKey({
        name: name.trim(),
        private_key: privateKey.trim() || null,
        source_path: sourcePath.trim() || null,
        passphrase: passphrase || null,
      });
      name = "";
      sourcePath = "";
      privateKey = "";
      passphrase = "";
      adding = false;
    } catch (err) {
      error = typeof err === "string" ? err : String(err);
    } finally {
      saving = false;
    }
  }

  async function copyPub(id: string, pub: string) {
    try {
      await api.clipboardWrite(pub);
    } catch {
      await navigator.clipboard.writeText(pub).catch(() => {});
    }
    copiedId = id;
    setTimeout(() => {
      if (copiedId === id) copiedId = null;
    }, 1500);
  }
</script>

<div class="flex h-full flex-col overflow-hidden" style="background-color: var(--ord-surface);">
  <div
    class="flex items-center justify-between border-b px-6 py-4"
    style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
  >
    <div>
      <h1 class="ord-display text-xl font-bold" style="color: var(--ord-on-surface);">
        Keychain & Known Hosts
      </h1>
      <p class="text-xs" style="color: var(--ord-on-surface-variant);">
        Kelola kunci SSH terenkripsi dan fingerprint server yang dipercaya.
      </p>
    </div>

    <div class="flex items-center gap-2">
      <div
        class="flex rounded-full border p-0.5 text-xs"
        style="background-color: var(--ord-container-low); border-color: var(--ord-outline-variant);"
      >
        <button
          type="button"
          class="rounded-full px-3 py-1 font-medium transition-colors"
          style={tab === "keys"
            ? "background-color: var(--ord-card); color: var(--ord-primary);"
            : "color: var(--ord-on-surface-variant);"}
          onclick={() => (tab = "keys")}
        >
          SSH Keys ({vaultStore.sshKeys.length})
        </button>
        <button
          type="button"
          class="rounded-full px-3 py-1 font-medium transition-colors"
          style={tab === "known"
            ? "background-color: var(--ord-card); color: var(--ord-primary);"
            : "color: var(--ord-on-surface-variant);"}
          onclick={() => (tab = "known")}
        >
          Known Hosts ({vaultStore.knownHosts.length})
        </button>
      </div>

      {#if tab === "keys"}
        <button
          type="button"
          class="ord-btn-primary flex items-center gap-1.5 px-3.5 py-1.5 text-xs"
          onclick={() => (adding = !adding)}
        >
          <Plus class="h-3.5 w-3.5" />
          Tambah Key
        </button>
      {/if}
    </div>
  </div>

  <div class="min-h-0 flex-1 overflow-y-auto p-6">
    <div class="mx-auto max-w-3xl">
      {#if tab === "keys"}
        {#if localPaths.length > 0}
          <div
            class="mb-5 rounded-[16px] border p-4"
            style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
          >
            <div class="mb-2 flex items-center gap-2 text-xs font-semibold" style="color: var(--ord-primary);">
              <FolderSearch class="h-3.5 w-3.5" />
              Terdeteksi di ~/.ssh/ (klik untuk impor ke vault terenkripsi)
            </div>
            <div class="flex flex-wrap gap-1.5">
              {#each localPaths as path}
                <button
                  type="button"
                  class="ord-mono rounded-full border px-3 py-1 text-[11px] transition-colors hover:border-[var(--ord-primary)]"
                  style="background-color: var(--ord-container-low); border-color: var(--ord-outline-variant); color: var(--ord-on-surface);"
                  onclick={() => pickLocalPath(path)}
                >
                  {path}
                </button>
              {/each}
            </div>
          </div>
        {/if}

        {#if adding}
          <form
            onsubmit={handleSave}
            class="mb-6 space-y-3.5 rounded-[16px] border p-5 text-xs"
            style="background-color: var(--ord-card); border-color: var(--ord-outline-strong); box-shadow: var(--ord-shadow-card);"
          >
            <h3 class="ord-display text-base font-bold" style="color: var(--ord-on-surface);">
              Impor / Tambah SSH Key
            </h3>

            <div class="grid grid-cols-2 gap-3">
              <label class="block">
                <span class="mb-1 block font-medium" style="color: var(--ord-on-surface-variant);">
                  Nama Key *
                </span>
                <input
                  bind:value={name}
                  placeholder="mis. Work Ed25519"
                  required
                  class="ord-input w-full px-3 py-2"
                />
              </label>

              <label class="block">
                <span class="mb-1 block font-medium" style="color: var(--ord-on-surface-variant);">
                  Passphrase (opsional)
                </span>
                <input
                  type="password"
                  bind:value={passphrase}
                  placeholder="Passphrase jika key terenkripsi..."
                  class="ord-input w-full px-3 py-2"
                />
              </label>
            </div>

            <label class="block">
              <span class="mb-1 block font-medium" style="color: var(--ord-on-surface-variant);">
                Path File Lokal (dibaca dan dienkripsi ke dalam vault)
              </span>
              <input
                bind:value={sourcePath}
                placeholder="/home/user/.ssh/id_ed25519"
                class="ord-input ord-mono w-full px-3 py-2"
              />
            </label>

            <label class="block">
              <span class="mb-1 block font-medium" style="color: var(--ord-on-surface-variant);">
                Atau Paste Private Key Langsung
              </span>
              <textarea
                bind:value={privateKey}
                rows="4"
                placeholder="-----BEGIN OPENSSH PRIVATE KEY-----"
                class="ord-input ord-mono w-full p-2.5 text-xs"
              ></textarea>
            </label>

            {#if error}
              <div
                class="rounded-[12px] border px-3 py-2"
                style="background-color: var(--ord-error-bg); border-color: var(--ord-error-border); color: var(--ord-error);"
              >
                {error}
              </div>
            {/if}

            <div class="flex justify-end gap-2">
              <button
                type="button"
                class="ord-btn-secondary px-4 py-1.5"
                onclick={() => (adding = false)}
              >
                Batal
              </button>
              <button
                type="submit"
                disabled={saving}
                class="ord-btn-primary px-4 py-1.5 disabled:opacity-50"
              >
                {saving ? "Menyimpan..." : "Simpan ke Keychain"}
              </button>
            </div>
          </form>
        {/if}

        {#if vaultStore.sshKeys.length === 0}
          <div
            class="rounded-[16px] border border-dashed p-8 text-center text-xs"
            style="border-color: var(--ord-outline-variant); color: var(--ord-on-surface-variant);"
          >
            Belum ada SSH key tersimpan di vault. Kamu bisa impor key di atas atau pakai <code class="ord-mono">ssh-agent</code> sistem.
          </div>
        {:else}
          <div
            class="divide-y overflow-hidden rounded-[16px] border"
            style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
          >
            {#each vaultStore.sshKeys as key (key.id)}
              <div
                class="flex items-center justify-between gap-4 px-4 py-3.5 transition-colors hover:bg-[var(--ord-container-low)]"
                style="border-color: var(--ord-outline-variant);"
              >
                <div class="flex min-w-0 items-center gap-3">
                  <span
                    class="flex h-9 w-9 shrink-0 items-center justify-center rounded-[12px]"
                    style="background-color: var(--ord-primary-tint); color: var(--ord-primary);"
                  >
                    <KeyRound class="h-4 w-4" />
                  </span>
                  <div class="min-w-0">
                    <div class="flex items-center gap-2">
                      <span class="text-xs font-semibold" style="color: var(--ord-on-surface);">
                        {key.name}
                      </span>
                      <span
                        class="ord-mono rounded-full px-2 py-0.5 text-[10px] font-medium"
                        style="background-color: var(--ord-container-low); color: var(--ord-on-surface-variant);"
                      >
                        {key.key_type}
                      </span>
                      {#if key.has_passphrase}
                        <span
                          class="rounded-full px-2 py-0.5 text-[10px] font-medium"
                          style="background-color: var(--ord-tertiary-tint); color: var(--ord-tertiary);"
                        >
                          Passphrase
                        </span>
                      {/if}
                    </div>
                    {#if key.source_path}
                      <div class="ord-mono truncate text-[11px]" style="color: var(--ord-on-surface-variant);">
                        {key.source_path}
                      </div>
                    {/if}
                  </div>
                </div>

                <div class="flex shrink-0 items-center gap-1.5">
                  {#if key.public_key}
                    <button
                      type="button"
                      class="ord-btn-secondary flex items-center gap-1 px-3 py-1 text-[11px]"
                      onclick={() => copyPub(key.id, key.public_key)}
                    >
                      {#if copiedId === key.id}
                        <Check class="h-3 w-3" style="color: var(--ord-secondary);" /> Tersalin
                      {:else}
                        <Copy class="h-3 w-3" /> Salin Pub
                      {/if}
                    </button>
                  {/if}
                  <button
                    type="button"
                    class="rounded-full p-1.5 hover:bg-[var(--ord-error-bg)] hover:text-[var(--ord-error)]"
                    style="color: var(--ord-on-surface-variant);"
                    title="Hapus key"
                    onclick={() => vaultStore.deleteSshKey(key.id)}
                  >
                    <Trash2 class="h-3.5 w-3.5" />
                  </button>
                </div>
              </div>
            {/each}
          </div>
        {/if}
      {:else}
        {#if vaultStore.knownHosts.length === 0}
          <div
            class="rounded-[16px] border border-dashed p-8 text-center text-xs"
            style="border-color: var(--ord-outline-variant); color: var(--ord-on-surface-variant);"
          >
            Belum ada fingerprint host SSH yang tercatat.
          </div>
        {:else}
          <div
            class="divide-y overflow-hidden rounded-[16px] border"
            style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
          >
            {#each vaultStore.knownHosts as kh (`${kh.hostname_port}:${kh.key_type}`)}
              <div
                class="flex items-center justify-between gap-4 px-4 py-3.5 transition-colors hover:bg-[var(--ord-container-low)]"
                style="border-color: var(--ord-outline-variant);"
              >
                <div class="flex min-w-0 items-center gap-3">
                  <span
                    class="flex h-9 w-9 shrink-0 items-center justify-center rounded-[12px]"
                    style="background-color: var(--ord-success-container); color: var(--ord-success);"
                  >
                    <ShieldCheck class="h-4 w-4" />
                  </span>
                  <div class="min-w-0">
                    <div class="flex items-center gap-2">
                      <span class="ord-mono text-xs font-semibold" style="color: var(--ord-on-surface);">
                        {kh.hostname_port}
                      </span>
                      <span
                        class="ord-mono rounded-full px-2 py-0.5 text-[10px]"
                        style="background-color: var(--ord-container-low); color: var(--ord-on-surface-variant);"
                      >
                        {kh.key_type}
                      </span>
                    </div>
                    <div class="ord-mono truncate text-[11px]" style="color: var(--ord-success);">
                      {kh.fingerprint}
                    </div>
                  </div>
                </div>

                <button
                  type="button"
                  class="rounded-full p-1.5 hover:bg-[var(--ord-error-bg)] hover:text-[var(--ord-error)]"
                  style="color: var(--ord-on-surface-variant);"
                  title="Hapus fingerprint"
                  onclick={() => vaultStore.deleteKnownHost(kh.hostname_port, kh.key_type)}
                >
                  <Trash2 class="h-3.5 w-3.5" />
                </button>
              </div>
            {/each}
          </div>
        {/if}
      {/if}
    </div>
  </div>
</div>
