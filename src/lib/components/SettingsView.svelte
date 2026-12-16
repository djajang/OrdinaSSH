<script lang="ts">
  import { RotateCcw, Lock, Check, Sun, Moon, Upload, Download } from "@lucide/svelte";
  import { settingsStore } from "../stores/settings.svelte";
  import { vaultStore } from "../stores/vault.svelte";
  import { TERMINAL_THEMES, getTerminalTheme } from "../themes/terminalThemes";
  import CustomSelect, { type SelectOption } from "./CustomSelect.svelte";

  interface Props {
    onOpenExport?: (tab: "export" | "import") => void;
  }

  let { onOpenExport }: Props = $props();

  const s = $derived(settingsStore.terminal);
  const previewTheme = $derived(getTerminalTheme(s.themeId));

  const fontOptions = $derived.by<SelectOption[]>(() => {
    const list: SelectOption[] = [];
    if (!settingsStore.systemFonts.includes(s.fontFamily)) {
      list.push({
        value: s.fontFamily,
        label: s.fontFamily,
        fontFamily: s.fontFamily,
      });
    }
    for (const f of settingsStore.systemFonts) {
      list.push({ value: f, label: f, fontFamily: f });
    }
    return list;
  });

  function selectUiMode(mode: "dark" | "light") {
    const patch: Partial<typeof s> = { uiTheme: mode };
    if (s.themeId === "ordina-dark" && mode === "light") {
      patch.themeId = "ordina-light";
    } else if (s.themeId === "ordina-light" && mode === "dark") {
      patch.themeId = "ordina-dark";
    }
    settingsStore.update(patch);
  }
</script>

