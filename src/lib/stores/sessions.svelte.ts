import { api } from "../api/tauri";
import type {
  Host,
  SessionInfo,
  SessionKind,
  SessionStatus,
  SplitDirection,
  SplitNode,
  WorkspaceTab,
} from "../types";

export interface TerminalController {
  sendText: (text: string) => void;
  focus: () => void;
  reconnect: () => void;
  clear: () => void;
  fit: () => void;
}

function uid(prefix: string): string {
  return `${prefix}-${crypto.randomUUID()}`;
}

function splitLeaf(
  node: SplitNode,
  targetPaneId: string,
  direction: SplitDirection,
  newPane: SplitNode,
): SplitNode {
  if (node.type === "leaf") {
    if (node.id === targetPaneId) {
      return {
        type: "branch",
        id: uid("branch"),
        direction,
        ratio: 0.5,
        first: node,
        second: newPane,
      };
    }
    return node;
  }
  return {
    ...node,
    first: splitLeaf(node.first, targetPaneId, direction, newPane),
    second: splitLeaf(node.second, targetPaneId, direction, newPane),
  };
}

function removeLeaf(node: SplitNode, targetPaneId: string): SplitNode | null {
  if (node.type === "leaf") {
    return node.id === targetPaneId ? null : node;
  }
  const first = removeLeaf(node.first, targetPaneId);
  const second = removeLeaf(node.second, targetPaneId);
  if (!first && !second) return null;
  if (!first) return second;
  if (!second) return first;
  return { ...node, first, second };
}

function updateRatio(
  node: SplitNode,
  branchId: string,
  ratio: number,
): SplitNode {
  if (node.type === "leaf") return node;
  if (node.id === branchId) {
    return { ...node, ratio: Math.min(0.85, Math.max(0.15, ratio)) };
  }
  return {
    ...node,
    first: updateRatio(node.first, branchId, ratio),
    second: updateRatio(node.second, branchId, ratio),
  };
}

function collectLeafIds(node: SplitNode, out: string[] = []): string[] {
  if (node.type === "leaf") {
    out.push(node.id);
  } else {
    collectLeafIds(node.first, out);
    collectLeafIds(node.second, out);
  }
  return out;
}

function collectSessionIds(node: SplitNode, out: string[] = []): string[] {
  if (node.type === "leaf") {
    out.push(node.sessionId);
  } else {
    collectSessionIds(node.first, out);
    collectSessionIds(node.second, out);
  }
  return out;
}

function findSessionIdForPane(
  node: SplitNode,
  paneId: string,
): string | null {
  if (node.type === "leaf") {
    return node.id === paneId ? node.sessionId : null;
  }
  return (
    findSessionIdForPane(node.first, paneId) ??
    findSessionIdForPane(node.second, paneId)
  );
}

class SessionsStore {
  tabs = $state<WorkspaceTab[]>([]);
  activeTabId = $state<string | null>(null); // null => Vault/Dashboard view
  renamingTabId = $state<string | null>(null);
  sessions = $state<Record<string, SessionInfo>>({});
  private controllers = new Map<string, TerminalController>();
  private focusTimer: ReturnType<typeof setTimeout> | null = null;
  private nextMountOrder = 1;
  private nextPaneMountOrder = 1;

  get mountedTabs(): WorkspaceTab[] {
    return [...this.tabs].sort((a, b) => a.mountOrder - b.mountOrder);
  }

  get activeTab(): WorkspaceTab | null {
    if (!this.activeTabId) return null;
    return this.tabs.find((t) => t.id === this.activeTabId) ?? null;
  }

  get activeSessionId(): string | null {
    const tab = this.activeTab;
    if (!tab) return null;
    return findSessionIdForPane(tab.root, tab.activePaneId);
  }

  get activeSession(): SessionInfo | null {
    const sid = this.activeSessionId;
    return sid ? this.sessions[sid] ?? null : null;
  }

  registerController(sessionId: string, ctrl: TerminalController) {
    this.controllers.set(sessionId, ctrl);
  }

  unregisterController(sessionId: string) {
    this.controllers.delete(sessionId);
  }

  getController(sessionId: string): TerminalController | undefined {
    return this.controllers.get(sessionId);
  }

