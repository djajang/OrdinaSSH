<script lang="ts">
  import { onDestroy } from "svelte";
  import {
    Plus,
    Search,
    ChevronRight,
    ChevronDown,
    Terminal,
    Columns2,
    Copy,
    Pencil,
    Trash2,
    KeyRound,
    Settings,
    LockOpen,
    Folder,
    FolderSync,
    Sun,
    Moon,
    ArrowUpRight,
  } from "@lucide/svelte";
  import { vaultStore } from "../stores/vault.svelte";
  import { sessionsStore } from "../stores/sessions.svelte";
  import { settingsStore } from "../stores/settings.svelte";
  import type { Host } from "../types";

  export type PanelMode = "terminal" | "keychain" | "snippets" | "settings";

  interface Props {
    activePanel: PanelMode;
    addingGroup?: boolean;
    onSelectPanel: (panel: PanelMode) => void;
    onNewHost: (defaultGroupId?: string | null) => void;
    onEditHost: (host: Host) => void;
    onOpenImport: () => void;
  }

  let {
    activePanel,
    addingGroup = $bindable(false),
    onSelectPanel,
    onNewHost,
    onEditHost,
    onOpenImport,
  }: Props = $props();

  let search = $state("");
  let selectedHostId = $state<string | null>(null);
  let collapsedGroups = $state<Record<string, boolean>>({});
  let newGroupName = $state("");
  let hostMenu = $state<{ host: Host; x: number; y: number } | null>(null);
  let hostMenuEl: HTMLDivElement | undefined = $state();

  function closeHostMenu() {
    hostMenu = null;
    window.removeEventListener("mousedown", handleOutsideHostMenu, true);
    window.removeEventListener("keydown", handleHostMenuKeydown);
    window.removeEventListener("resize", closeHostMenu);
  }

  function handleOutsideHostMenu(e: MouseEvent) {
    if (hostMenuEl?.contains(e.target as Node)) return;
    closeHostMenu();
  }

  function handleHostMenuKeydown(e: KeyboardEvent) {
    if (e.key === "Escape") {
      e.preventDefault();
      closeHostMenu();
    }
  }

  function openHostContextMenu(e: MouseEvent, host: Host) {
    e.preventDefault();
    e.stopPropagation();
    selectedHostId = host.id;
    const menuWidth = 205;
    const menuHeight = 230;
    const x = Math.min(e.clientX, window.innerWidth - menuWidth - 8);
    const y = Math.min(e.clientY, window.innerHeight - menuHeight - 8);
    hostMenu = { host, x: Math.max(8, x), y: Math.max(8, y) };

    window.addEventListener("mousedown", handleOutsideHostMenu, true);
    window.addEventListener("keydown", handleHostMenuKeydown);
    window.addEventListener("resize", closeHostMenu);
  }

  async function handleDuplicateHost(host: Host) {
    const duplicated = await vaultStore.duplicateHost(host);
    selectedHostId = duplicated.id;
  }

  onDestroy(() => {
    closeHostMenu();
  });

  const q = $derived(search.trim().toLowerCase());

  const matchesSearch = (h: Host) => {
    if (!q) return true;
    return `${h.label} ${h.hostname} ${h.username} ${h.tags.join(" ")}`
      .toLowerCase()
      .includes(q);
  };

  const ungroupedHosts = $derived(
    vaultStore.hosts.filter((h) => !h.group_id && matchesSearch(h)),
  );

  function hostsInGroup(groupId: string): Host[] {
    return vaultStore.hosts.filter(
      (h) => h.group_id === groupId && matchesSearch(h),
    );
  }

  function toggleGroup(id: string) {
    collapsedGroups = { ...collapsedGroups, [id]: !collapsedGroups[id] };
  }

  async function submitNewGroup(e: SubmitEvent) {
    e.preventDefault();
    if (!newGroupName.trim()) return;
    await vaultStore.saveGroup({
      name: newGroupName.trim(),
      color: "#3525CD",
    });
    newGroupName = "";
    addingGroup = false;
  }

  function connectHost(host: Host) {
    onSelectPanel("terminal");
    sessionsStore.openSshTab(host);
  }

  function openHostSftp(host: Host) {
    onSelectPanel("terminal");
    sessionsStore.openSftpTab(host);
  }

  function splitHost(host: Host) {
    onSelectPanel("terminal");
    sessionsStore.splitActivePane("horizontal", { kind: "ssh", host });
  }

  function openLocal() {
    onSelectPanel("terminal");
    sessionsStore.openLocalTab();
  }

  function splitLocal() {
    onSelectPanel("terminal");
    sessionsStore.splitActivePane("horizontal", { kind: "local" });
  }

  const hasActiveTerminal = $derived(
    activePanel === "terminal" &&
      sessionsStore.activeTabId !== null &&
      sessionsStore.activeTab?.kind !== "sftp",
  );
  const isDark = $derived(settingsStore.terminal.uiTheme === "dark");

  const connectedHostIds = $derived(
    new Set(
      Object.values(sessionsStore.sessions)
        .filter(
          (s) =>
            (s.kind === "ssh" || s.kind === "sftp") &&
            s.status === "connected" &&
            s.hostId,
        )
        .map((s) => s.hostId!),
    ),
  );

  const activeSessionHostId = $derived(
    activePanel === "terminal" ? (sessionsStore.activeSession?.hostId ?? null) : null,
  );
