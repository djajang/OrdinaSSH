<script lang="ts">
  import { onDestroy } from "svelte";
  import { ChevronDown, Check, Search } from "@lucide/svelte";

  export interface SelectOption {
    value: string;
    label: string;
    sublabel?: string;
    fontFamily?: string;
  }

  interface Props {
    value: string;
    options: SelectOption[];
    placeholder?: string;
    searchable?: boolean;
    onchange?: (value: string) => void;
  }

  let {
    value = $bindable(""),
    options,
    placeholder = "Select...",
    searchable = false,
    onchange,
  }: Props = $props();

  let open = $state(false);
  let query = $state("");
  let highlightedIndex = $state(0);
  let triggerEl: HTMLButtonElement | undefined = $state();
  let menuEl: HTMLDivElement | undefined = $state();
  let searchEl: HTMLInputElement | undefined = $state();

  let menuStyle = $state("");

  const selectedOption = $derived(options.find((o) => o.value === value));

  const filteredOptions = $derived.by(() => {
    const q = query.trim().toLowerCase();
    if (!searchable || !q) return options;
    return options.filter(
      (o) =>
        o.label.toLowerCase().includes(q) ||
        (o.sublabel?.toLowerCase().includes(q) ?? false),
    );
  });

  function updatePosition() {
    if (!triggerEl) return;
    const rect = triggerEl.getBoundingClientRect();
    const spaceBelow = window.innerHeight - rect.bottom - 12;
    const spaceAbove = rect.top - 12;
    const preferUp = spaceBelow < 210 && spaceAbove > spaceBelow;
    const maxHeight = Math.min(260, Math.max(120, preferUp ? spaceAbove : spaceBelow));

    if (preferUp) {
      menuStyle = `position:fixed; left:${rect.left}px; bottom:${window.innerHeight - rect.top + 4}px; width:${rect.width}px; max-height:${maxHeight}px;`;
    } else {
      menuStyle = `position:fixed; left:${rect.left}px; top:${rect.bottom + 4}px; width:${rect.width}px; max-height:${maxHeight}px;`;
    }
  }

  function openMenu() {
    updatePosition();
    open = true;
    query = "";
    const curIdx = options.findIndex((o) => o.value === value);
    highlightedIndex = curIdx >= 0 ? curIdx : 0;

    window.addEventListener("mousedown", handleOutsideClick, true);
    window.addEventListener("resize", closeMenu);
    window.addEventListener("scroll", handleScroll, true);

    if (searchable) {
      setTimeout(() => searchEl?.focus(), 10);
    }
  }

  function closeMenu() {
    open = false;
    window.removeEventListener("mousedown", handleOutsideClick, true);
    window.removeEventListener("resize", closeMenu);
    window.removeEventListener("scroll", handleScroll, true);
  }

  function handleOutsideClick(e: MouseEvent) {
    const target = e.target as Node;
    if (triggerEl?.contains(target) || menuEl?.contains(target)) return;
    closeMenu();
  }

  function handleScroll(e: Event) {
    const target = e.target as Node | null;
    if (target && menuEl?.contains(target)) return;
    updatePosition();
  }

  function pick(opt: SelectOption) {
    value = opt.value;
    onchange?.(opt.value);
    closeMenu();
    triggerEl?.focus();
  }

  function handleKeydown(e: KeyboardEvent) {
    if (!open) {
      if (e.key === "Enter" || e.key === " " || e.key === "ArrowDown") {
        e.preventDefault();
        openMenu();
      }
      return;
    }

    if (e.key === "Escape") {
      e.preventDefault();
      e.stopPropagation();
      closeMenu();
      triggerEl?.focus();
    } else if (e.key === "ArrowDown") {
      e.preventDefault();
      if (filteredOptions.length > 0) {
        highlightedIndex = (highlightedIndex + 1) % filteredOptions.length;
      }
    } else if (e.key === "ArrowUp") {
      e.preventDefault();
      if (filteredOptions.length > 0) {
        highlightedIndex =
          (highlightedIndex - 1 + filteredOptions.length) %
          filteredOptions.length;
      }
    } else if (e.key === "Enter") {
      e.preventDefault();
      const opt = filteredOptions[highlightedIndex];
      if (opt) pick(opt);
    }
  }

  onDestroy(() => {
    window.removeEventListener("mousedown", handleOutsideClick, true);
    window.removeEventListener("resize", closeMenu);
    window.removeEventListener("scroll", handleScroll, true);
  });