  openSshTab(host: Host) {
    const sessionId = uid("sess");
    const paneId = uid("pane");
    const tabId = uid("tab");

    this.sessions[sessionId] = {
      id: sessionId,
      kind: "ssh",
      title: host.label,
      subtitle: `${host.username}@${host.hostname}:${host.port}`,
      hostId: host.id,
      color: host.color || "#10b981",
      status: "connecting",
    };

    const tab: WorkspaceTab = {
      id: tabId,
      title: host.label,
      kind: "ssh",
      color: host.color || "#10b981",
      root: {
        type: "leaf",
        id: paneId,
        sessionId,
        mountOrder: this.nextPaneMountOrder++,
      },
      activePaneId: paneId,
      mountOrder: this.nextMountOrder++,
    };

    this.tabs = [...this.tabs, tab];
    this.activeTabId = tabId;
  }

  openSftpTab(host: Host, forceNew = false) {
    if (!forceNew) {
      const existing = this.tabs.find((t) => {
        if (t.kind !== "sftp") return false;
        const sid = findSessionIdForPane(t.root, t.activePaneId);
        const info = sid ? this.sessions[sid] : undefined;
        return info?.hostId === host.id;
      });
      if (existing) {
        this.setActiveTab(existing.id);
        return;
      }
    }

    const sessionId = uid("sess");
    const paneId = uid("pane");
    const tabId = uid("tab");
    const title = `SFTP · ${host.label}`;

    this.sessions[sessionId] = {
      id: sessionId,
      kind: "sftp",
      title,
      subtitle: `${host.username}@${host.hostname}:${host.port}`,
      hostId: host.id,
      color: host.color || "#3525CD",
      status: "connecting",
    };

    const tab: WorkspaceTab = {
      id: tabId,
      title,
      kind: "sftp",
      color: host.color || "#3525CD",
      root: {
        type: "leaf",
        id: paneId,
        sessionId,
        mountOrder: this.nextPaneMountOrder++,
      },
      activePaneId: paneId,
      mountOrder: this.nextMountOrder++,
    };

    this.tabs = [...this.tabs, tab];
    this.activeTabId = tabId;
  }

  openLocalTab() {
    const sessionId = uid("sess");
    const paneId = uid("pane");
    const tabId = uid("tab");
    const localCount =
      this.tabs.filter((t) => t.kind === "local").length + 1;
    const title = localCount === 1 ? "Local Shell" : `Local Shell #${localCount}`;

    this.sessions[sessionId] = {
      id: sessionId,
      kind: "local",
      title,
      subtitle: "Local Terminal",
      color: "#38bdf8",
      status: "connecting",
    };

    const tab: WorkspaceTab = {
      id: tabId,
      title,
      kind: "local",
      color: "#38bdf8",
      root: {
        type: "leaf",
        id: paneId,
        sessionId,
        mountOrder: this.nextPaneMountOrder++,
      },
      activePaneId: paneId,
      mountOrder: this.nextMountOrder++,
    };

    this.tabs = [...this.tabs, tab];
    this.activeTabId = tabId;
  }

  splitActivePane(
    direction: SplitDirection,
    target: { kind: "local" } | { kind: "ssh"; host: Host },
  ) {
    const tab = this.activeTab;
    if (!tab || tab.kind === "sftp") {
      if (target.kind === "local") this.openLocalTab();
      else this.openSshTab(target.host);
      return;
    }

    const sessionId = uid("sess");
    const paneId = uid("pane");

    if (target.kind === "local") {
      this.sessions[sessionId] = {
        id: sessionId,
        kind: "local",
        title: "Local Shell",
        subtitle: "Local Terminal",
        color: "#38bdf8",
        status: "connecting",
      };
    } else {
      const host = target.host;
      this.sessions[sessionId] = {
        id: sessionId,
        kind: "ssh",
        title: host.label,
        subtitle: `${host.username}@${host.hostname}:${host.port}`,
        hostId: host.id,
        color: host.color || "#10b981",
        status: "connecting",
      };
    }

    const newLeaf: SplitNode = {
      type: "leaf",
      id: paneId,
      sessionId,
      mountOrder: this.nextPaneMountOrder++,
    };
    this.tabs = this.tabs.map((t) =>
      t.id === tab.id
        ? {
            ...t,
            root: splitLeaf(t.root, t.activePaneId, direction, newLeaf),
            activePaneId: paneId,
          }
        : t,
    );
  }

