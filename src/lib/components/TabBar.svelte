<script lang="ts">
  import { onDestroy, tick } from "svelte";
  import { getCurrentWindow } from "@tauri-apps/api/window";
  import {
    PanelLeft,
    Plus,
    FolderPlus,
    FolderSync,
    Upload,
    Search,
    Code2,
    Terminal,
    RotateCw,
    CopyPlus,
    Pencil,
    X,
    XCircle,
    ArrowRightToLine,
  } from "@lucide/svelte";
  import { sessionsStore } from "../stores/sessions.svelte";
  import { vaultStore } from "../stores/vault.svelte";
  import type { WorkspaceTab } from "../types";
  import OrdinaLogo from "./OrdinaLogo.svelte";
  import WindowControls from "./WindowControls.svelte";

  interface Props {
    sidebarOpen: boolean;
    onToggleSidebar: () => void;
    onGoHome: () => void;
    onNewHost: () => void;
    onToggleAddFolder: () => void;
    onOpenExport: () => void;
    exportOpen?: boolean;
    onActivateTab: (tabId: string) => void;
    onOpenLocal: () => void;
    onOpenCommandPalette: () => void;
    onToggleSnippets: () => void;
    snippetsOpen: boolean;
    showingTerminal: boolean;
  }

  let {
    sidebarOpen,
    onToggleSidebar,
    onGoHome,
    onNewHost,
    onToggleAddFolder,
    onOpenExport,
    exportOpen = false,
    onActivateTab,
    onOpenLocal,
    onOpenCommandPalette,
    onToggleSnippets,
    snippetsOpen,
    showingTerminal,
  }: Props = $props();

  let editingTabId = $state<string | null>(null);
  let editingTitle = $state("");
  let renameInputEl: HTMLInputElement | undefined = $state();
  let tabStripEl: HTMLDivElement | undefined = $state();

  // Chrome-style horizontal tab drag-to-reorder state
  let draggingTabId = $state<string | null>(null);
  let dragOffsetX = $state(0);
  let suppressClick = false;
  let activeDrag: {
    tabId: string;
    pointerId: number;
    anchorClientX: number;
    started: boolean;
  } | null = null;

  function cleanupDragListeners() {
    window.removeEventListener("pointermove", handleTabPointerMove);
    window.removeEventListener("pointerup", handleTabPointerUp);
    window.removeEventListener("pointercancel", handleTabPointerUp);
  }

  function handleTabPointerDown(e: PointerEvent, tab: WorkspaceTab) {
    if (e.button !== 0) return;
    if (editingTabId !== null) return;
    if (sessionsStore.tabs.length <= 1) return;
    const target = e.target as HTMLElement | null;
    if (target?.closest("button, input")) return;

    activeDrag = {
      tabId: tab.id,
      pointerId: e.pointerId,
      anchorClientX: e.clientX,
      started: false,
    };

    window.addEventListener("pointermove", handleTabPointerMove);
    window.addEventListener("pointerup", handleTabPointerUp);
    window.addEventListener("pointercancel", handleTabPointerUp);
  }

  function handleTabPointerMove(e: PointerEvent) {
    if (!activeDrag || e.pointerId !== activeDrag.pointerId) return;

    let dx = e.clientX - activeDrag.anchorClientX;
    if (!activeDrag.started) {
      if (Math.abs(dx) < 5) return;
      activeDrag.started = true;
      draggingTabId = activeDrag.tabId;
      closeContextMenu();
      onActivateTab(activeDrag.tabId);
    }

    if (!tabStripEl) return;

    const stripRect = tabStripEl.getBoundingClientRect();
    const edgeZone = 36;
    if (e.clientX < stripRect.left + edgeZone && tabStripEl.scrollLeft > 0) {
      const prevScroll = tabStripEl.scrollLeft;
      tabStripEl.scrollLeft = Math.max(0, prevScroll - 12);
      activeDrag.anchorClientX += tabStripEl.scrollLeft - prevScroll;
      dx = e.clientX - activeDrag.anchorClientX;
    } else if (
      e.clientX > stripRect.right - edgeZone &&
      tabStripEl.scrollLeft < tabStripEl.scrollWidth - tabStripEl.clientWidth
    ) {
      const prevScroll = tabStripEl.scrollLeft;
      tabStripEl.scrollLeft = Math.min(
        tabStripEl.scrollWidth - tabStripEl.clientWidth,
        prevScroll + 12,
      );
      activeDrag.anchorClientX += tabStripEl.scrollLeft - prevScroll;
      dx = e.clientX - activeDrag.anchorClientX;
    }

    const tabEls = Array.from(
      tabStripEl.querySelectorAll<HTMLElement>("[data-tab-id]"),
    );
    let idx = sessionsStore.tabs.findIndex((t) => t.id === activeDrag?.tabId);
    if (idx === -1 || tabEls.length !== sessionsStore.tabs.length) return;

    const widths = tabEls.map((el) => el.offsetWidth);
    const gap =
      tabEls.length > 1
        ? Math.max(
            0,
            tabEls[1].offsetLeft - (tabEls[0].offsetLeft + tabEls[0].offsetWidth),
          )
        : 4;

    while (true) {
      if (dx > 0 && idx < widths.length - 1) {
        const nextWidth = widths[idx + 1];
        const threshold = gap + nextWidth / 2;
        if (dx > threshold) {
          const step = nextWidth + gap;
          sessionsStore.moveTab(idx, idx + 1);
          [widths[idx], widths[idx + 1]] = [widths[idx + 1], widths[idx]];
          activeDrag.anchorClientX += step;
          dx -= step;
          idx += 1;
          continue;
        }
      } else if (dx < 0 && idx > 0) {
        const prevWidth = widths[idx - 1];
        const threshold = gap + prevWidth / 2;
        if (dx < -threshold) {
          const step = prevWidth + gap;
          sessionsStore.moveTab(idx, idx - 1);
          [widths[idx], widths[idx - 1]] = [widths[idx - 1], widths[idx]];
          activeDrag.anchorClientX -= step;
          dx += step;
          idx -= 1;
          continue;
        }
      }
      break;
    }

    if (idx === 0 && dx < 0) {
      dx = Math.max(-6, dx * 0.2);
    } else if (idx === widths.length - 1 && dx > 0) {
      dx = Math.min(6, dx * 0.2);
    }

    dragOffsetX = dx;
  }

  function handleTabPointerUp(e: PointerEvent) {
    if (!activeDrag || e.pointerId !== activeDrag.pointerId) return;
    const wasDragging = activeDrag.started;
    cleanupDragListeners();
    activeDrag = null;
    draggingTabId = null;
    dragOffsetX = 0;
    if (wasDragging) {
      suppressClick = true;
      setTimeout(() => {
        suppressClick = false;
      }, 0);
    }
  }

  // Custom Ordina Tab Context Menu
  let contextMenu = $state<{ tab: WorkspaceTab; x: number; y: number } | null>(
    null,
  );
  let menuEl: HTMLDivElement | undefined = $state();

  async function beginRename(tab: WorkspaceTab) {
    sessionsStore.setRenamingTab(tab.id);
    editingTabId = tab.id;
    editingTitle = tab.title;
    await tick();
    requestAnimationFrame(() => {
      renameInputEl?.focus();
      renameInputEl?.select();
    });
  }

  function commitRename() {
    const targetId = editingTabId;
    if (!targetId) return;
    editingTabId = null;
    sessionsStore.setRenamingTab(null);
    sessionsStore.renameTab(targetId, editingTitle);
    if (sessionsStore.activeTabId === targetId) {
      setTimeout(() => sessionsStore.focusActiveTerminal(), 15);
    }
  }

  function cancelRename() {
    const targetId = editingTabId;
    if (!targetId) return;
    editingTabId = null;
    sessionsStore.setRenamingTab(null);
    if (sessionsStore.activeTabId === targetId) {
      setTimeout(() => sessionsStore.focusActiveTerminal(), 15);
    }
  }

  function closeContextMenu() {
    contextMenu = null;
    window.removeEventListener("mousedown", handleOutsideMenuClick, true);
    window.removeEventListener("keydown", handleMenuKeydown);
    window.removeEventListener("resize", closeContextMenu);
  }

  function handleOutsideMenuClick(e: MouseEvent) {
    if (menuEl?.contains(e.target as Node)) return;
    closeContextMenu();
  }

  function handleMenuKeydown(e: KeyboardEvent) {
    if (e.key === "Escape") {
      e.preventDefault();
      closeContextMenu();
    }
  }

  function openTabContextMenu(e: MouseEvent, tab: WorkspaceTab) {
    e.preventDefault();
    e.stopPropagation();
    const menuWidth = 205;
    const menuHeight = 235;
    const x = Math.min(e.clientX, window.innerWidth - menuWidth - 8);
    const y = Math.min(e.clientY, window.innerHeight - menuHeight - 8);
    contextMenu = { tab, x: Math.max(8, x), y: Math.max(8, y) };

    window.addEventListener("mousedown", handleOutsideMenuClick, true);
    window.addEventListener("keydown", handleMenuKeydown);
    window.addEventListener("resize", closeContextMenu);
  }

  onDestroy(() => {
    sessionsStore.setRenamingTab(null);
    cleanupDragListeners();
    window.removeEventListener("mousedown", handleOutsideMenuClick, true);
    window.removeEventListener("keydown", handleMenuKeydown);
    window.removeEventListener("resize", closeContextMenu);
  });

  function handleTitlebarMouseDown(e: MouseEvent) {
    if (e.button !== 0) return;
    if (e.target !== e.currentTarget) return;
    getCurrentWindow().startDragging().catch(() => {});
  }

  function handleTitlebarDblClick(e: MouseEvent) {
    if (e.target !== e.currentTarget) return;
    getCurrentWindow().toggleMaximize().catch(() => {});
  }

  const contextTabIndex = $derived(
    contextMenu
      ? sessionsStore.tabs.findIndex((t) => t.id === contextMenu?.tab.id)
      : -1,
  );
  const hasOtherTabs = $derived(sessionsStore.tabs.length > 1);
  const hasTabsToRight = $derived(
    contextTabIndex >= 0 && contextTabIndex < sessionsStore.tabs.length - 1,
  );
