<script lang="ts">
  import { onDestroy } from "svelte";
  import { getCurrentWindow } from "@tauri-apps/api/window";
  import { KeyRound, Sparkles } from "@lucide/svelte";
  import { vaultStore } from "../stores/vault.svelte";
  import OrdinaLogo from "./OrdinaLogo.svelte";
  import WindowControls from "./WindowControls.svelte";

  const isMac =
    typeof navigator !== "undefined" &&
    navigator.userAgent.toLowerCase().includes("mac");
  const keyringLabel = isMac ? "macOS Keychain" : "KDE KWallet / Linux Keyring";
  const keyringShort = isMac ? "Auto (Keychain)" : "Auto (Keyring)";

  const MIN_PASSWORD_LEN = 10;

  let mode = $state<"keyring" | "password">("keyring");
  let masterPassword = $state("");
  let confirmPassword = $state("");
  let rememberInKeyring = $state(true);
  let error = $state<string | null>(null);
  let busy = $state(false);

  onDestroy(() => {
    masterPassword = "";
    confirmPassword = "";
  });

  async function handleSetup(e: SubmitEvent) {
    e.preventDefault();
    error = null;
    if (mode === "password") {
      if (masterPassword.length < MIN_PASSWORD_LEN) {
        error = `Master password minimal ${MIN_PASSWORD_LEN} karakter.`;
        return;
      }
      if (masterPassword !== confirmPassword) {
        error = "Konfirmasi password tidak cocok.";
        return;
      }
    }
    busy = true;
    try {
      await vaultStore.initVault(
        mode === "password" ? masterPassword : null,
        mode === "keyring" ? true : rememberInKeyring,
      );
      masterPassword = "";
      confirmPassword = "";
    } catch (err) {
      error = typeof err === "string" ? err : String(err);
      if (mode === "keyring") {
        mode = "password";
      }
    } finally {
      busy = false;
    }
  }

  async function handleUnlockKeyring() {
    error = null;
    busy = true;
    try {
      await vaultStore.unlockVaultFromKeyring();
    } catch (err) {
      error = typeof err === "string" ? err : String(err);
    } finally {
      busy = false;
    }
  }

  async function handleUnlock(e: SubmitEvent) {
    e.preventDefault();
    error = null;
    if (!masterPassword) {
      error = "Masukkan master password.";
      return;
    }
    busy = true;
    try {
      await vaultStore.unlockVault(masterPassword, rememberInKeyring);
      masterPassword = "";
    } catch (err) {
      error = typeof err === "string" ? err : String(err);
    } finally {
      busy = false;
    }
  }
</script>

<div
  class="flex h-full w-full flex-col"
  style="background-color: var(--ord-surface); color: var(--ord-on-surface);"