<div class="flex h-full flex-col overflow-hidden" style="background-color: var(--ord-surface);">
  <!-- Settings Subheader (Stitch) -->
  <div
    class="flex items-center justify-between gap-4 border-b px-6 py-4"
    style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
  >
    <div class="flex min-w-0 flex-col gap-1">
      <h1
        class="ord-display text-[20px] font-semibold leading-7"
        style="color: var(--ord-on-surface);"
      >
        Pengaturan
      </h1>
      <p class="text-[13px]" style="color: var(--ord-on-surface-variant);">
        Perubahan langsung diterapkan ke seluruh tab SSH &amp; Local Shell yang terbuka.
      </p>
    </div>

    <div class="flex shrink-0 items-center gap-2">
      <div
        class="mr-1 flex rounded-full border p-0.5 text-xs"
        style="background-color: var(--ord-container-low); border-color: var(--ord-outline-variant);"
      >
        <button
          type="button"
          class="inline-flex items-center gap-1.5 rounded-full px-3 py-1 font-medium transition-colors"
          style={s.uiTheme === "light"
            ? "background-color: var(--ord-card); color: var(--ord-primary); box-shadow: var(--ord-shadow-card);"
            : "color: var(--ord-on-surface-variant);"}
          onclick={() => selectUiMode("light")}
        >
          <Sun class="h-3.5 w-3.5" />
          <span>Light</span>
        </button>
        <button
          type="button"
          class="inline-flex items-center gap-1.5 rounded-full px-3 py-1 font-medium transition-colors"
          style={s.uiTheme === "dark"
            ? "background-color: var(--ord-card); color: var(--ord-primary); box-shadow: var(--ord-shadow-card);"
            : "color: var(--ord-on-surface-variant);"}
          onclick={() => selectUiMode("dark")}
        >
          <Moon class="h-3.5 w-3.5" />
          <span>Dark</span>
        </button>
      </div>

      <button
        type="button"
        class="ord-btn-secondary inline-flex items-center gap-1.5 px-3.5 py-1.5 text-xs"
        onclick={() => settingsStore.reset()}
      >
        <RotateCcw class="h-3.5 w-3.5" style="color: var(--ord-on-surface-variant);" />
        <span>Reset</span>
      </button>

      <button
        type="button"
        class="ord-btn-secondary inline-flex items-center gap-1.5 px-3.5 py-1.5 text-xs"
        onclick={() => vaultStore.lockVault()}
      >
        <Lock class="h-3.5 w-3.5" style="color: var(--ord-on-surface-variant);" />
        <span>Kunci Vault</span>
      </button>
    </div>
  </div>

  <!-- Centered Settings Cards -->
  <div class="min-h-0 flex-1 overflow-y-auto px-6 py-6">
    <div class="mx-auto flex max-w-3xl flex-col gap-4">
      <!-- Card 1: Backup, Export & Import Koneksi -->
      <section
        aria-label="Backup, Export & Import Koneksi"
        class="flex flex-wrap items-center justify-between gap-4 rounded-[16px] border p-6"
        style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
      >
        <div class="flex min-w-0 flex-col gap-1">
          <h2
            class="ord-display text-[16px] font-semibold leading-6"
            style="color: var(--ord-on-surface);"
          >
            Backup, Export &amp; Import Koneksi
          </h2>
          <p class="text-[13px]" style="color: var(--ord-on-surface-variant);">
            Ekspor vault terenkripsi (.ordina) atau OpenSSH config untuk backup &amp; pindah perangkat.
          </p>
        </div>

        <div class="flex shrink-0 items-center gap-2">
          <button
            type="button"
            class="ord-btn-secondary inline-flex items-center gap-1.5 px-3.5 py-2 text-xs"
            onclick={() => onOpenExport?.("import")}
          >
            <Download class="h-3.5 w-3.5" style="color: var(--ord-on-surface-variant);" />
            <span>Import Backup</span>
          </button>
          <button
            type="button"
            class="ord-btn-primary inline-flex items-center gap-1.5 px-4 py-2 text-xs"
            onclick={() => onOpenExport?.("export")}
          >
            <Upload class="h-3.5 w-3.5" />
            <span>Export Koneksi</span>
          </button>
        </div>
      </section>

      <!-- Card 2: Pratinjau Terminal -->
      <section
        aria-label="Pratinjau Terminal"
        class="flex flex-col gap-3 rounded-[16px] border p-6"
        style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
      >
        <div class="flex items-center justify-between gap-3">
          <h2
            class="ord-display text-[16px] font-semibold leading-6"
            style="color: var(--ord-on-surface);"
          >
            Pratinjau Terminal
          </h2>
          <span
            class="ord-mono text-xs"
            style="color: var(--ord-on-surface-variant);"
          >
            {s.fontFamily} · {s.fontSize}px · lh {s.lineHeight}
          </span>
        </div>

        <div
          class="flex flex-col gap-1 overflow-hidden rounded-[12px] border p-4"
          style:border-color="var(--ord-outline-variant)"
          style:background-color={previewTheme.background}
          style:color={previewTheme.foreground}
          style:font-family={`"${s.fontFamily}", monospace`}
          style:font-size={`${s.fontSize}px`}
          style:line-height={s.lineHeight}
          style:letter-spacing={`${s.letterSpacing}px`}
        >
          <div>
            <span style:color={previewTheme.green}>jjang@prod-api</span>:<span style:color={previewTheme.blue}>~/app</span>$ systemctl status nginx --no-pager
          </div>
          <div>
            <span style:color={previewTheme.green}>●</span> nginx.service - A high performance web server
          </div>
          <div class="pl-3" style:color={previewTheme.white}>
            Active: <span style:color={previewTheme.green}>active (running)</span> since Tue 2026-12-08 09:00:00 WIB
          </div>
          <div>
            <span style:color={previewTheme.green}>jjang@prod-api</span>:<span style:color={previewTheme.blue}>~/app</span>$ docker ps --format "table &#123;&#123;.Names&#125;&#125;"
            <span
              class="inline-block align-middle"
              class:animate-pulse={s.cursorBlink}
              style:background-color={s.cursorStyle === "underline" ? "transparent" : previewTheme.cursor}
              style:border-bottom={s.cursorStyle === "underline" ? `2px solid ${previewTheme.cursor}` : "none"}
              style:width={s.cursorStyle === "bar" ? "2px" : "0.6em"}
              style:height="1.15em"
            ></span>
          </div>
        </div>
      </section>

      <!-- Card 3: Tipografi & Kursor -->
      <section
        aria-label="Tipografi dan Kursor"
        class="flex flex-col gap-4 rounded-[16px] border p-6"
        style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
      >
        <h2
          class="ord-display text-[16px] font-semibold leading-6"
          style="color: var(--ord-on-surface);"
        >
          Tipografi &amp; Kursor
        </h2>

        <div class="grid grid-cols-1 gap-4 md:grid-cols-2">
          <div class="flex flex-col gap-1 text-xs">
            <span class="font-medium" style="color: var(--ord-on-surface-variant);">
              Font Family (Font Monospace &amp; Nerd Fonts Sistem)
            </span>
            <CustomSelect
              value={s.fontFamily}
              options={fontOptions}
              searchable={true}
              onchange={(v) => settingsStore.update({ fontFamily: v })}
            />
          </div>

          <label class="flex flex-col gap-1 text-xs">
            <span class="font-medium" style="color: var(--ord-on-surface-variant);">
              Custom Font Fallback (CSS font-family)
            </span>
            <input
              value={s.fontFamily}
              oninput={(e) =>
                settingsStore.update({
                  fontFamily: (e.currentTarget as HTMLInputElement).value,
                })}
              class="ord-input-pill w-full px-4 py-2 text-[13px]"
            />
          </label>

          <label class="flex flex-col gap-1 text-xs">
            <div class="flex items-center justify-between">
              <span class="font-medium" style="color: var(--ord-on-surface-variant);">
                Ukuran Font
              </span>
              <span class="ord-mono font-medium" style="color: var(--ord-primary);">
                {s.fontSize}px
              </span>
            </div>
            <input
              type="range"
              min="10"
              max="26"
              step="1"
              value={s.fontSize}
              oninput={(e) =>
                settingsStore.update({
                  fontSize: Number((e.currentTarget as HTMLInputElement).value),
                })}
              class="w-full accent-[#3525CD]"
            />
          </label>

          <label class="flex flex-col gap-1 text-xs">
            <div class="flex items-center justify-between">
              <span class="font-medium" style="color: var(--ord-on-surface-variant);">
                Line Height
              </span>
              <span class="ord-mono font-medium" style="color: var(--ord-primary);">
                {s.lineHeight.toFixed(2)}
              </span>
            </div>
            <input
              type="range"
              min="1"
              max="1.8"
              step="0.05"
              value={s.lineHeight}
              oninput={(e) =>
                settingsStore.update({
                  lineHeight: Number((e.currentTarget as HTMLInputElement).value),
                })}
              class="w-full accent-[#3525CD]"
            />
          </label>

          <label class="flex flex-col gap-1 text-xs">
            <div class="flex items-center justify-between">
              <span class="font-medium" style="color: var(--ord-on-surface-variant);">
                Letter Spacing
              </span>
              <span class="ord-mono font-medium" style="color: var(--ord-primary);">
                {s.letterSpacing}px
              </span>
            </div>
            <input
              type="range"
              min="-1"
              max="4"
              step="0.5"
              value={s.letterSpacing}
              oninput={(e) =>
                settingsStore.update({
                  letterSpacing: Number(
                    (e.currentTarget as HTMLInputElement).value,
                  ),
                })}
              class="w-full accent-[#3525CD]"
            />
          </label>

          <div class="flex flex-col gap-1 text-xs">
            <span class="font-medium" style="color: var(--ord-on-surface-variant);">
              Gaya Kursor
            </span>
            <div class="grid grid-cols-3 gap-1.5">
              {#each ["bar", "block", "underline"] as style}
                <button
                  type="button"
                  class="rounded-full border px-3 py-1.5 capitalize font-medium transition-colors"
                  style={s.cursorStyle === style
                    ? "background-color: var(--ord-secondary-container-soft); border-color: var(--ord-primary); color: var(--ord-primary);"
                    : "background-color: var(--ord-container-low); border-color: var(--ord-outline-variant); color: var(--ord-on-surface-variant);"}
                  onclick={() =>
                    settingsStore.update({
                      cursorStyle: style as "bar" | "block" | "underline",
                    })}
                >
                  {style}
                </button>
              {/each}
            </div>
          </div>
        </div>
      </section>

      <!-- Card 4: Skema Warna Terminal -->
      <section
        aria-label="Skema Warna Terminal"
        class="flex flex-col gap-3 rounded-[16px] border p-6"
        style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
      >
        <h2
          class="ord-display text-[16px] font-semibold leading-6"
          style="color: var(--ord-on-surface);"
        >
          Skema Warna Terminal
        </h2>

        <div class="grid grid-cols-2 gap-3 sm:grid-cols-4">
          {#each TERMINAL_THEMES as preset (preset.id)}
            {@const active = s.themeId === preset.id}
            <button
              type="button"
              class="flex flex-col gap-2 rounded-[12px] border p-3 text-left transition-colors hover:border-[var(--ord-primary)]"
              style={`background-color: ${preset.theme.background}; border-color: ${
                active ? "var(--ord-primary)" : "var(--ord-outline-variant)"
              };`}
              onclick={() => settingsStore.update({ themeId: preset.id })}
            >
              <div class="flex items-center justify-between gap-1">
                <span
                  class="truncate text-xs font-medium"
                  style:color={preset.theme.foreground}
                >
                  {preset.name}
                </span>
                {#if active}
                  <Check class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-primary);" />
                {/if}
              </div>
              <div class="flex items-center gap-1" aria-hidden="true">
                {#each [preset.theme.red, preset.theme.green, preset.theme.yellow, preset.theme.blue] as swatch}
                  <span
                    class="h-2.5 w-2.5 rounded-full"
                    style:background-color={swatch}
                  ></span>
                {/each}
              </div>
            </button>
          {/each}
        </div>
      </section>

      <!-- Card 5: Perilaku & Performa -->
      <section
        aria-label="Perilaku dan Performa"
        class="flex flex-col gap-3 rounded-[16px] border p-6"
        style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
      >
        <h2
          class="ord-display text-[16px] font-semibold leading-6"
          style="color: var(--ord-on-surface);"
        >
          Perilaku &amp; Performa
        </h2>

        <div class="grid grid-cols-1 items-start gap-4 md:grid-cols-2">
          <label class="flex flex-col gap-1 text-xs">
            <span class="font-medium" style="color: var(--ord-on-surface-variant);">
              Scrollback Buffer (baris)
            </span>
            <input
              type="number"
              min="500"
              max="50000"
              step="500"
              value={s.scrollback}
              onchange={(e) =>
                settingsStore.update({
                  scrollback: Math.max(
                    500,
                    Number((e.currentTarget as HTMLInputElement).value) || 5000,
                  ),
                })}
              class="ord-input-pill ord-mono w-full px-4 py-2 text-[13px]"
            />
          </label>

          <div class="flex flex-col gap-2 text-[13px]" style="color: var(--ord-on-surface);">
            <label class="flex cursor-pointer items-center gap-2">
              <input
                type="checkbox"
                checked={s.cursorBlink}
                onchange={(e) =>
                  settingsStore.update({
                    cursorBlink: (e.currentTarget as HTMLInputElement).checked,
                  })}
                class="h-4 w-4 rounded accent-[#3525CD]"
              />
              <span>Kursor terminal berkedip</span>
            </label>

            <label class="flex cursor-pointer items-center gap-2">
              <input
                type="checkbox"
                checked={s.copyOnSelect}
                onchange={(e) =>
                  settingsStore.update({
                    copyOnSelect: (e.currentTarget as HTMLInputElement).checked,
                  })}
                class="h-4 w-4 rounded accent-[#3525CD]"
              />
              <span>Salin otomatis saat teks diblok</span>
            </label>

            <label class="flex cursor-pointer items-center gap-2">
              <input
                type="checkbox"
                checked={s.rightClickPaste}
                onchange={(e) =>
                  settingsStore.update({
                    rightClickPaste: (e.currentTarget as HTMLInputElement).checked,
                  })}
                class="h-4 w-4 rounded accent-[#3525CD]"
              />
              <span>Klik kanan untuk paste clipboard</span>
            </label>

            <label class="flex cursor-pointer items-center gap-2">
              <input
                type="checkbox"
                checked={s.useWebgl}
                onchange={(e) =>
                  settingsStore.update({
                    useWebgl: (e.currentTarget as HTMLInputElement).checked,
                  })}
                class="h-4 w-4 rounded accent-[#3525CD]"
              />
              <span>Akselerasi GPU WebGL (tab baru; fallback otomatis di Wayland)</span>
            </label>
          </div>
        </div>
      </section>
    </div>
  </div>
</div>