  setRenamingTab(tabId: string | null) {
    this.renamingTabId = tabId;
    if (tabId && this.focusTimer) {
      clearTimeout(this.focusTimer);
      this.focusTimer = null;
    }
  }

  focusActiveTerminal() {
    if (this.renamingTabId) return;
    const sid = this.activeSessionId;
    if (sid) {
      this.controllers.get(sid)?.focus();
    }
  }

  setActiveTab(tabId: string | null) {
    if (this.focusTimer) {
      clearTimeout(this.focusTimer);
      this.focusTimer = null;
    }
    this.activeTabId = tabId;
    if (tabId && !this.renamingTabId) {
      this.focusTimer = setTimeout(() => {
        this.focusTimer = null;
        if (this.renamingTabId) return;
        const sid = this.activeSessionId;
        if (sid) {
          this.controllers.get(sid)?.fit();
          this.controllers.get(sid)?.focus();
        }
      }, 20);
    }
  }

  setActivePane(tabId: string, paneId: string) {
    this.tabs = this.tabs.map((t) =>
      t.id === tabId ? { ...t, activePaneId: paneId } : t,
    );
  }

  setSplitRatio(tabId: string, branchId: string, ratio: number) {
    this.tabs = this.tabs.map((t) =>
      t.id === tabId
        ? { ...t, root: updateRatio(t.root, branchId, ratio) }
        : t,
    );
  }

  updateSession(
    sessionId: string,
    patch: Partial<{
      status: SessionStatus;
      errorMessage: string | undefined;
      backendSessionId: string | undefined;
      subtitle: string;
    }>,
  ) {
    const existing = this.sessions[sessionId];
    if (!existing) return;
    this.sessions[sessionId] = { ...existing, ...patch };
  }

  renameTab(tabId: string, title: string) {
    const trimmed = title.trim();
    if (!trimmed) return;
    const target = this.tabs.find((t) => t.id === tabId);
    if (!target) return;

    this.tabs = this.tabs.map((t) =>
      t.id === tabId ? { ...t, title: trimmed } : t,
    );

    // Sync single-pane session header title so both TabBar pill and session toolbar match
    const leafSids = collectSessionIds(target.root);
    if (leafSids.length === 1) {
      const sid = leafSids[0];
      if (this.sessions[sid]) {
        this.sessions[sid] = { ...this.sessions[sid], title: trimmed };
      }
    }
  }

  moveTab(fromIndex: number, toIndex: number) {
    if (
      fromIndex === toIndex ||
      fromIndex < 0 ||
      toIndex < 0 ||
      fromIndex >= this.tabs.length ||
      toIndex >= this.tabs.length
    ) {
      return;
    }
    const next = [...this.tabs];
    const [moved] = next.splice(fromIndex, 1);
    next.splice(toIndex, 0, moved);
    this.tabs = next;
  }

  reconnectTab(tabId: string) {
    const tab = this.tabs.find((t) => t.id === tabId);
    if (!tab) return;
    const sids = collectSessionIds(tab.root);
    const disconnected = sids.filter((id) => {
      const st = this.sessions[id]?.status;
      return st === "disconnected" || st === "error";
    });
    const targets = disconnected.length > 0 ? disconnected : sids;
    for (const sid of targets) {
      this.controllers.get(sid)?.reconnect();
    }
  }

  duplicateTab(tabId: string, hosts: Host[]): boolean {
    const tab = this.tabs.find((t) => t.id === tabId);
    if (!tab) return false;
    const activeSid = findSessionIdForPane(tab.root, tab.activePaneId);
    const primarySid = activeSid ?? collectSessionIds(tab.root)[0];
    const info = primarySid ? this.sessions[primarySid] : undefined;

    if (info?.kind === "sftp" && info.hostId) {
      const host = hosts.find((h) => h.id === info.hostId);
      if (host) {
        this.openSftpTab(host, true);
        return true;
      }
      return false;
    }

    if (info?.kind === "ssh" && info.hostId) {
      const host = hosts.find((h) => h.id === info.hostId);
      if (host) {
        this.openSshTab(host);
        return true;
      }
      return false;
    }
    this.openLocalTab();
    return true;
  }

