<script lang="ts">
  import { onDestroy, onMount } from "svelte";
  import { api } from "./lib/api/tauri";
  import { vaultStore } from "./lib/stores/vault.svelte";
  import { settingsStore } from "./lib/stores/settings.svelte";
  import { sessionsStore } from "./lib/stores/sessions.svelte";
  import type { Host, HostKeyPromptEvent, Snippet, SplitDirection } from "./lib/types";
  import VaultLockScreen from "./lib/components/VaultLockScreen.svelte";
  import HostSidebar, { type PanelMode } from "./lib/components/HostSidebar.svelte";
  import TabBar from "./lib/components/TabBar.svelte";
  import SplitPane from "./lib/components/SplitPane.svelte";
  import SftpView from "./lib/components/SftpView.svelte";
  import EmptyWorkspace from "./lib/components/EmptyWorkspace.svelte";
  import KeychainView from "./lib/components/KeychainView.svelte";
  import SnippetsView from "./lib/components/SnippetsView.svelte";
  import SettingsView from "./lib/components/SettingsView.svelte";
  import SnippetsDrawer from "./lib/components/SnippetsDrawer.svelte";
  import SnippetModal from "./lib/components/SnippetModal.svelte";
  import CommandPalette from "./lib/components/CommandPalette.svelte";
  import HostKeyDialog from "./lib/components/HostKeyDialog.svelte";
  import HostModal from "./lib/components/HostModal.svelte";
  import ImportConfigModal from "./lib/components/ImportConfigModal.svelte";
  import ExportImportModal from "./lib/components/ExportImportModal.svelte";

  let sidebarOpen = $state(true);
  let addingGroup = $state(false);
  let activePanel = $state<PanelMode>("terminal");
  let snippetsDrawerOpen = $state(false);
  let snippetModalOpen = $state(false);
  let editingSnippet = $state<Snippet | null>(null);
  let defaultSnippetFolder = $state("");
  let paletteOpen = $state(false);
  let paletteSplitDir = $state<SplitDirection | null>(null);

  let hostModalOpen = $state(false);
  let editingHost = $state<Host | null>(null);
  let defaultGroupId = $state<string | null>(null);
  let importModalOpen = $state(false);
  let exportModalOpen = $state(false);
  let exportModalTab = $state<"export" | "import">("export");

  function openExportModal(tab: "export" | "import" = "export") {
    exportModalTab = tab;
    exportModalOpen = true;
  }

  function openNewSnippet(folder = "") {
    editingSnippet = null;
    defaultSnippetFolder = folder;
    snippetModalOpen = true;
  }

  function openEditSnippet(snippet: Snippet) {
    editingSnippet = snippet;
    defaultSnippetFolder = snippet.folder ?? "";
    snippetModalOpen = true;
  }

  let hostKeyQueue = $state<HostKeyPromptEvent[]>([]);
  let unlistenHostKey: (() => void) | null = null;

  const activePrompt = $derived(hostKeyQueue[0] ?? null);

  function openPalette(splitDir: SplitDirection | null = null) {
    paletteSplitDir = splitDir;
    paletteOpen = true;
  }

  function openNewHost(groupId: string | null = null) {
    editingHost = null;
    defaultGroupId = groupId;
    hostModalOpen = true;
  }

  function openEditHost(host: Host) {
    editingHost = host;
    defaultGroupId = host.group_id;
    hostModalOpen = true;
  }

  function goHome() {
    activePanel = "terminal";
    sessionsStore.setActiveTab(null);
  }

  function toggleAddFolder() {
    if (!sidebarOpen) {
      sidebarOpen = true;
      addingGroup = true;
    } else {
      addingGroup = !addingGroup;
    }
  }

  function activateTab(tabId: string) {
    activePanel = "terminal";
    sessionsStore.setActiveTab(tabId);
  }

  function openLocal() {
    activePanel = "terminal";
    sessionsStore.openLocalTab();
  }

  async function handleHostKeyDecision(accept: boolean) {
    const current = hostKeyQueue[0];
    if (!current) return;
    hostKeyQueue = hostKeyQueue.slice(1);
    try {
      await api.respondHostKey(current.request_id, accept);
      if (accept) {
        await vaultStore.refreshKnownHosts();
      }
    } catch (err) {
      console.error("Failed responding to host key prompt:", err);
    }
  }

  function handleGlobalKeydown(e: KeyboardEvent) {
    if (!vaultStore.status.unlocked) return;

    // Ctrl+Shift+B => Toggle Persistent Sidebar (preserves Ctrl+B for tmux!)
    if (e.ctrlKey && e.shiftKey && e.code === "KeyB") {
      e.preventDefault();
      sidebarOpen = !sidebarOpen;
      return;
    }

    // Ctrl+K or Cmd+K (macOS) => Command Palette / Quick Connect
    if ((e.ctrlKey || e.metaKey) && !e.shiftKey && e.code === "KeyK") {
      e.preventDefault();
      openPalette(null);
      return;
    }

    // Ctrl+Shift+S => Toggle Snippets Drawer
    if (e.ctrlKey && e.shiftKey && e.code === "KeyS") {
      e.preventDefault();
      snippetsDrawerOpen = !snippetsDrawerOpen;
      return;
    }

    // Ctrl+Shift+D => Split Right
    if (
      e.ctrlKey &&
      e.shiftKey &&
      e.code === "KeyD" &&
      activePanel === "terminal" &&
      sessionsStore.activeTabId &&
      sessionsStore.activeTab?.kind !== "sftp"
    ) {
      e.preventDefault();
      openPalette("horizontal");
      return;
    }

    // Ctrl+Shift+E => Split Down
    if (
      e.ctrlKey &&
      e.shiftKey &&
      e.code === "KeyE" &&
      activePanel === "terminal" &&
      sessionsStore.activeTabId &&
      sessionsStore.activeTab?.kind !== "sftp"
    ) {
      e.preventDefault();
      openPalette("vertical");
      return;
    }

    // Ctrl+Shift+PageUp / PageDown => Reorder active tab left / right (Chrome-style)
    if (
      e.ctrlKey &&
      e.shiftKey &&
      (e.key === "PageUp" || e.key === "PageDown") &&
      sessionsStore.activeTabId &&
      sessionsStore.tabs.length > 1
    ) {
      e.preventDefault();
      const curIdx = sessionsStore.tabs.findIndex(
        (t) => t.id === sessionsStore.activeTabId,
      );
      if (curIdx !== -1) {
        const targetIdx =
          e.key === "PageUp"
            ? Math.max(0, curIdx - 1)
            : Math.min(sessionsStore.tabs.length - 1, curIdx + 1);
        sessionsStore.moveTab(curIdx, targetIdx);
      }
      return;
    }

    // Ctrl+Tab => Cycle open terminal tabs
    if (e.ctrlKey && e.key === "Tab" && sessionsStore.tabs.length > 0) {
      e.preventDefault();
      const ids = sessionsStore.tabs.map((t) => t.id);
      const curIdx = sessionsStore.activeTabId
        ? ids.indexOf(sessionsStore.activeTabId)
        : -1;
      const step = e.shiftKey ? -1 : 1;
      const nextIdx =
        curIdx === -1 ? 0 : (curIdx + step + ids.length) % ids.length;
      activateTab(ids[nextIdx]);
    }
  }

  function handleGlobalContextMenu(e: MouseEvent) {
    const target = e.target as HTMLElement | null;
    if (
      target &&
      (target.tagName === "INPUT" ||
        target.tagName === "TEXTAREA" ||
        target.isContentEditable)
    ) {
      return;
    }
    e.preventDefault();
  }

  onMount(async () => {
    window.addEventListener("keydown", handleGlobalKeydown);
    window.addEventListener("contextmenu", handleGlobalContextMenu);
    unlistenHostKey = await api.onHostKeyPrompt((ev) => {
      hostKeyQueue = [...hostKeyQueue, ev];
    });
    await Promise.all([settingsStore.load(), vaultStore.refreshStatus()]);
  });

  onDestroy(() => {
    window.removeEventListener("keydown", handleGlobalKeydown);
    window.removeEventListener("contextmenu", handleGlobalContextMenu);
    unlistenHostKey?.();
  });