</script>

<!-- svelte-ignore a11y_no_static_element_interactions -->
<header
  data-tauri-drag-region
  class="flex h-12 shrink-0 select-none items-center justify-between border-b"
  style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
  onmousedown={handleTitlebarMouseDown}
  ondblclick={handleTitlebarDblClick}
>
  <!-- Left Brand & Quick Host Actions (Aligned with w-64 Sidebar per Stitch) -->
  <div
    data-tauri-drag-region
    class="flex h-full w-64 shrink-0 items-center justify-between gap-2 border-r px-3"
    style="border-color: var(--ord-outline-variant);"
    onmousedown={handleTitlebarMouseDown}
    ondblclick={handleTitlebarDblClick}
  >
    <button
      type="button"
      class="flex min-w-0 shrink-0 items-center gap-1.5 text-left"
      onclick={onGoHome}
      title="Beranda Ordina SSH"
    >
      <OrdinaLogo size={24} />
      <span
        class="ord-display text-[16px] font-semibold leading-6"
        style="color: var(--ord-on-surface);"
      >
        Ordina
      </span>
      <span
        class="rounded-[6px] px-1.5 py-0.5 text-[11px] font-medium leading-3.5"
        style="background-color: var(--ord-secondary-container); color: var(--ord-on-secondary-container);"
      >
        SSH
      </span>
    </button>

    <div class="flex shrink-0 items-center gap-1">
      <button
        type="button"
        class="inline-flex h-6 w-6 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-on-surface)]"
        style="color: var(--ord-on-surface-variant);"
        title="Tambah host baru"
        aria-label="Tambah host baru"
        onclick={onNewHost}
      >
        <Plus class="h-3.5 w-3.5" />
      </button>

      <button
        type="button"
        class="inline-flex h-6 w-6 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-on-surface)]"
        style="color: var(--ord-on-surface-variant);"
        title="Buat grup folder"
        aria-label="Buat grup folder"
        onclick={onToggleAddFolder}
      >
        <FolderPlus class="h-3.5 w-3.5" />
      </button>

      <button
        type="button"
        class="inline-flex h-6 w-6 items-center justify-center rounded-[8px] transition-colors"
        style={exportOpen
          ? "background-color: var(--ord-secondary-container); color: var(--ord-on-secondary-container);"
          : "color: var(--ord-on-surface-variant);"}
        title="Export dan Import koneksi"
        aria-label="Export dan Import koneksi"
        onclick={onOpenExport}
      >
        <Upload class="h-3.5 w-3.5" />
      </button>
    </div>
  </div>

  <!-- Center Session Tabs & Right Global Actions -->
  <div
    data-tauri-drag-region
    class="flex h-full min-w-0 flex-1 items-center justify-between gap-3 px-3"
    onmousedown={handleTitlebarMouseDown}
    ondblclick={handleTitlebarDblClick}
  >
    <div
      bind:this={tabStripEl}
      data-tauri-drag-region
      class="flex min-w-0 flex-1 items-center gap-1.5 overflow-x-auto"
      onmousedown={handleTitlebarMouseDown}
      ondblclick={handleTitlebarDblClick}
    >
      <button
        type="button"
        class="inline-flex h-8 w-8 shrink-0 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-on-surface)]"
        style={sidebarOpen
          ? "color: var(--ord-on-surface-variant);"
          : "background-color: var(--ord-secondary-container); color: var(--ord-on-secondary-container);"}
        title="Sembunyikan atau tampilkan sidebar (Ctrl+Shift+B)"
        aria-label="Sembunyikan atau tampilkan sidebar"
        onclick={onToggleSidebar}
      >
        <PanelLeft class="h-4 w-4" />
      </button>

      <div
        role="tablist"
        aria-label="Sesi terminal aktif"
        class="flex min-w-0 items-center gap-1"
      >
        {#each sessionsStore.tabs as tab (tab.id)}
          {@const active = showingTerminal && sessionsStore.activeTabId === tab.id}
          {@const isDragging = draggingTabId === tab.id}
          {@const status = sessionsStore.getTabStatus(tab)}
          {@const paneCount = sessionsStore.getPaneCount(tab)}
          <!-- svelte-ignore a11y_click_events_have_key_events -->
          <div
            role="tab"
            tabindex={active ? 0 : -1}
            aria-selected={active}
            data-tab-id={tab.id}
            class={`group inline-flex max-w-[220px] shrink-0 select-none items-center gap-2 rounded-full border px-3 py-1 text-xs font-medium ${
              isDragging
                ? "cursor-grabbing"
                : "cursor-pointer transition-colors hover:bg-[var(--ord-container-low)]"
            }`}
            style={`${
              active
                ? "background-color: var(--ord-secondary-container); border-color: var(--ord-primary-border); color: var(--ord-on-secondary-container);"
                : "border-color: transparent; color: var(--ord-on-surface-variant);"
            }${
              isDragging
                ? ` position: relative; z-index: 30; transform: translateX(${dragOffsetX}px); box-shadow: var(--ord-shadow-pop);`
                : ""
            }`}
            onpointerdown={(e) => handleTabPointerDown(e, tab)}
            onclick={() => {
              if (!suppressClick && editingTabId !== tab.id) {
                onActivateTab(tab.id);
              }
            }}
            ondblclick={(e) => {
              e.stopPropagation();
              beginRename(tab);
            }}
            oncontextmenu={(e) => openTabContextMenu(e, tab)}
            onauxclick={(e) => {
              if (e.button === 1) {
                e.preventDefault();
                sessionsStore.closeTab(tab.id);
              }
            }}
          >
            <span
              class="h-2 w-2 shrink-0 rounded-full"
              class:animate-pulse={status === "connecting"}
              style:background-color={status === "connected"
                ? "var(--ord-success)"
                : status === "connecting"
                  ? "var(--ord-warning)"
                  : status === "error"
                    ? "var(--ord-error)"
                    : "var(--ord-outline)"}
            ></span>

            {#if tab.kind === "local"}
              <Terminal class="h-3 w-3 shrink-0" style="color: var(--ord-primary);" />
            {:else if tab.kind === "sftp"}
              <FolderSync class="h-3 w-3 shrink-0" style="color: var(--ord-primary);" />
            {/if}

            {#if editingTabId === tab.id}
              <input
                bind:this={renameInputEl}
                type="text"
                bind:value={editingTitle}
                class="w-28 select-text rounded-[6px] px-1.5 py-0.5 text-xs outline-none ring-1"
                style="background-color: var(--ord-card); color: var(--ord-on-surface); --tw-ring-color: var(--ord-primary);"
                onpointerdown={(e) => e.stopPropagation()}
                onmousedown={(e) => e.stopPropagation()}
                onclick={(e) => e.stopPropagation()}
                ondblclick={(e) => e.stopPropagation()}
                onblur={commitRename}
                onkeydown={(e) => {
                  e.stopPropagation();
                  if (e.key === "Enter") {
                    e.preventDefault();
                    commitRename();
                  } else if (e.key === "Escape") {
                    e.preventDefault();
                    cancelRename();
                  }
                }}
              />
            {:else}
              <span class="truncate">{tab.title}</span>
            {/if}

            {#if paneCount > 1}
              <span
                class="ord-mono rounded-full px-1.5 text-[10px] font-semibold"
                style="background-color: var(--ord-card); color: var(--ord-on-surface);"
              >
                {paneCount}
              </span>
            {/if}

            {#if status === "disconnected" || status === "error"}
              <button
                type="button"
                class="rounded-full p-0.5 transition-colors hover:bg-[var(--ord-card)]"
                style="color: var(--ord-primary);"
                title="Sambungkan ulang tab ini"
                onclick={(e) => {
                  e.stopPropagation();
                  onActivateTab(tab.id);
                  sessionsStore.reconnectTab(tab.id);
                }}
              >
                <RotateCw class="h-3 w-3" />
              </button>
            {/if}

            <button
              type="button"
              class="rounded-full p-0.5 opacity-75 transition-opacity hover:opacity-100"
              title="Tutup tab"
              onclick={(e) => {
                e.stopPropagation();
                sessionsStore.closeTab(tab.id);
              }}
            >
              <X class="h-3.5 w-3.5" />
            </button>
          </div>
        {/each}

        <button
          type="button"
          class="inline-flex h-7 w-7 shrink-0 items-center justify-center rounded-full transition-colors hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-on-surface)]"
          style="color: var(--ord-on-surface-variant);"
          title="Sesi Local Shell baru"
          aria-label="Sesi baru"
          onclick={onOpenLocal}
        >
          <Plus class="h-3.5 w-3.5" />
        </button>
      </div>
    </div>

    <!-- Global Quick Search, Snippets Toggle & Window Controls -->
    <div class="flex shrink-0 items-center gap-2">
      <button
        type="button"
        class="inline-flex items-center gap-2 rounded-[8px] border px-3 py-1 text-xs font-medium transition-colors hover:text-[var(--ord-on-surface)]"
        style="background-color: var(--ord-container-low); border-color: var(--ord-outline-variant); color: var(--ord-on-surface-variant);"
        title="Cari cepat (Ctrl+K)"
        onclick={onOpenCommandPalette}
      >
        <Search class="h-3.5 w-3.5" />
        <span class="hidden sm:inline">Cari cepat</span>
        <kbd
          class="ord-mono rounded-[6px] border px-1.5 py-0.5 text-[11px]"
          style="background-color: var(--ord-card); border-color: var(--ord-outline-variant); color: var(--ord-on-surface-variant);"
        >
          Ctrl+K
        </kbd>
      </button>

      <button
        type="button"
        aria-expanded={snippetsOpen}
        class="inline-flex items-center gap-1.5 rounded-[8px] border px-3 py-1 text-[13px] font-semibold transition-colors"
        style={snippetsOpen
          ? "background-color: var(--ord-secondary-container); border-color: var(--ord-primary-border); color: var(--ord-on-secondary-container);"
          : "background-color: var(--ord-container-low); border-color: var(--ord-outline-variant); color: var(--ord-on-surface-variant);"}
        title="Panel Snippets (Ctrl+Shift+S)"
        onclick={onToggleSnippets}
      >
        <Code2 class="h-3.5 w-3.5" />
        <span class="hidden md:inline">Snippets</span>
      </button>

      <div
        class="mx-1 h-5 w-px shrink-0"
        style="background-color: var(--ord-outline-variant);"
      ></div>

      <WindowControls />
    </div>
  </div>
</header>

{#if contextMenu}
  {@const tab = contextMenu.tab}
  <div
    bind:this={menuEl}
    class="fixed z-[120] w-52 overflow-hidden rounded-[12px] border p-1.5 text-xs"
    style={`left: ${contextMenu.x}px; top: ${contextMenu.y}px; background-color: var(--ord-card); border-color: var(--ord-outline-variant); box-shadow: var(--ord-shadow-pop); color: var(--ord-on-surface);`}
  >
    <button
      type="button"
      class="flex w-full items-center gap-2.5 rounded-[8px] px-2.5 py-1.5 text-left transition-colors hover:bg-[var(--ord-container-low)]"
      onclick={() => {
        onActivateTab(tab.id);
        sessionsStore.reconnectTab(tab.id);
        closeContextMenu();
      }}
    >
      <RotateCw class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-primary);" />
      <span>Reconnect</span>
    </button>

    <button
      type="button"
      class="flex w-full items-center gap-2.5 rounded-[8px] px-2.5 py-1.5 text-left transition-colors hover:bg-[var(--ord-container-low)]"
      onclick={() => {
        const ok = sessionsStore.duplicateTab(tab.id, vaultStore.hosts);
        if (ok && sessionsStore.activeTabId) {
          onActivateTab(sessionsStore.activeTabId);
        }
        closeContextMenu();
      }}
    >
      <CopyPlus class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-primary);" />
      <span>Duplikat Tab</span>
    </button>

    <button
      type="button"
      class="flex w-full items-center gap-2.5 rounded-[8px] px-2.5 py-1.5 text-left transition-colors hover:bg-[var(--ord-container-low)]"
      onclick={() => {
        closeContextMenu();
        beginRename(tab);
      }}
    >
      <Pencil class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-on-surface-variant);" />
      <span>Ganti Nama Tab</span>
    </button>

    <div
      class="my-1 h-px w-full"
      style="background-color: var(--ord-outline-variant);"
    ></div>

    <button
      type="button"
      class="flex w-full items-center gap-2.5 rounded-[8px] px-2.5 py-1.5 text-left transition-colors hover:bg-[var(--ord-error-bg)] hover:text-[var(--ord-on-error-container)]"
      onclick={() => {
        sessionsStore.closeTab(tab.id);
        closeContextMenu();
      }}
    >
      <X class="h-3.5 w-3.5 shrink-0" />
      <span>Tutup Tab</span>
    </button>

    <button
      type="button"
      disabled={!hasOtherTabs}
      class="flex w-full items-center gap-2.5 rounded-[8px] px-2.5 py-1.5 text-left transition-colors hover:bg-[var(--ord-container-low)] disabled:opacity-40"
      onclick={() => {
        sessionsStore.closeOtherTabs(tab.id);
        closeContextMenu();
      }}
    >
      <XCircle class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-on-surface-variant);" />
      <span>Tutup Tab Lain</span>
    </button>

    <button
      type="button"
      disabled={!hasTabsToRight}
      class="flex w-full items-center gap-2.5 rounded-[8px] px-2.5 py-1.5 text-left transition-colors hover:bg-[var(--ord-container-low)] disabled:opacity-40"
      onclick={() => {
        sessionsStore.closeTabsToRight(tab.id);
        closeContextMenu();
      }}
    >
      <ArrowRightToLine class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-on-surface-variant);" />
      <span>Tutup Tab di Kanan</span>
    </button>
  </div>
{/if}
