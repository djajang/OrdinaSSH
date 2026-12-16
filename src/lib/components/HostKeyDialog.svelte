<script lang="ts">
  import { ShieldAlert, ShieldQuestion } from "@lucide/svelte";
  import type { HostKeyPromptEvent } from "../types";

  interface Props {
    prompt: HostKeyPromptEvent;
    onDecision: (accept: boolean) => void;
  }

  let { prompt, onDecision }: Props = $props();
  let confirmMismatch = $state(false);

  $effect(() => {
    void prompt.request_id;
    confirmMismatch = false;
  });
</script>

<div
  class="fixed inset-0 z-50 flex items-center justify-center p-6"
  style="background-color: var(--ord-scrim);"
>
  <div
    class="w-full max-w-md rounded-[20px] border p-6"
    style={prompt.mismatch
      ? "background-color: var(--ord-card); border-color: var(--ord-error); box-shadow: var(--ord-shadow-pop);"
      : "background-color: var(--ord-card); border-color: var(--ord-outline-variant); box-shadow: var(--ord-shadow-pop);"}
  >
    <div class="mb-4 flex items-start gap-3">
      <div
        class="flex h-10 w-10 shrink-0 items-center justify-center rounded-[12px]"
        style={prompt.mismatch
          ? "background-color: var(--ord-error-bg); color: var(--ord-error);"
          : "background-color: var(--ord-tertiary-tint); color: var(--ord-tertiary);"}
      >
        {#if prompt.mismatch}
          <ShieldAlert class="h-5 w-5" />
        {:else}
          <ShieldQuestion class="h-5 w-5" />
        {/if}
      </div>
      <div>
        <h2 class="ord-display text-lg font-bold" style="color: var(--ord-on-surface);">
          {prompt.mismatch
            ? "PERINGATAN: Host Key Berubah!"
            : "Verifikasi Fingerprint SSH"}
        </h2>
        <p class="mt-0.5 text-xs" style="color: var(--ord-on-surface-variant);">
          {#if prompt.mismatch}
            Fingerprint untuk <strong style="color: var(--ord-error);">{prompt.hostname_port}</strong> berbeda dari kunci sebelumnya. Ini bisa menandakan <strong>serangan Man-in-the-Middle (MITM)</strong> atau server baru saja diinstal ulang.
          {:else}
            Percayai kunci server <strong style="color: var(--ord-on-surface);">{prompt.hostname_port}</strong> untuk melanjutkan koneksi?
          {/if}
        </p>
      </div>
    </div>

    <div
      class="ord-mono space-y-2 rounded-[14px] border p-3.5 text-xs"
      style="background-color: var(--ord-container-low); border-color: var(--ord-outline-variant);"
    >
      <div class="flex justify-between gap-2">
        <span style="color: var(--ord-outline);">Host</span>
        <span style="color: var(--ord-on-surface);">{prompt.hostname_port}</span>
      </div>
      <div class="flex justify-between gap-2">
        <span style="color: var(--ord-outline);">Tipe Kunci</span>
        <span style="color: var(--ord-on-surface);">{prompt.key_type}</span>
      </div>
      <div>
        <span class="block" style="color: var(--ord-outline);">SHA256 Fingerprint</span>
        <code class="mt-1 block break-all" style="color: var(--ord-primary);">{prompt.fingerprint}</code>
      </div>
      {#if prompt.previous_fingerprint}
        <div class="border-t pt-2" style="border-color: var(--ord-outline-variant);">
          <span class="block" style="color: var(--ord-error);">Fingerprint Sebelumnya</span>
          <code class="mt-1 block break-all opacity-80" style="color: var(--ord-error);">{prompt.previous_fingerprint}</code>
        </div>
      {/if}
    </div>

    {#if prompt.mismatch}
      <label
        class="mt-4 flex cursor-pointer items-start gap-2 rounded-[12px] border p-3 text-xs"
        style="background-color: var(--ord-error-bg); border-color: var(--ord-error-border); color: var(--ord-error);"
      >
        <input
          type="checkbox"
          bind:checked={confirmMismatch}
          class="mt-0.5 h-3.5 w-3.5 shrink-0 accent-[#BA1A1A]"
        />
        <span>
          Saya telah memverifikasi secara independen bahwa perubahan host key ini sah dan bukan serangan MITM.
        </span>
      </label>
    {/if}

    <div class="mt-5 flex justify-end gap-2 text-xs">
      <button
        type="button"
        class="ord-btn-secondary px-4 py-2"
        onclick={() => onDecision(false)}
      >
        Tolak
      </button>
      <button
        type="button"
        disabled={prompt.mismatch && !confirmMismatch}
        class={prompt.mismatch
          ? "rounded-full px-5 py-2 font-semibold text-white disabled:opacity-40"
          : "ord-btn-primary px-5 py-2"}
        style={prompt.mismatch ? "background-color: #BA1A1A;" : undefined}
        onclick={() => onDecision(true)}
      >
        {prompt.mismatch ? "Ganti & Percayai" : "Percayai & Konek"}
      </button>
    </div>
  </div>
</div>