</script>

{#if vaultStore.loading}
  <div
    class="flex h-full w-full items-center justify-center text-xs"
    style="background-color: var(--ord-surface); color: var(--ord-on-surface-variant);"
  >
    Memuat Ordina SSH...
  </div>
{:else if !vaultStore.status.unlocked}
  <VaultLockScreen />
{:else}
  <div
    class="flex h-full w-full flex-col overflow-hidden"
    style="background-color: var(--ord-surface);"
  >
    <!-- Full-Width Stitch Top Desktop Bar -->
    <TabBar
      {sidebarOpen}
      onToggleSidebar={() => (sidebarOpen = !sidebarOpen)}
      onGoHome={goHome}
      onNewHost={() => openNewHost(null)}
      onToggleAddFolder={toggleAddFolder}
      onOpenExport={() => openExportModal("export")}
      exportOpen={exportModalOpen}
      onActivateTab={activateTab}
      onOpenLocal={openLocal}
      onOpenCommandPalette={() => openPalette(null)}
      onToggleSnippets={() => (snippetsDrawerOpen = !snippetsDrawerOpen)}
      snippetsOpen={snippetsDrawerOpen}
      showingTerminal={activePanel === "terminal"}
    />

    <!-- Main 3-Pane Desktop Workspace -->
    <div class="flex min-h-0 flex-1 overflow-hidden">
      <!-- Left Collapsible Host Sidebar -->
      {#if sidebarOpen}
        <HostSidebar
          {activePanel}
          bind:addingGroup
          onSelectPanel={(p) => (activePanel = p)}
          onNewHost={openNewHost}
          onEditHost={openEditHost}
          onOpenImport={() => (importModalOpen = true)}
        />
      {/if}

      <!-- Center Workspace -->
      {#if activePanel === "keychain"}
        <main class="min-w-0 flex-1 overflow-hidden">
          <KeychainView />
        </main>
      {:else if activePanel === "snippets"}
        <main class="min-w-0 flex-1 overflow-hidden">
          <SnippetsView onRunInTerminal={() => (activePanel = "terminal")} />
        </main>
      {:else if activePanel === "settings"}
        <main class="min-w-0 flex-1 overflow-hidden">
          <SettingsView onOpenExport={(tab) => openExportModal(tab)} />
        </main>
      {:else if sessionsStore.activeTabId === null}
        <main class="min-w-0 flex-1 overflow-hidden">
          <EmptyWorkspace
            onNewHost={() => openNewHost(null)}
            onOpenImport={() => openExportModal("import")}
            onOpenCommandPalette={() => openPalette(null)}
          />
        </main>
      {/if}

      <!-- Persistent Mounted Workspace Tabs (sorted by mountOrder so reordering TabBar never moves xterm WebGL or SFTP DOM nodes!) -->
      {#each sessionsStore.mountedTabs as tab (tab.id)}
        <main
          class="min-w-0 flex-1 overflow-hidden p-3"
          style="background-color: var(--ord-surface);"
          class:hidden={activePanel !== "terminal" || sessionsStore.activeTabId !== tab.id}
        >
          {#if tab.kind === "sftp" && tab.root.type === "leaf"}
            <SftpView
              tabId={tab.id}
              sessionId={tab.root.sessionId}
              isActiveTab={activePanel === "terminal" && sessionsStore.activeTabId === tab.id}
            />
          {:else}
            <SplitPane
              tabId={tab.id}
              node={tab.root}
              activePaneId={tab.activePaneId}
              isSplit={sessionsStore.getPaneCount(tab) > 1}
              onRequestSplit={(dir) => openPalette(dir)}
            />
          {/if}
        </main>
      {/each}

      <!-- Right Snippets Drawer -->
      {#if snippetsDrawerOpen}
        <SnippetsDrawer
          onClose={() => (snippetsDrawerOpen = false)}
          onAddSnippet={openNewSnippet}
          onEditSnippet={openEditSnippet}
        />
      {/if}
    </div>
  </div>
{/if}

{#if paletteOpen}
  <CommandPalette
    splitDirection={paletteSplitDir}
    onClose={() => {
      paletteOpen = false;
      paletteSplitDir = null;
    }}
    onExecuted={() => (activePanel = "terminal")}
  />
{/if}

{#if snippetModalOpen}
  <SnippetModal
    snippet={editingSnippet}
    defaultFolder={defaultSnippetFolder}
    onClose={() => {
      snippetModalOpen = false;
      editingSnippet = null;
      defaultSnippetFolder = "";
    }}
  />
{/if}

{#if hostModalOpen}
  <HostModal
    host={editingHost}
    {defaultGroupId}
    onClose={() => (hostModalOpen = false)}
  />
{/if}

{#if importModalOpen}
  <ImportConfigModal onClose={() => (importModalOpen = false)} />
{/if}

{#if exportModalOpen}
  <ExportImportModal
    initialTab={exportModalTab}
    onClose={() => (exportModalOpen = false)}
  />
{/if}

{#if activePrompt}
  <HostKeyDialog prompt={activePrompt} onDecision={handleHostKeyDecision} />
{/if}