</script>

<div class="relative w-full">
  <button
    bind:this={triggerEl}
    type="button"
    class="flex w-full items-center justify-between gap-2 rounded-full border px-4 py-2 text-left text-[13px] transition-colors outline-none"
    style={open
      ? "background-color: var(--ord-container-low); border-color: var(--ord-primary); box-shadow: 0 0 0 2px var(--ord-primary-ring);"
      : "background-color: var(--ord-container-low); border-color: var(--ord-outline-variant);"}
    onclick={() => (open ? closeMenu() : openMenu())}
    onkeydown={handleKeydown}
  >
    <span
      class="truncate"
      style={selectedOption
        ? "color: var(--ord-on-surface);"
        : "color: var(--ord-outline);"}
      style:font-family={selectedOption?.fontFamily
        ? `"${selectedOption.fontFamily}", monospace`
        : undefined}
    >
      {selectedOption ? selectedOption.label : placeholder}
    </span>
    <ChevronDown
      class={`h-3.5 w-3.5 shrink-0 transition-transform duration-150 ${
        open ? "rotate-180" : ""
      }`}
      style={open ? "color: var(--ord-primary);" : "color: var(--ord-outline);"}
    />
  </button>

  {#if open}
    <div
      bind:this={menuEl}
      style={`${menuStyle} background-color: var(--ord-card); border-color: var(--ord-outline-strong); box-shadow: var(--ord-shadow-pop);`}
      class="z-[100] flex flex-col overflow-hidden rounded-[14px] border"
    >
      {#if searchable}
        <div
          class="flex shrink-0 items-center gap-2 border-b px-2.5 py-2"
          style="background-color: var(--ord-container-low); border-color: var(--ord-outline-variant);"
        >
          <Search class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-outline);" />
          <input
            bind:this={searchEl}
            bind:value={query}
            placeholder="Cari..."
            class="w-full bg-transparent text-xs outline-none placeholder:text-[var(--ord-outline)]"
            style="color: var(--ord-on-surface);"
            onkeydown={handleKeydown}
            oninput={() => (highlightedIndex = 0)}
          />
        </div>
      {/if}

      <div class="min-h-0 flex-1 overflow-y-auto p-1">
        {#if filteredOptions.length === 0}
          <div class="px-3 py-4 text-center text-xs" style="color: var(--ord-outline);">
            Tidak ada pilihan yang cocok
          </div>
        {:else}
          {#each filteredOptions as opt, idx (opt.value)}
            {@const isSelected = opt.value === value}
            {@const isHighlighted = idx === highlightedIndex}
            <button
              type="button"
              class="flex w-full items-center justify-between gap-2 rounded-[10px] px-2.5 py-1.5 text-left text-xs transition-colors"
              style={isSelected
                ? "background-color: var(--ord-primary-tint); color: var(--ord-primary);"
                : isHighlighted
                  ? "background-color: var(--ord-container-low); color: var(--ord-on-surface);"
                  : "color: var(--ord-on-surface);"}
              onmouseenter={() => (highlightedIndex = idx)}
              onclick={() => pick(opt)}
            >
              <div class="min-w-0 flex-1">
                <div
                  class="truncate font-medium"
                  style:font-family={opt.fontFamily
                    ? `"${opt.fontFamily}", monospace`
                    : undefined}
                >
                  {opt.label}
                </div>
                {#if opt.sublabel}
                  <div
                    class="ord-mono truncate text-[10px]"
                    style="color: var(--ord-on-surface-variant);"
                  >
                    {opt.sublabel}
                  </div>
                {/if}
              </div>

              {#if isSelected}
                <Check class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-primary);" />
              {/if}
            </button>
          {/each}
        {/if}
      </div>
    </div>
  {/if}
</div>