</script>

{#snippet hostRow(host: Host)}
  {@const isHighlighted =
    activeSessionHostId === host.id || selectedHostId === host.id}
  {@const isConnected = connectedHostIds.has(host.id)}
  <!-- svelte-ignore a11y_click_events_have_key_events -->
  <!-- svelte-ignore a11y_no_static_element_interactions -->
  <div
    class="group flex cursor-pointer items-center justify-between gap-1 rounded-[8px] px-2 py-1.5 transition-colors hover:bg-[var(--ord-container-low)]"
    style={isHighlighted
      ? "background-color: var(--ord-secondary-container-soft);"
      : undefined}
    title="Klik 2x untuk konek, klik kanan untuk opsi"
    onclick={() => (selectedHostId = host.id)}
    ondblclick={() => connectHost(host)}
    oncontextmenu={(e) => openHostContextMenu(e, host)}
  >
    <div class="flex min-w-0 items-start gap-2">
      <span
        class="mt-1.5 h-2 w-2 shrink-0 rounded-full"
        style:background-color={isConnected
          ? "var(--ord-success)"
          : host.color || "var(--ord-primary)"}
      ></span>
      <div class="flex min-w-0 flex-col">
        <span
          class="truncate text-[12px] font-medium leading-4"
          style={isHighlighted
            ? "color: var(--ord-on-secondary-container);"
            : "color: var(--ord-on-surface);"}
        >
          {host.label}
        </span>
        <span
          class="ord-mono truncate text-[12px] leading-4"
          style="color: var(--ord-on-surface-variant);"
        >
          {host.username}@{host.hostname}
        </span>
      </div>
    </div>

    <div
      class={`shrink-0 items-center gap-0.5 ${
        selectedHostId === host.id ? "flex" : "hidden group-hover:flex"
      }`}
      ondblclick={(e) => e.stopPropagation()}
    >
      <button
        type="button"
        class="rounded-[6px] p-1 hover:bg-[var(--ord-container)]"
        style="color: var(--ord-on-surface-variant);"
        title="Buka SFTP File Manager"
        onclick={(e) => {
          e.stopPropagation();
          openHostSftp(host);
        }}
      >
        <FolderSync class="h-3 w-3" />
      </button>
      {#if hasActiveTerminal}
        <button
          type="button"
          class="rounded-[6px] p-1 hover:bg-[var(--ord-container)]"
          style="color: var(--ord-on-surface-variant);"
          title="Split kanan"
          onclick={(e) => {
            e.stopPropagation();
            splitHost(host);
          }}
        >
          <Columns2 class="h-3 w-3" />
        </button>
      {/if}
      <button
        type="button"
        class="rounded-[6px] p-1 hover:bg-[var(--ord-container)]"
        style="color: var(--ord-on-surface-variant);"
        title="Duplikat host"
        onclick={(e) => {
          e.stopPropagation();
          handleDuplicateHost(host);
        }}
      >
        <Copy class="h-3 w-3" />
      </button>
      <button
        type="button"
        class="rounded-[6px] p-1 hover:bg-[var(--ord-container)]"
        style="color: var(--ord-on-surface-variant);"
        title="Ubah host"
        onclick={(e) => {
          e.stopPropagation();
          onEditHost(host);
        }}
      >
        <Pencil class="h-3 w-3" />
      </button>
      <button
        type="button"
        class="rounded-[6px] p-1 hover:bg-[var(--ord-error-bg)] hover:text-[var(--ord-on-error-container)]"
        style="color: var(--ord-on-surface-variant);"
        title="Hapus host"
        onclick={(e) => {
          e.stopPropagation();
          vaultStore.deleteHost(host.id);
        }}
      >
        <Trash2 class="h-3 w-3" />
      </button>
    </div>
  </div>
{/snippet}

<aside
  class="flex h-full w-64 shrink-0 flex-col justify-between border-r"
  style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
>
  <div class="flex min-h-0 flex-1 flex-col gap-3 overflow-y-auto p-3">
    <!-- Host Search -->
    <div class="flex flex-col gap-2">
      <div class="relative flex items-center">
        <Search
          class="pointer-events-none absolute left-2.5 h-3.5 w-3.5"
          style="color: var(--ord-on-surface-variant);"
        />
        <input
          type="search"
          bind:value={search}
          placeholder="Cari server..."
          class="ord-input w-full py-1.5 pr-2.5 pl-8 text-[13px]"
        />
      </div>

      {#if addingGroup}
        <form onsubmit={submitNewGroup} class="flex items-center gap-1.5">
          <input
            bind:value={newGroupName}
            placeholder="Nama folder..."
            class="ord-input min-w-0 flex-1 px-2.5 py-1 text-xs"
            onkeydown={(e) => {
              if (e.key === "Escape") addingGroup = false;
            }}
          />
          <button
            type="submit"
            class="ord-btn-primary rounded-[8px] px-2.5 py-1 text-[11px]"
          >
            Tambah
          </button>
        </form>
      {/if}
    </div>

    <!-- Local Shell Quick Action (Stitch bordered card button) -->
    <!-- svelte-ignore a11y_click_events_have_key_events -->
    <!-- svelte-ignore a11y_no_static_element_interactions -->
    <div
      class="group flex w-full cursor-pointer items-center justify-between rounded-[8px] border px-3 py-2 text-[13px] font-semibold transition-colors hover:border-[var(--ord-primary-border)] hover:bg-[var(--ord-secondary-container-soft)]"
      style="background-color: var(--ord-container-low); border-color: var(--ord-outline-variant); color: var(--ord-on-surface);"
      onclick={openLocal}
    >
      <span class="flex items-center gap-2">
        <Terminal class="h-4 w-4 shrink-0" style="color: var(--ord-primary);" />
        <span>Local Shell</span>
      </span>
      {#if hasActiveTerminal}
        <button
          type="button"
          class="hidden rounded-[6px] p-0.5 hover:bg-[var(--ord-card)] group-hover:inline-flex"
          style="color: var(--ord-on-surface-variant);"
          title="Split kanan dengan Local Shell"
          onclick={(e) => {
            e.stopPropagation();
            splitLocal();
          }}
        >
          <Columns2 class="h-3.5 w-3.5" />
        </button>
      {/if}
    </div>

    <!-- Host Directory Tree -->
    <div class="flex flex-col gap-1">
      <div class="flex items-center justify-between px-1 py-1">
        <span
          class="text-[11px] font-medium uppercase tracking-wider"
          style="color: var(--ord-on-surface-variant);"
        >
          DAFTAR HOST ({vaultStore.hosts.length})
        </span>
      </div>

      <!-- Collapsible Groups -->
      {#each vaultStore.groups as group (group.id)}
        {@const items = hostsInGroup(group.id)}
        {@const collapsed = !!collapsedGroups[group.id] && !q}
        {#if !q || items.length > 0}
          <div class="flex flex-col gap-1">
            <div
              class="group flex items-center justify-between rounded-[8px] px-1 py-1 text-xs font-medium transition-colors hover:bg-[var(--ord-container-low)]"
              style="color: var(--ord-on-surface);"
            >
              <button
                type="button"
                class="flex min-w-0 flex-1 items-center gap-1.5 text-left"
                onclick={() => toggleGroup(group.id)}
              >
                {#if collapsed}
                  <ChevronRight class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-on-surface-variant);" />
                {:else}
                  <ChevronDown class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-on-surface-variant);" />
                {/if}
                <Folder class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-primary);" />
                <span class="truncate">{group.name}</span>
              </button>

              <div class="flex items-center gap-1">
                <div class="hidden items-center gap-0.5 group-hover:flex">
                  <button
                    type="button"
                    class="rounded-[6px] p-0.5 hover:bg-[var(--ord-container)]"
                    style="color: var(--ord-on-surface-variant);"
                    title="Tambah host ke folder"
                    onclick={() => onNewHost(group.id)}
                  >
                    <Plus class="h-3 w-3" />
                  </button>
                  <button
                    type="button"
                    class="rounded-[6px] p-0.5 hover:bg-[var(--ord-error-bg)] hover:text-[var(--ord-on-error-container)]"
                    style="color: var(--ord-on-surface-variant);"
                    title="Hapus folder"
                    onclick={() => vaultStore.deleteGroup(group.id)}
                  >
                    <Trash2 class="h-3 w-3" />
                  </button>
                </div>
                <span
                  class="ord-mono text-xs"
                  style="color: var(--ord-on-surface-variant);"
                >
                  {items.length}
                </span>
              </div>
            </div>

            {#if !collapsed}
              <div class="flex flex-col gap-1 pl-3">
                {#each items as host (host.id)}
                  {@render hostRow(host)}
                {/each}
              </div>
            {/if}
          </div>
        {/if}
      {/each}

      <!-- Standalone Hosts -->
      <div class="flex flex-col gap-1 pt-1">
        {#each ungroupedHosts as host (host.id)}
          {@render hostRow(host)}
        {/each}
      </div>

      {#if vaultStore.hosts.length === 0}
        <div
          class="mt-2 rounded-[12px] border border-dashed p-3.5 text-center"
          style="border-color: var(--ord-outline-variant); background-color: var(--ord-surface);"
        >
          <p class="text-xs font-medium" style="color: var(--ord-on-surface-variant);">
            Belum ada server tersimpan
          </p>
          <div class="mt-2.5 flex flex-col gap-1.5">
            <button
              type="button"
              class="ord-btn-primary px-3 py-1.5 text-xs"
              onclick={() => onNewHost(null)}
            >
              + Tambah Host
            </button>
            <button
              type="button"
              class="ord-btn-secondary px-3 py-1.5 text-[11px]"
              onclick={onOpenImport}
            >
              Import ~/.ssh/config
            </button>
          </div>
        </div>
      {/if}
    </div>
  </div>

  <!-- Sidebar Bottom Utilities (Stitch 2-row Keychain + Pengaturan/Theme/LockOpen) -->
  <div
    class="flex shrink-0 flex-col gap-1 border-t p-2"
    style="border-color: var(--ord-outline-variant);"
  >
    <button
      type="button"
      class="flex w-full items-center justify-between rounded-[8px] px-2 py-1.5 text-xs font-medium transition-colors hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-on-surface)]"
      style={activePanel === "keychain"
        ? "background-color: var(--ord-secondary-container-soft); color: var(--ord-on-secondary-container);"
        : "color: var(--ord-on-surface-variant);"}
      onclick={() =>
        onSelectPanel(activePanel === "keychain" ? "terminal" : "keychain")}
    >
      <span class="flex items-center gap-2">
        <KeyRound class="h-3.5 w-3.5" />
        <span>Keychain</span>
      </span>
      <span class="ord-mono text-xs">
        {vaultStore.sshKeys.length}
      </span>
    </button>

    <div
      class="flex items-center justify-between rounded-[8px] px-2 py-1 transition-colors"
      style={activePanel === "settings"
        ? "background-color: var(--ord-secondary-container-soft); color: var(--ord-on-secondary-container);"
        : "color: var(--ord-on-surface-variant);"}
    >
      <button
        type="button"
        class="flex flex-1 items-center gap-2 py-0.5 text-left text-xs font-medium transition-colors hover:text-[var(--ord-on-surface)]"
        onclick={() =>
          onSelectPanel(activePanel === "settings" ? "terminal" : "settings")}
      >
        <Settings class="h-3.5 w-3.5" />
        <span>Pengaturan</span>
      </button>

      <div class="flex items-center gap-1">
        <button
          type="button"
          class="inline-flex h-6 w-6 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-on-surface)]"
          title={isDark ? "Ganti ke Ordina Light" : "Ganti ke Ordina Dark"}
          aria-label="Ganti mode gelap atau terang"
          onclick={() => settingsStore.toggleUiTheme()}
        >
          {#if isDark}
            <Sun class="h-3.5 w-3.5" />
          {:else}
            <Moon class="h-3.5 w-3.5" />
          {/if}
        </button>

        <button
          type="button"
          class="inline-flex h-6 w-6 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-success-container)]"
          style="color: var(--ord-success);"
          title="Vault terbuka — klik untuk mengunci vault"
          aria-label="Status Vault terbuka"
          onclick={() => vaultStore.lockVault()}
        >
          <LockOpen class="h-3.5 w-3.5" />
        </button>
      </div>
    </div>
  </div>
</aside>

{#if hostMenu}
  {@const host = hostMenu.host}
  <div
    bind:this={hostMenuEl}
    class="fixed z-[120] w-48 overflow-hidden rounded-[12px] border p-1.5 text-xs"
    style={`left: ${hostMenu.x}px; top: ${hostMenu.y}px; background-color: var(--ord-card); border-color: var(--ord-outline-variant); box-shadow: var(--ord-shadow-pop); color: var(--ord-on-surface);`}
  >
    <button
      type="button"
      class="flex w-full items-center gap-2.5 rounded-[8px] px-2.5 py-1.5 text-left transition-colors hover:bg-[var(--ord-container-low)]"
      onclick={() => {
        connectHost(host);
        closeHostMenu();
      }}
    >
      <ArrowUpRight class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-primary);" />
      <span>Konek di Tab Baru</span>
    </button>

    <button
      type="button"
      class="flex w-full items-center gap-2.5 rounded-[8px] px-2.5 py-1.5 text-left transition-colors hover:bg-[var(--ord-container-low)]"
      onclick={() => {
        openHostSftp(host);
        closeHostMenu();
      }}
    >
      <FolderSync class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-primary);" />
      <span>Buka SFTP di Tab Baru</span>
    </button>

    {#if hasActiveTerminal}
      <button
        type="button"
        class="flex w-full items-center gap-2.5 rounded-[8px] px-2.5 py-1.5 text-left transition-colors hover:bg-[var(--ord-container-low)]"
        onclick={() => {
          splitHost(host);
          closeHostMenu();
        }}
      >
        <Columns2 class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-primary);" />
        <span>Split Kanan</span>
      </button>
    {/if}

    <button
      type="button"
      class="flex w-full items-center gap-2.5 rounded-[8px] px-2.5 py-1.5 text-left transition-colors hover:bg-[var(--ord-container-low)]"
      onclick={() => {
        handleDuplicateHost(host);
        closeHostMenu();
      }}
    >
      <Copy class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-primary);" />
      <span>Duplikat Host</span>
    </button>

    <button
      type="button"
      class="flex w-full items-center gap-2.5 rounded-[8px] px-2.5 py-1.5 text-left transition-colors hover:bg-[var(--ord-container-low)]"
      onclick={() => {
        onEditHost(host);
        closeHostMenu();
      }}
    >
      <Pencil class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-on-surface-variant);" />
      <span>Ubah Host</span>
    </button>

    <div
      class="my-1 h-px w-full"
      style="background-color: var(--ord-outline-variant);"
    ></div>

    <button
      type="button"
      class="flex w-full items-center gap-2.5 rounded-[8px] px-2.5 py-1.5 text-left transition-colors hover:bg-[var(--ord-error-bg)] hover:text-[var(--ord-on-error-container)]"
      onclick={() => {
        vaultStore.deleteHost(host.id);
        closeHostMenu();
      }}
    >
      <Trash2 class="h-3.5 w-3.5 shrink-0" />
      <span>Hapus Host</span>
    </button>
  </div>
{/if}