  async closeOtherTabs(keepTabId: string) {
    const toClose = this.tabs.filter((t) => t.id !== keepTabId).map((t) => t.id);
    for (const id of toClose) {
      await this.closeTab(id);
    }
    if (this.tabs.some((t) => t.id === keepTabId)) {
      this.setActiveTab(keepTabId);
    }
  }

  async closeTabsToRight(tabId: string) {
    const idx = this.tabs.findIndex((t) => t.id === tabId);
    if (idx === -1) return;
    const toClose = this.tabs.slice(idx + 1).map((t) => t.id);
    for (const id of toClose) {
      await this.closeTab(id);
    }
  }

  async closePane(tabId: string, paneId: string) {
    const tab = this.tabs.find((t) => t.id === tabId);
    if (!tab) return;

    const sessionId = findSessionIdForPane(tab.root, paneId);
    if (sessionId) {
      await this.disposeSession(sessionId);
    }

    const nextRoot = removeLeaf(tab.root, paneId);
    if (!nextRoot) {
      await this.closeTab(tabId, true);
      return;
    }

    const remainingLeaves = collectLeafIds(nextRoot);
    const nextActivePane = remainingLeaves.includes(tab.activePaneId)
      ? tab.activePaneId
      : remainingLeaves[0];

    this.tabs = this.tabs.map((t) =>
      t.id === tabId
        ? { ...t, root: nextRoot, activePaneId: nextActivePane }
        : t,
    );

    if (this.activeTabId === tabId) {
      setTimeout(() => {
        if (this.renamingTabId) return;
        const sid = this.activeSessionId;
        if (sid) {
          this.controllers.get(sid)?.fit();
          this.controllers.get(sid)?.focus();
        }
      }, 50);
    }
  }

  async closeTab(tabId: string, skipDispose = false) {
    const idx = this.tabs.findIndex((t) => t.id === tabId);
    if (idx === -1) return;
    const tab = this.tabs[idx];

    if (!skipDispose) {
      const sids = collectSessionIds(tab.root);
      for (const sid of sids) {
        await this.disposeSession(sid);
      }
    }

    const nextTabs = this.tabs.filter((t) => t.id !== tabId);
    this.tabs = nextTabs;

    if (this.activeTabId === tabId) {
      if (nextTabs.length === 0) {
        this.activeTabId = null;
      } else {
        const nextIdx = Math.min(idx, nextTabs.length - 1);
        this.activeTabId = nextTabs[nextIdx].id;
      }
    }
  }

  async closeAll() {
    const sids = Object.keys(this.sessions);
    for (const sid of sids) {
      await this.disposeSession(sid);
    }
    this.tabs = [];
    this.activeTabId = null;
    this.sessions = {};
    this.controllers.clear();
  }

  private async disposeSession(sessionId: string) {
    const info = this.sessions[sessionId];
    if (info?.backendSessionId) {
      try {
        if (info.kind === "sftp" || info.backendSessionId.startsWith("sftp-")) {
          await api.sftpDisconnect(info.backendSessionId);
        } else {
          await api.terminalClose(info.backendSessionId);
        }
      } catch {
        // Ignore already-closed backend session
      }
    }
    this.controllers.delete(sessionId);
    const { [sessionId]: _, ...rest } = this.sessions;
    this.sessions = rest;
  }

  sendToActiveTerminal(text: string): boolean {
    const sid = this.activeSessionId;
    if (!sid) return false;
    const ctrl = this.controllers.get(sid);
    if (!ctrl) return false;
    ctrl.sendText(text);
    ctrl.focus();
    return true;
  }

  getTabStatus(tab: WorkspaceTab): SessionStatus {
    const sids = collectSessionIds(tab.root);
    const statuses = sids
      .map((id) => this.sessions[id]?.status)
      .filter(Boolean) as SessionStatus[];
    if (statuses.includes("error")) return "error";
    if (statuses.includes("connecting")) return "connecting";
    if (statuses.includes("connected")) return "connected";
    return "disconnected";
  }

  getPaneCount(tab: WorkspaceTab): number {
    return collectLeafIds(tab.root).length;
  }

  getTabKind(tab: WorkspaceTab): SessionKind {
    return tab.kind;
  }
}

export const sessionsStore = new SessionsStore();
