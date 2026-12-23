<script lang="ts">
  import { untrack } from "svelte";
  import { Shield, X, Check } from "@lucide/svelte";
  import type { FsEntry } from "../types";

  interface Props {
    entry: FsEntry;
    sideLabel: string;
    onSave: (mode: number) => Promise<void>;
    onClose: () => void;
  }

  let { entry, sideLabel, onSave, onClose }: Props = $props();

  const initialOctal = untrack(() => {
    const raw = (entry.permissions_octal || "0644").replace(/[^0-7]/g, "");
    return raw.slice(-3).padStart(3, "0");
  });

  const initMode = parseInt(initialOctal, 8) || 0o644;

  let ownerRead = $state((initMode & 0o400) !== 0);
  let ownerWrite = $state((initMode & 0o200) !== 0);
  let ownerExec = $state((initMode & 0o100) !== 0);

  let groupRead = $state((initMode & 0o040) !== 0);
  let groupWrite = $state((initMode & 0o020) !== 0);
  let groupExec = $state((initMode & 0o010) !== 0);

  let otherRead = $state((initMode & 0o004) !== 0);
  let otherWrite = $state((initMode & 0o002) !== 0);
  let otherExec = $state((initMode & 0o001) !== 0);

  let octalInput = $state(initialOctal);
  let saving = $state(false);
  let error = $state<string | null>(null);

  const computedMode = $derived(
    (ownerRead ? 0o400 : 0) |
      (ownerWrite ? 0o200 : 0) |
      (ownerExec ? 0o100 : 0) |
      (groupRead ? 0o040 : 0) |
      (groupWrite ? 0o020 : 0) |
      (groupExec ? 0o010 : 0) |
      (otherRead ? 0o004 : 0) |
      (otherWrite ? 0o002 : 0) |
      (otherExec ? 0o001 : 0),
  );

  const symbolicPreview = $derived.by(() => {
    const prefix =
      entry.kind === "dir" ? "d" : entry.kind === "symlink" ? "l" : "-";
    const b = (on: boolean, ch: string) => (on ? ch : "-");
    return `${prefix}${b(ownerRead, "r")}${b(ownerWrite, "w")}${b(ownerExec, "x")}${b(groupRead, "r")}${b(groupWrite, "w")}${b(groupExec, "x")}${b(otherRead, "r")}${b(otherWrite, "w")}${b(otherExec, "x")}`;
  });

  function syncOctalFromBits() {
    octalInput = computedMode.toString(8).padStart(3, "0");
  }

  function applyNumericMode(mode: number) {
    ownerRead = (mode & 0o400) !== 0;
    ownerWrite = (mode & 0o200) !== 0;
    ownerExec = (mode & 0o100) !== 0;
    groupRead = (mode & 0o040) !== 0;
    groupWrite = (mode & 0o020) !== 0;
    groupExec = (mode & 0o010) !== 0;
    otherRead = (mode & 0o004) !== 0;
    otherWrite = (mode & 0o002) !== 0;
    otherExec = (mode & 0o001) !== 0;
    octalInput = (mode & 0o777).toString(8).padStart(3, "0");
  }

  function handleOctalTextChange(val: string) {
    const cleaned = val.replace(/[^0-7]/g, "").slice(0, 4);
    octalInput = cleaned;
    const digits = cleaned.length === 4 ? cleaned.slice(1) : cleaned;
    if (digits.length === 3) {
      const parsed = parseInt(digits, 8);
      if (!Number.isNaN(parsed)) {
        ownerRead = (parsed & 0o400) !== 0;
        ownerWrite = (parsed & 0o200) !== 0;
        ownerExec = (parsed & 0o100) !== 0;
        groupRead = (parsed & 0o040) !== 0;
        groupWrite = (parsed & 0o020) !== 0;
        groupExec = (parsed & 0o010) !== 0;
        otherRead = (parsed & 0o004) !== 0;
        otherWrite = (parsed & 0o002) !== 0;
        otherExec = (parsed & 0o001) !== 0;
      }
    }
  }

  async function handleSubmit(e: SubmitEvent) {
    e.preventDefault();
    error = null;
    saving = true;
    try {
      await onSave(computedMode);
      onClose();
    } catch (err) {
      error = typeof err === "string" ? err : String(err);
    } finally {
      saving = false;
    }
  }

  const PRESETS = [
    { label: "600 (Private)", mode: 0o600 },
    { label: "644 (File)", mode: 0o644 },
    { label: "755 (Dir/Exec)", mode: 0o755 },
    { label: "775 (Group)", mode: 0o775 },
  ];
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
    aria-labelledby="chmod-modal-title"
    class="flex w-full max-w-md flex-col gap-4 rounded-[20px] border p-6 outline-none"
    style="background-color: var(--ord-card); border-color: var(--ord-outline-variant); box-shadow: var(--ord-shadow-pop);"
    onclick={(e) => e.stopPropagation()}
  >
    <header
      class="flex items-center justify-between gap-3 border-b pb-3"
      style="border-color: var(--ord-outline-variant);"
    >
      <div class="flex min-w-0 items-center gap-2">
        <Shield class="h-4 w-4 shrink-0" style="color: var(--ord-primary);" />
        <div class="min-w-0">
          <h1
            id="chmod-modal-title"
            class="ord-display text-[18px] font-semibold leading-6"
            style="color: var(--ord-on-surface);"
          >
            Ubah Permission (Chmod)
          </h1>
          <p class="truncate text-xs" style="color: var(--ord-on-surface-variant);">
            {sideLabel} · {entry.name}
          </p>
        </div>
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

    <form onsubmit={handleSubmit} class="flex flex-col gap-4 text-xs">
      <!-- Matrix Table -->
      <div
        class="overflow-hidden rounded-[12px] border"
        style="border-color: var(--ord-outline-variant);"
      >
        <table class="w-full border-collapse text-left">
          <thead
            style="background-color: var(--ord-container-low); color: var(--ord-on-surface-variant);"
          >
            <tr>
              <th class="px-3.5 py-2 font-semibold">Kategori</th>
              <th class="px-3 py-2 text-center font-semibold">Read (4)</th>
              <th class="px-3 py-2 text-center font-semibold">Write (2)</th>
              <th class="px-3 py-2 text-center font-semibold">Exec (1)</th>
            </tr>
          </thead>
          <tbody class="divide-y" style="border-color: var(--ord-outline-variant);">
            <tr>
              <td class="px-3.5 py-2.5 font-medium" style="color: var(--ord-on-surface);">
                Owner (User)
              </td>
              <td class="px-3 py-2.5 text-center">
                <input
                  type="checkbox"
                  bind:checked={ownerRead}
                  onchange={syncOctalFromBits}
                  class="h-4 w-4 accent-[#3525CD]"
                />
              </td>
              <td class="px-3 py-2.5 text-center">
                <input
                  type="checkbox"
                  bind:checked={ownerWrite}
                  onchange={syncOctalFromBits}
                  class="h-4 w-4 accent-[#3525CD]"
                />
              </td>
              <td class="px-3 py-2.5 text-center">
                <input
                  type="checkbox"
                  bind:checked={ownerExec}
                  onchange={syncOctalFromBits}
                  class="h-4 w-4 accent-[#3525CD]"
                />
              </td>
            </tr>

            <tr>
              <td class="px-3.5 py-2.5 font-medium" style="color: var(--ord-on-surface);">
                Group
              </td>
              <td class="px-3 py-2.5 text-center">
                <input
                  type="checkbox"
                  bind:checked={groupRead}
                  onchange={syncOctalFromBits}
                  class="h-4 w-4 accent-[#3525CD]"
                />
              </td>
              <td class="px-3 py-2.5 text-center">
                <input
                  type="checkbox"
                  bind:checked={groupWrite}
                  onchange={syncOctalFromBits}
                  class="h-4 w-4 accent-[#3525CD]"
                />
              </td>
              <td class="px-3 py-2.5 text-center">
                <input
                  type="checkbox"
                  bind:checked={groupExec}
                  onchange={syncOctalFromBits}
                  class="h-4 w-4 accent-[#3525CD]"
                />
              </td>
            </tr>

            <tr>
              <td class="px-3.5 py-2.5 font-medium" style="color: var(--ord-on-surface);">
                Others (Public)
              </td>
              <td class="px-3 py-2.5 text-center">
                <input
                  type="checkbox"
                  bind:checked={otherRead}
                  onchange={syncOctalFromBits}
                  class="h-4 w-4 accent-[#3525CD]"
                />
              </td>
              <td class="px-3 py-2.5 text-center">
                <input
                  type="checkbox"
                  bind:checked={otherWrite}
                  onchange={syncOctalFromBits}
                  class="h-4 w-4 accent-[#3525CD]"
                />
              </td>
              <td class="px-3 py-2.5 text-center">
                <input
                  type="checkbox"
                  bind:checked={otherExec}
                  onchange={syncOctalFromBits}
                  class="h-4 w-4 accent-[#3525CD]"
                />
              </td>
            </tr>
          </tbody>
        </table>
      </div>

      <!-- Octal Input & Live Symbolic Preview -->
      <div class="flex items-center justify-between gap-3">
        <label class="flex items-center gap-2">
          <span class="font-medium" style="color: var(--ord-on-surface);">
            Kode Oktal:
          </span>
          <input
            type="text"
            value={octalInput}
            maxlength="4"
            oninput={(e) =>
              handleOctalTextChange((e.currentTarget as HTMLInputElement).value)}
            class="ord-input-pill ord-mono w-24 px-3.5 py-1.5 text-center text-sm font-semibold"
          />
        </label>

        <div
          class="ord-mono rounded-full border px-3.5 py-1.5 text-xs font-semibold"
          style="background-color: var(--ord-container-low); border-color: var(--ord-outline-variant); color: var(--ord-primary);"
        >
          {symbolicPreview} (0{computedMode.toString(8).padStart(3, "0")})
        </div>
      </div>

      <!-- Quick Presets -->
      <div class="flex flex-wrap items-center gap-1.5">
        {#each PRESETS as preset (preset.mode)}
          <button
            type="button"
            class="ord-mono rounded-full border px-2.5 py-1 text-[11px] font-medium transition-colors"
            style={computedMode === preset.mode
              ? "background-color: var(--ord-secondary-container); border-color: var(--ord-primary); color: var(--ord-on-secondary-container);"
              : "background-color: var(--ord-container-low); border-color: var(--ord-outline-variant); color: var(--ord-on-surface-variant);"}
            onclick={() => applyNumericMode(preset.mode)}
          >
            {preset.label}
          </button>
        {/each}
      </div>

      {#if error}
        <div
          class="rounded-[12px] border px-3 py-2 text-xs"
          style="background-color: var(--ord-error-bg); border-color: var(--ord-error-border); color: var(--ord-on-error-container);"
        >
          {error}
        </div>
      {/if}

      <div
        class="flex items-center justify-end gap-2 border-t pt-3"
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
          class="ord-btn-primary inline-flex items-center gap-1.5 px-5 py-2 text-xs disabled:opacity-50"
        >
          <Check class="h-3.5 w-3.5" />
          <span>{saving ? "Menyimpan..." : "Terapkan Permission"}</span>
        </button>
      </div>
    </form>
  </div>
</div>
