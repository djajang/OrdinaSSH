<script lang="ts">
  import { untrack } from "svelte";
  import { X } from "@lucide/svelte";
  import type { AuthType, Host } from "../types";
  import { vaultStore } from "../stores/vault.svelte";
  import CustomSelect, { type SelectOption } from "./CustomSelect.svelte";

  interface Props {
    host?: Host | null;
    defaultGroupId?: string | null;
    onClose: () => void;
    onSaved?: (host: Host) => void;
  }

  let { host = null, defaultGroupId = null, onClose, onSaved }: Props = $props();

  const ACCENT_COLORS = [
    "#3525CD",
    "#4F46E5",
    "#15803D",
    "#B45309",
    "#BA1A1A",
    "#0284C7",
    "#7C3AED",
    "#DB2777",
  ];

  const initialHost = untrack(() => host);
  const initialGroup = untrack(() => defaultGroupId);

  let label = $state(initialHost?.label ?? "");
  let hostname = $state(initialHost?.hostname ?? "");
  let port = $state(initialHost?.port ?? 22);
  let username = $state(initialHost?.username ?? "root");
  let groupId = $state<string>(initialHost?.group_id ?? initialGroup ?? "");
  let authType = $state<AuthType>(initialHost?.auth_type ?? "agent");
  let password = $state("");
  let keyId = $state<string>(initialHost?.key_id ?? "");
  let tagsInput = $state((initialHost?.tags ?? []).join(", "));
  let color = $state(initialHost?.color ?? "#3525CD");
  let keepaliveSecs = $state(initialHost?.keepalive_secs ?? 30);
  let startupCommand = $state(initialHost?.startup_command ?? "");
  let saving = $state(false);
  let error = $state<string | null>(null);

  const groupOptions = $derived<SelectOption[]>([
    { value: "", label: "Tanpa folder" },
    ...vaultStore.groups.map((g) => ({ value: g.id, label: g.name })),
  ]);

  const authOptions: SelectOption[] = [
    { value: "agent", label: "SSH Agent (ssh-agent)", sublabel: "Menggunakan SSH_AUTH_SOCK sistem" },
    { value: "key", label: "SSH Private Key", sublabel: "Pilih kunci dari Keychain" },
    { value: "password", label: "Password", sublabel: "Terenkripsi di vault atau tanya saat konek" },
  ];

  const keyOptions = $derived<SelectOption[]>([
    { value: "", label: "Pilih SSH Key..." },
    ...vaultStore.sshKeys.map((k) => ({
      value: k.id,
      label: k.name,
      sublabel: k.key_type,
    })),
  ]);

  async function handleSubmit(e: SubmitEvent) {
    e.preventDefault();
    error = null;
    if (!hostname.trim()) {
      error = "Hostname / IP wajib diisi.";
      return;
    }
    if (!username.trim()) {
      error = "Username wajib diisi.";
      return;
    }
    const finalLabel = label.trim() || hostname.trim();
    const tags = tagsInput
      .split(",")
      .map((t) => t.trim())
      .filter(Boolean);

    saving = true;
    try {
      const saved = await vaultStore.saveHost({
        id: host?.id ?? null,
        group_id: groupId || null,
        label: finalLabel,
        hostname: hostname.trim(),
        port: Number(port) || 22,
        username: username.trim(),
        auth_type: authType,
        password: authType === "password" ? (password || null) : null,
        key_id: authType === "key" ? (keyId || null) : null,
        tags,
        color,
        keepalive_secs: Number(keepaliveSecs) || 0,
        startup_command: startupCommand,
      });
      password = "";
      onSaved?.(saved);
      onClose();
    } catch (err) {
      error = typeof err === "string" ? err : String(err);
    } finally {
      saving = false;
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
    class="max-h-[90vh] w-full max-w-lg overflow-y-auto rounded-[20px] border p-6"
    style="background-color: var(--ord-card); border-color: var(--ord-outline-variant); box-shadow: var(--ord-shadow-pop);"
    onclick={(e) => e.stopPropagation()}
  >
    <div
      class="mb-4 flex items-center justify-between border-b pb-3"
      style="border-color: var(--ord-outline-variant);"
    >
      <div class="flex items-center gap-2.5">
        <span
          class="h-3 w-3 rounded-full"
          style:background-color={color}
        ></span>
        <h2
          class="ord-display text-lg font-bold"
          style="color: var(--ord-on-surface);"
        >
          {host ? "Ubah Host SSH" : "Tambah Host SSH"}
        </h2>
      </div>
      <button
        type="button"
        class="rounded-full p-1.5 transition-colors hover:bg-[var(--ord-container-low)]"
        style="color: var(--ord-on-surface-variant);"
        onclick={onClose}
      >
        <X class="h-4 w-4" />
      </button>
    </div>

    <form onsubmit={handleSubmit} class="space-y-3.5 text-xs">
      <div class="grid grid-cols-2 gap-3">
        <label class="block">
          <span class="mb-1 block font-medium" style="color: var(--ord-on-surface-variant);">
            Label
          </span>
          <input
            bind:value={label}
            placeholder="mis. prod-api"
            class="ord-input-pill w-full px-4 py-2"
          />
        </label>

        <div class="block">
          <span class="mb-1 block font-medium" style="color: var(--ord-on-surface-variant);">
            Folder
          </span>
          <CustomSelect
            bind:value={groupId}
            options={groupOptions}
            placeholder="Tanpa folder"
          />
        </div>
      </div>

      <div class="grid grid-cols-4 gap-3">
        <label class="col-span-3 block">
          <span class="mb-1 block font-medium" style="color: var(--ord-on-surface-variant);">
            Alamat / Hostname *
          </span>
          <input
            bind:value={hostname}
            placeholder="192.168.1.10 atau server.example.com"
            required
            class="ord-input-pill ord-mono w-full px-4 py-2"
          />
        </label>

        <label class="block">
          <span class="mb-1 block font-medium" style="color: var(--ord-on-surface-variant);">
            Port
          </span>
          <input
            type="number"
            min="1"
            max="65535"
            bind:value={port}
            class="ord-input-pill ord-mono w-full px-4 py-2"
          />
        </label>
      </div>

      <div class="grid grid-cols-2 gap-3">
        <label class="block">
          <span class="mb-1 block font-medium" style="color: var(--ord-on-surface-variant);">
            Username *
          </span>
          <input
            bind:value={username}
            placeholder="root / ubuntu"
            required
            class="ord-input-pill ord-mono w-full px-4 py-2"
          />
        </label>

        <div class="block">
          <span class="mb-1 block font-medium" style="color: var(--ord-on-surface-variant);">
            Autentikasi
          </span>
          <CustomSelect
            value={authType}
            options={authOptions}
            onchange={(v) => (authType = v as AuthType)}
          />
        </div>
      </div>

      {#if authType === "password"}
        <label class="block">
          <span class="mb-1 block font-medium" style="color: var(--ord-on-surface-variant);">
            Password {host?.has_password ? "(kosongkan untuk pakai yang tersimpan)" : "(opsional — akan ditanya saat konek)"}
          </span>
          <input
            type="password"
            bind:value={password}
            placeholder={host?.has_password ? "••••••••••••" : "Masukkan password SSH..."}
            class="ord-input-pill w-full px-4 py-2"
          />
        </label>
      {:else if authType === "key"}
        <div class="block">
          <span class="mb-1 block font-medium" style="color: var(--ord-on-surface-variant);">
            Kunci Keychain
          </span>
          <CustomSelect
            bind:value={keyId}
            options={keyOptions}
            placeholder="Pilih SSH Key..."
            searchable={vaultStore.sshKeys.length > 5}
          />
        </div>
      {/if}

      <div class="grid grid-cols-3 gap-3">
        <label class="col-span-2 block">
          <span class="mb-1 block font-medium" style="color: var(--ord-on-surface-variant);">
            Tag (pisahkan dengan koma)
          </span>
          <input
            bind:value={tagsInput}
            placeholder="prod, web, sg"
            class="ord-input-pill w-full px-4 py-2"
          />
        </label>

        <label class="block">
          <span class="mb-1 block font-medium" style="color: var(--ord-on-surface-variant);">
            Keepalive (detik)
          </span>
          <input
            type="number"
            min="0"
            max="600"
            bind:value={keepaliveSecs}
            class="ord-input-pill ord-mono w-full px-4 py-2"
          />
        </label>
      </div>

      <label class="block">
        <span class="mb-1 block font-medium" style="color: var(--ord-on-surface-variant);">
          Perintah Awal / Startup Command (opsional)
        </span>
        <input
          bind:value={startupCommand}
          placeholder="mis. cd /var/www && ls -la"
          class="ord-input-pill ord-mono w-full px-4 py-2"
        />
      </label>

      <div>
        <span class="mb-1.5 block font-medium" style="color: var(--ord-on-surface-variant);">
          Warna Penanda
        </span>
        <div class="flex items-center gap-2">
          {#each ACCENT_COLORS as c}
            <button
              type="button"
              class="h-6 w-6 rounded-full transition-transform hover:scale-110"
              style={`background-color: ${c}; ${color === c ? "box-shadow: 0 0 0 2px var(--ord-card), 0 0 0 4px var(--ord-primary);" : ""}`}
              title={c}
              onclick={() => (color = c)}
            ></button>
          {/each}
        </div>
      </div>

      {#if error}
        <div
          class="rounded-[12px] border px-3 py-2"
          style="background-color: var(--ord-error-bg); border-color: var(--ord-error-border); color: var(--ord-error);"
        >
          {error}
        </div>
      {/if}

      <div
        class="flex justify-end gap-2 border-t pt-3.5"
        style="border-color: var(--ord-outline-variant);"
      >
        <button
          type="button"
          class="ord-btn-secondary px-4 py-2 text-xs"
          onclick={onClose}
        >
          Batal
        </button>
        <button
          type="submit"
          disabled={saving}
          class="ord-btn-primary px-5 py-2 text-xs disabled:opacity-50"
        >
          {saving ? "Menyimpan..." : host ? "Simpan Perubahan" : "Simpan Host"}
        </button>
      </div>
    </form>
  </div>
</div>