>
  <!-- Frameless Window Titlebar on Lock Screen -->
  <!-- svelte-ignore a11y_no_static_element_interactions -->
  <div
    data-tauri-drag-region
    class="flex h-12 shrink-0 items-center justify-between border-b px-3"
    style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
    onmousedown={(e) => {
      if (e.button === 0 && e.target === e.currentTarget) {
        getCurrentWindow().startDragging().catch(() => {});
      }
    }}
    ondblclick={(e) => {
      if (e.target === e.currentTarget) {
        getCurrentWindow().toggleMaximize().catch(() => {});
      }
    }}
  >
    <div class="pointer-events-none flex items-center gap-1.5">
      <OrdinaLogo size={24} />
      <span class="ord-display text-[16px] font-semibold" style="color: var(--ord-on-surface);">
        Ordina
      </span>
      <span
        class="rounded-[6px] px-1.5 py-0.5 text-[11px] font-medium"
        style="background-color: var(--ord-secondary-container); color: var(--ord-on-secondary-container);"
      >
        SSH
      </span>
    </div>
    <WindowControls />
  </div>

  <div class="flex min-h-0 flex-1 items-center justify-center p-6">
    <div
      class="w-full max-w-md rounded-[20px] border p-7"
      style="background-color: var(--ord-card); border-color: var(--ord-outline-variant); box-shadow: var(--ord-shadow-pop);"
    >
    <div class="mb-6 flex items-center gap-3.5">
      <OrdinaLogo size={42} />
      <div>
        <h1 class="ord-display text-2xl font-bold leading-tight">
          Ordina SSH
        </h1>
        <p class="text-xs" style="color: var(--ord-on-surface-variant);">
          {#if vaultStore.status.initialized}
            Buka kunci vault SSH lokal terenkripsi
          {:else}
            Siapkan vault lokal terenkripsi AES-256-GCM
          {/if}
        </p>
      </div>
    </div>

    {#if !vaultStore.status.initialized}
      <div class="mb-5 grid grid-cols-2 gap-2.5">
        <button
          type="button"
          class="flex flex-col items-start gap-1.5 rounded-[16px] border p-3.5 text-left transition-all"
          style={mode === "keyring"
            ? "background-color: var(--ord-primary-tint); border-color: var(--ord-primary);"
            : "background-color: var(--ord-container-low); border-color: var(--ord-outline-variant);"}
          onclick={() => (mode = "keyring")}
        >
          <Sparkles class="h-4 w-4" style="color: var(--ord-primary);" />
          <span class="text-xs font-semibold">{keyringShort}</span>
          <span class="text-[11px] leading-snug" style="color: var(--ord-on-surface-variant);">
            Unlock otomatis lewat {keyringLabel}
          </span>
        </button>

        <button
          type="button"
          class="flex flex-col items-start gap-1.5 rounded-[16px] border p-3.5 text-left transition-all"
          style={mode === "password"
            ? "background-color: var(--ord-primary-tint); border-color: var(--ord-primary);"
            : "background-color: var(--ord-container-low); border-color: var(--ord-outline-variant);"}
          onclick={() => (mode = "password")}
        >
          <KeyRound class="h-4 w-4" style="color: var(--ord-secondary);" />
          <span class="text-xs font-semibold">Master Password</span>
          <span class="text-[11px] leading-snug" style="color: var(--ord-on-surface-variant);">
            Terenkripsi dengan Argon2id
          </span>
        </button>
      </div>

      <form onsubmit={handleSetup} class="space-y-4">
        {#if mode === "password"}
          <label class="block text-xs font-medium" style="color: var(--ord-on-surface-variant);">
            Master Password
            <input
              type="password"
              bind:value={masterPassword}
              placeholder="Masukkan password yang kuat..."
              class="ord-input mt-1.5 w-full px-3.5 py-2.5 text-sm"
            />
          </label>
          <label class="block text-xs font-medium" style="color: var(--ord-on-surface-variant);">
            Konfirmasi Password
            <input
              type="password"
              bind:value={confirmPassword}
              placeholder="Ulangi password..."
              class="ord-input mt-1.5 w-full px-3.5 py-2.5 text-sm"
            />
          </label>
          <label class="flex cursor-pointer items-center gap-2 text-xs" style="color: var(--ord-on-surface-variant);">
            <input
              type="checkbox"
              bind:checked={rememberInKeyring}
              class="h-4 w-4 accent-[#4F46E5]"
            />
            Simpan kunci di {keyringLabel}
          </label>
        {:else}
          <p
            class="rounded-[14px] p-3.5 text-xs leading-relaxed"
            style="background-color: var(--ord-container-low); color: var(--ord-on-surface-variant);"
          >
            Membuat kunci enkripsi 256-bit acak dan menyimpannya dengan aman di
            {keyringLabel} agar Ordina SSH langsung terbuka
            tanpa mengetik password setiap kali dijalankan.
          </p>
        {/if}

        {#if error}
          <div
            class="rounded-[12px] border px-3 py-2 text-xs"
            style="background-color: var(--ord-error-bg); border-color: var(--ord-error-border); color: var(--ord-error);"
          >
            {error}
          </div>
        {/if}

        <button
          type="submit"
          disabled={busy}
          class="ord-btn-primary w-full px-4 py-2.5 text-xs disabled:opacity-50"
        >
          {busy ? "Menyiapkan vault..." : "Mulai Ordina SSH"}
        </button>
      </form>
    {:else if !vaultStore.status.has_master_password}
      <div class="space-y-4">
        <p
          class="rounded-[14px] p-3.5 text-xs leading-relaxed"
          style="background-color: var(--ord-container-low); color: var(--ord-on-surface-variant);"
        >
          Vault ini menggunakan kunci acak 256-bit yang tersimpan di {keyringLabel}. Klik tombol di bawah untuk membuka kembali vault.
        </p>

        {#if error}
          <div
            class="rounded-[12px] border px-3 py-2 text-xs"
            style="background-color: var(--ord-error-bg); border-color: var(--ord-error-border); color: var(--ord-error);"
          >
            {error}
          </div>
        {/if}

        <button
          type="button"
          disabled={busy}
          class="ord-btn-primary w-full px-4 py-2.5 text-xs disabled:opacity-50"
          onclick={handleUnlockKeyring}
        >
          {busy ? "Membuka vault..." : "Buka Vault lewat Keyring"}
        </button>
      </div>
    {:else}
      <form onsubmit={handleUnlock} class="space-y-4">
        <label class="block text-xs font-medium" style="color: var(--ord-on-surface-variant);">
          Master Password
          <input
            type="password"
            bind:value={masterPassword}
            placeholder="Masukkan master password..."
            class="ord-input mt-1.5 w-full px-3.5 py-2.5 text-sm"
          />
        </label>

        <label class="flex cursor-pointer items-center gap-2 text-xs" style="color: var(--ord-on-surface-variant);">
          <input
            type="checkbox"
            bind:checked={rememberInKeyring}
            class="h-4 w-4 accent-[#4F46E5]"
          />
          Ingat di {keyringLabel} untuk auto-unlock
        </label>

        {#if error}
          <div
            class="rounded-[12px] border px-3 py-2 text-xs"
            style="background-color: var(--ord-error-bg); border-color: var(--ord-error-border); color: var(--ord-error);"
          >
            {error}
          </div>
        {/if}

        <button
          type="submit"
          disabled={busy}
          class="ord-btn-primary w-full px-4 py-2.5 text-xs disabled:opacity-50"
        >
          {busy ? "Membuka vault..." : "Buka Vault"}
        </button>
      </form>
    {/if}
    </div>
  </div>
</div>
