<script lang="ts">
  import { onDestroy, onMount, tick } from "svelte";
  import { getCurrentWebview } from "@tauri-apps/api/webview";
  import {
    Laptop,
    Server,
    Folder,
    FileText,
    Link2,
    ArrowUp,
    Home,
    RotateCw,
    Search,
    Upload,
    Download,
    Eye,
    EyeOff,
    Copy,
    ArrowUpDown,
    X,
    CheckCircle2,
    AlertCircle,
    FolderSync,
    FolderPlus,
    FilePlus2,
    FileCode2,
    Pencil,
    Shield,
    Trash2,
  } from "@lucide/svelte";
  import { api } from "../api/tauri";
  import { sessionsStore } from "../stores/sessions.svelte";
  import { vaultStore } from "../stores/vault.svelte";
  import SftpChmodModal from "./SftpChmodModal.svelte";
  import SftpEditorModal from "./SftpEditorModal.svelte";
  import type {
    FsEntry,
    SftpTransferEvent,
    SftpTransferItem,
  } from "../types";

  interface Props {
    tabId: string;
    sessionId: string;
    isActiveTab: boolean;
  }

  let { tabId, sessionId, isActiveTab }: Props = $props();

  type PaneSide = "local" | "remote";
  type SortKey = "name" | "size" | "modified" | "permissions";

  const session = $derived(sessionsStore.sessions[sessionId]);

  // SFTP connection & inline password retry state
  let sftpSessionId = $state<string | null>(null);
  let remoteHome = $state("/");
  let localHome = $state("/");
  let isConnecting = $state(false);
  let connectGeneration = 0;

  let promptPasswordOpen = $state(false);
  let promptPassword = $state("");
  let savePromptPassword = $state(true);
  let promptPasswordEl: HTMLInputElement | undefined = $state();

  // Global view toggles
  let showHidden = $state(false);
  let copiedToast = $state<string | null>(null);
  let copiedToastTimer: ReturnType<typeof setTimeout> | null = null;
  let actionError = $state<string | null>(null);

  // Phase 3 Modals: Create Folder / Create File / Rename / Delete / Chmod / Quick Editor
  let nameDialog = $state<{
    kind: "mkdir" | "mkfile" | "rename";
    side: PaneSide;
    targetPath: string;
    initialValue: string;
  } | null>(null);
  let nameDialogValue = $state("");
  let nameDialogBusy = $state(false);
  let nameDialogError = $state<string | null>(null);
  let nameDialogInputEl: HTMLInputElement | undefined = $state();

  let deleteDialog = $state<{
    side: PaneSide;
    paths: string[];
    label: string;
  } | null>(null);
  let deleteBusy = $state(false);
  let deleteError = $state<string | null>(null);

  let chmodTarget = $state<{
    side: PaneSide;
    entry: FsEntry;
  } | null>(null);

  let editorTarget = $state<{
    side: PaneSide;
    path: string;
    filename: string;
    content: string;
  } | null>(null);
  let openingEditorPath = $state<string | null>(null);

  // Dual-pane split ratio
  let splitContainerEl: HTMLDivElement | undefined = $state();
  let localPaneEl: HTMLElement | undefined = $state();
  let remotePaneEl: HTMLElement | undefined = $state();
  let splitRatio = $state(0.5);
  let resizingSplit = $state(false);
  let splitResizeCleanup: (() => void) | null = null;

  // Left (Local) pane state
  let localPath = $state("");
  let localEntries = $state<FsEntry[]>([]);
  let localLoading = $state(false);
  let localError = $state<string | null>(null);
  let localFilter = $state("");
  let localEditingPath = $state(false);
  let localPathInput = $state("");
  let localPathInputEl: HTMLInputElement | undefined = $state();
  let localSelected = $state<Set<string>>(new Set());
  let localLastClickedIdx = $state<number | null>(null);
  let localSortKey = $state<SortKey>("name");
  let localSortAsc = $state(true);

  // Right (Remote) pane state
  let remotePath = $state("/");
  let remoteEntries = $state<FsEntry[]>([]);
  let remoteLoading = $state(false);
  let remoteError = $state<string | null>(null);
  let remoteFilter = $state("");
  let remoteEditingPath = $state(false);
  let remotePathInput = $state("");
  let remotePathInputEl: HTMLInputElement | undefined = $state();
  let remoteSelected = $state<Set<string>>(new Set());
  let remoteLastClickedIdx = $state<number | null>(null);
  let remoteSortKey = $state<SortKey>("name");
  let remoteSortAsc = $state(true);

  // Transfer queue state (Phase 2)
  let transfers = $state<SftpTransferItem[]>([]);
  let transferDrawerOpen = $state(true);

  // Pointer-based Dual-Pane Drag-and-Drop state
  let dragState = $state<{
    source: PaneSide;
    paths: string[];
    label: string;
    x: number;
    y: number;
    hoverTarget: PaneSide | null;
  } | null>(null);
  let pendingDrag: {
    source: PaneSide;
    pointerId: number;
    startX: number;
    startY: number;
    entry: FsEntry;
  } | null = null;
  let suppressRowClick = false;

  // External OS File Manager drag-and-drop hover indicator
  let osDragHovering = $state(false);
  let unlistenOsDrop: (() => void) | null = null;

  // Row Right-Click Context Menu
  let contextMenu = $state<{
    side: PaneSide;
    entry: FsEntry;
    x: number;
    y: number;
  } | null>(null);
  let contextMenuEl: HTMLDivElement | undefined = $state();

  function isNavigableDir(entry: FsEntry): boolean {
    return entry.kind === "dir" || entry.symlink_to_dir;
  }

  function formatBytes(bytes: number): string {
    if (!Number.isFinite(bytes) || bytes <= 0) return "0 B";
    const units = ["B", "KB", "MB", "GB", "TB"];
    let val = bytes;
    let u = 0;
    while (val >= 1024 && u < units.length - 1) {
      val /= 1024;
      u += 1;
    }
    return `${u === 0 ? Math.round(val) : val.toFixed(val >= 10 ? 1 : 2)} ${units[u]}`;
  }

  function formatModified(unixSecs: number | null): string {
    if (!unixSecs) return "—";
    const d = new Date(unixSecs * 1000);
    if (Number.isNaN(d.getTime())) return "—";
    const pad = (n: number) => String(n).padStart(2, "0");
    return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`;
  }

  function parentPosixPath(p: string): string {
    const trimmed = p.trim();
    if (!trimmed || trimmed === "/") return "/";
    const clean = trimmed.replace(/\/+$/, "");
    const idx = clean.lastIndexOf("/");
    if (idx <= 0) return "/";
    return clean.slice(0, idx);
  }

  function buildBreadcrumbs(p: string): { label: string; fullPath: string }[] {
    const clean = (p || "/").trim();
    if (clean === "/") return [{ label: "/", fullPath: "/" }];
    const segments = clean.split("/").filter(Boolean);
    const out: { label: string; fullPath: string }[] = [{ label: "/", fullPath: "/" }];
    let acc = "";
    for (const seg of segments) {
      acc += `/${seg}`;
      out.push({ label: seg, fullPath: acc });
    }
    return out;
  }

  function filterAndSortEntries(
    list: FsEntry[],
    filterText: string,
    sortKey: SortKey,
    asc: boolean,
    includeHidden: boolean,
  ): FsEntry[] {
    const q = filterText.trim().toLowerCase();
    const visible = list.filter((e) => {
      if (!includeHidden && e.name.startsWith(".")) return false;
      if (q && !e.name.toLowerCase().includes(q)) return false;
      return true;
    });

    const dirRank = (e: FsEntry) => (isNavigableDir(e) ? 0 : 1);
    const mult = asc ? 1 : -1;

    return [...visible].sort((a, b) => {
      const dr = dirRank(a) - dirRank(b);
      if (dr !== 0) return dr;

      let cmp = 0;
      if (sortKey === "size") {
        cmp = a.size - b.size;
      } else if (sortKey === "modified") {
        cmp = (a.modified_unix ?? 0) - (b.modified_unix ?? 0);
      } else if (sortKey === "permissions") {
        cmp = a.permissions_octal.localeCompare(b.permissions_octal);
      } else {
        cmp = a.name.localeCompare(b.name, undefined, { sensitivity: "base" });
      }
      if (cmp !== 0) return cmp * mult;
      return a.name.localeCompare(b.name, undefined, { sensitivity: "base" });
    });
  }

  const visibleLocalEntries = $derived(
    filterAndSortEntries(
      localEntries,
      localFilter,
      localSortKey,
      localSortAsc,
      showHidden,
    ),
  );

  const visibleRemoteEntries = $derived(
    filterAndSortEntries(
      remoteEntries,
      remoteFilter,
      remoteSortKey,
      remoteSortAsc,
      showHidden,
    ),
  );

  const localBreadcrumbs = $derived(buildBreadcrumbs(localPath || "/"));
  const remoteBreadcrumbs = $derived(buildBreadcrumbs(remotePath || "/"));

  const runningTransferCount = $derived(
    transfers.filter((t) => t.status === "running").length,
  );

  function flashCopiedToast(msg: string) {
    copiedToast = msg;
    if (copiedToastTimer) clearTimeout(copiedToastTimer);
    copiedToastTimer = setTimeout(() => {
      copiedToast = null;
    }, 1500);
  }

  async function copyText(text: string, label = "Path disalin") {
    try {
      await api.clipboardWrite(text, false);
      flashCopiedToast(label);
      return;
    } catch {
      // Fallback
    }
    try {
      await navigator.clipboard.writeText(text);
      flashCopiedToast(label);
    } catch {
      // Ignore
    }
  }

  async function loadLocalDir(targetPath: string) {
    localLoading = true;
    localError = null;
    try {
      const res = await api.localFsListDir(targetPath);
      localPath = res.path;
      localEntries = res.entries;
      localSelected = new Set();
      localLastClickedIdx = null;
    } catch (err) {
      localError = typeof err === "string" ? err : String(err);
    } finally {
      localLoading = false;
    }
  }

  async function loadRemoteDir(targetPath: string) {
    if (!sftpSessionId) return;
    remoteLoading = true;
    remoteError = null;
    try {
      const res = await api.sftpListDir(sftpSessionId, targetPath);
      remotePath = res.path;
      remoteEntries = res.entries;
      remoteSelected = new Set();
      remoteLastClickedIdx = null;
    } catch (err) {
      remoteError = typeof err === "string" ? err : String(err);
    } finally {
      remoteLoading = false;
    }
  }

  async function connectSftp(overridePassword?: string, savePassword = true) {
    if (!session?.hostId) return;
    const gen = ++connectGeneration;
    isConnecting = true;
    promptPasswordOpen = false;
    remoteError = null;

    if (sftpSessionId) {
      const prev = sftpSessionId;
      sftpSessionId = null;
      await api.sftpDisconnect(prev).catch(() => {});
    }

    const host = vaultStore.hosts.find((h) => h.id === session.hostId);
    if (
      host &&
      host.auth_type === "password" &&
      !host.has_password &&
      !overridePassword
    ) {
      sessionsStore.updateSession(sessionId, {
        status: "disconnected",
        errorMessage: "Password diperlukan untuk koneksi SFTP",
        backendSessionId: undefined,
      });
      promptPasswordOpen = true;
      isConnecting = false;
      await tick();
      promptPasswordEl?.focus();
      return;
    }

    sessionsStore.updateSession(sessionId, {
      status: "connecting",
      errorMessage: undefined,
      backendSessionId: undefined,
    });

    try {
      const res = await api.sftpConnect(
        session.hostId,
        overridePassword ?? null,
        savePassword,
      );
      if (gen !== connectGeneration) {
        api.sftpDisconnect(res.sftp_session_id).catch(() => {});
        return;
      }
      sftpSessionId = res.sftp_session_id;
      remoteHome = res.remote_cwd || "/";
      sessionsStore.updateSession(sessionId, {
        status: "connected",
        backendSessionId: res.sftp_session_id,
        errorMessage: undefined,
      });
      vaultStore.loadAll().catch(() => {});
      await loadRemoteDir(res.remote_cwd || "/");
    } catch (err) {
      if (gen !== connectGeneration) return;
      const msg = typeof err === "string" ? err : String(err);
      sessionsStore.updateSession(sessionId, {
        status: "error",
        errorMessage: msg,
        backendSessionId: undefined,
      });
      remoteError = msg;
      if (
        msg.toLowerCase().includes("auth") ||
        msg.toLowerCase().includes("password") ||
        msg.toLowerCase().includes("ssh-agent")
      ) {
        promptPasswordOpen = true;
        await tick();
        promptPasswordEl?.focus();
      }
    } finally {
      if (gen === connectGeneration) {
        isConnecting = false;
      }
    }
  }

  function submitPasswordRetry(e: SubmitEvent) {
    e.preventDefault();
    const pw = promptPassword;
    promptPassword = "";
    connectSftp(pw, savePromptPassword);
  }

  function toggleSort(side: PaneSide, key: SortKey) {
    if (side === "local") {
      if (localSortKey === key) localSortAsc = !localSortAsc;
      else {
        localSortKey = key;
        localSortAsc = key === "name";
      }
    } else {
      if (remoteSortKey === key) remoteSortAsc = !remoteSortAsc;
      else {
        remoteSortKey = key;
        remoteSortAsc = key === "name";
      }
    }
  }

  async function beginEditPath(side: PaneSide) {
    if (side === "local") {
      localPathInput = localPath;
      localEditingPath = true;
      await tick();
      localPathInputEl?.focus();
      localPathInputEl?.select();
    } else {
      remotePathInput = remotePath;
      remoteEditingPath = true;
      await tick();
      remotePathInputEl?.focus();
      remotePathInputEl?.select();
    }
  }

  function submitPathEdit(side: PaneSide) {
    if (side === "local") {
      const target = localPathInput.trim();
      localEditingPath = false;
      if (target && target !== localPath) {
        loadLocalDir(target);
      }
    } else {
      const target = remotePathInput.trim();
      remoteEditingPath = false;
      if (target && target !== remotePath) {
        loadRemoteDir(target);
      }
    }
  }

  function handleRowClick(
    e: MouseEvent,
    side: PaneSide,
    entry: FsEntry,
    index: number,
  ) {
    if (suppressRowClick) return;
    const list = side === "local" ? visibleLocalEntries : visibleRemoteEntries;
    const currentSet = side === "local" ? localSelected : remoteSelected;
    const lastIdx = side === "local" ? localLastClickedIdx : remoteLastClickedIdx;

    let next = new Set(currentSet);
    if (e.shiftKey && lastIdx !== null && lastIdx >= 0 && lastIdx < list.length) {
      const lo = Math.min(lastIdx, index);
      const hi = Math.max(lastIdx, index);
      if (!e.ctrlKey && !e.metaKey) next = new Set();
      for (let i = lo; i <= hi; i++) {
        next.add(list[i].path);
      }
    } else if (e.ctrlKey || e.metaKey) {
      if (next.has(entry.path)) next.delete(entry.path);
      else next.add(entry.path);
    } else {
      next = new Set([entry.path]);
    }

    if (side === "local") {
      localSelected = next;
      localLastClickedIdx = index;
    } else {
      remoteSelected = next;
      remoteLastClickedIdx = index;
    }
  }

  function handleRowDblClick(side: PaneSide, entry: FsEntry) {
    if (isNavigableDir(entry)) {
      if (side === "local") {
        loadLocalDir(entry.path);
      } else {
        loadRemoteDir(entry.path);
      }
      return;
    }
    openQuickEditor(side, entry.path, entry.name);
  }

  // --- Phase 3: Mkdir, New File, Rename, Delete, Chmod & Quick Text Editor ---

  function refreshSide(side: PaneSide) {
    if (side === "local") {
      return loadLocalDir(localPath || localHome);
    }
    return loadRemoteDir(remotePath || remoteHome);
  }

  async function openNameDialog(
    kind: "mkdir" | "mkfile" | "rename",
    side: PaneSide,
    targetPath: string,
    initialValue = "",
  ) {
    nameDialog = { kind, side, targetPath, initialValue };
    nameDialogValue = initialValue;
    nameDialogError = null;
    nameDialogBusy = false;
    await tick();
    nameDialogInputEl?.focus();
    nameDialogInputEl?.select();
  }

  async function submitNameDialog(e: SubmitEvent) {
    e.preventDefault();
    if (!nameDialog || nameDialogBusy) return;
    const clean = nameDialogValue.trim();
    if (!clean) {
      nameDialogError = "Nama tidak boleh kosong.";
      return;
    }
    if (clean === "." || clean === ".." || clean.includes("/") || clean.includes("\\")) {
      nameDialogError = "Nama tidak boleh mengandung karakter '/' atau '..'.";
      return;
    }

    const { kind, side, targetPath } = nameDialog;
    nameDialogBusy = true;
    nameDialogError = null;
    try {
      if (kind === "mkdir") {
        if (side === "local") {
          await api.localFsMkdir(targetPath, clean);
        } else {
          if (!sftpSessionId) throw new Error("Sesi SFTP belum terhubung");
          await api.sftpMkdir(sftpSessionId, targetPath, clean);
        }
        nameDialog = null;
        await refreshSide(side);
        flashCopiedToast("Folder dibuat");
      } else if (kind === "mkfile") {
        let createdPath: string;
        if (side === "local") {
          createdPath = await api.localFsCreateFile(targetPath, clean);
        } else {
          if (!sftpSessionId) throw new Error("Sesi SFTP belum terhubung");
          createdPath = await api.sftpCreateFile(sftpSessionId, targetPath, clean);
        }
        nameDialog = null;
        await refreshSide(side);
        editorTarget = {
          side,
          path: createdPath,
          filename: clean,
          content: "",
        };
      } else {
        if (side === "local") {
          await api.localFsRename(targetPath, clean);
        } else {
          if (!sftpSessionId) throw new Error("Sesi SFTP belum terhubung");
          await api.sftpRename(sftpSessionId, targetPath, clean);
        }
        nameDialog = null;
        await refreshSide(side);
        flashCopiedToast("Nama diperbarui");
      }
    } catch (err) {
      nameDialogError = typeof err === "string" ? err : String(err);
    } finally {
      nameDialogBusy = false;
    }
  }

  function openDeleteConfirmation(side: PaneSide, paths: string[]) {
    if (paths.length === 0) return;
    const firstBase = paths[0].split(/[\\/]/).filter(Boolean).pop() ?? paths[0];
    const label =
      paths.length === 1 ? `"${firstBase}"` : `${paths.length} item terpilih`;
    deleteError = null;
    deleteBusy = false;
    deleteDialog = { side, paths, label };
  }

  async function confirmDeleteItems() {
    if (!deleteDialog || deleteBusy) return;
    const { side, paths } = deleteDialog;
    deleteBusy = true;
    deleteError = null;
    try {
      if (side === "local") {
        await api.localFsDelete(paths);
      } else {
        if (!sftpSessionId) throw new Error("Sesi SFTP belum terhubung");
        await api.sftpDelete(sftpSessionId, paths);
      }
      deleteDialog = null;
      await refreshSide(side);
      flashCopiedToast("Berhasil dihapus");
    } catch (err) {
      deleteError = typeof err === "string" ? err : String(err);
    } finally {
      deleteBusy = false;
    }
  }

  async function applyChmod(side: PaneSide, targetPath: string, mode: number) {
    if (side === "local") {
      await api.localFsChmod(targetPath, mode);
    } else {
      if (!sftpSessionId) throw new Error("Sesi SFTP belum terhubung");
      await api.sftpChmod(sftpSessionId, targetPath, mode);
    }
    await refreshSide(side);
    flashCopiedToast(`Permission diubah (${mode.toString(8).padStart(3, "0")})`);
  }

  async function openQuickEditor(side: PaneSide, targetPath: string, filename: string) {
    if (openingEditorPath) return;
    actionError = null;
    openingEditorPath = targetPath;
    try {
      const res =
        side === "local"
          ? await api.localFsReadText(targetPath)
          : sftpSessionId
            ? await api.sftpReadText(sftpSessionId, targetPath)
            : null;
      if (!res) throw new Error("Sesi SFTP belum terhubung");
      editorTarget = {
        side,
        path: res.path,
        filename,
        content: res.content,
      };
    } catch (err) {
      actionError = typeof err === "string" ? err : String(err);
    } finally {
      openingEditorPath = null;
    }
  }

  async function saveQuickEditorContent(side: PaneSide, targetPath: string, nextContent: string) {
    if (side === "local") {
      await api.localFsWriteText(targetPath, nextContent);
    } else {
      if (!sftpSessionId) throw new Error("Sesi SFTP belum terhubung");
      await api.sftpWriteText(sftpSessionId, targetPath, nextContent);
    }
    await refreshSide(side);
  }

  // --- Phase 2: Streaming Upload & Download Queue ---

  function upsertTransfer(id: string, patch: Partial<SftpTransferItem>) {
    transfers = transfers.map((t) => (t.id === id ? { ...t, ...patch } : t));
  }

  async function startUpload(paths: string[]) {
    if (!sftpSessionId || paths.length === 0) return;
    const destDir = remotePath || "/";
    const firstBase = paths[0].split(/[\\/]/).filter(Boolean).pop() ?? paths[0];
    const label =
      paths.length === 1
        ? `${firstBase} → ${destDir}`
        : `${paths.length} item → ${destDir}`;

    transferDrawerOpen = true;
    let tempId = `pending-${crypto.randomUUID()}`;

    const handleEvent = (ev: SftpTransferEvent) => {
      const id = ev.transfer_id;
      if (!transfers.some((t) => t.id === id)) {
        transfers = transfers.map((t) => (t.id === tempId ? { ...t, id } : t));
        tempId = id;
      }
      if (ev.event === "progress") {
        upsertTransfer(id, {
          currentFile: ev.current_file,
          bytesDone: ev.bytes_done,
          bytesTotal: ev.bytes_total,
          filesDone: ev.files_done,
          filesTotal: ev.files_total,
          status: "running",
        });
      } else if (ev.event === "completed") {
        upsertTransfer(id, {
          bytesDone: ev.bytes_total,
          bytesTotal: ev.bytes_total,
          filesDone: ev.files_total,
          filesTotal: ev.files_total,
          status: "completed",
        });
        if (remotePath === destDir) {
          loadRemoteDir(destDir);
        }
      } else if (ev.event === "failed") {
        upsertTransfer(id, {
          status: ev.cancelled ? "cancelled" : "failed",
          error: ev.error,
        });
        if (remotePath === destDir) {
          loadRemoteDir(destDir);
        }
      }
    };

    transfers = [
      {
        id: tempId,
        direction: "upload",
        label,
        currentFile: firstBase,
        bytesDone: 0,
        bytesTotal: 0,
        filesDone: 0,
        filesTotal: paths.length,
        status: "running",
      },
      ...transfers,
    ];

    try {
      const realId = await api.sftpUpload(
        sftpSessionId,
        paths,
        destDir,
        handleEvent,
      );
      if (tempId !== realId && transfers.some((t) => t.id === tempId)) {
        transfers = transfers.map((t) =>
          t.id === tempId ? { ...t, id: realId } : t,
        );
      }
    } catch (err) {
      upsertTransfer(tempId, {
        status: "failed",
        error: typeof err === "string" ? err : String(err),
      });
    }
  }

  async function startDownload(paths: string[]) {
    if (!sftpSessionId || paths.length === 0 || !localPath) return;
    const destDir = localPath;
    const firstBase = paths[0].split("/").filter(Boolean).pop() ?? paths[0];
    const label =
      paths.length === 1
        ? `${firstBase} → ${destDir}`
        : `${paths.length} item → ${destDir}`;

    transferDrawerOpen = true;
    let tempId = `pending-${crypto.randomUUID()}`;

    const handleEvent = (ev: SftpTransferEvent) => {
      const id = ev.transfer_id;
      if (!transfers.some((t) => t.id === id)) {
        transfers = transfers.map((t) => (t.id === tempId ? { ...t, id } : t));
        tempId = id;
      }
      if (ev.event === "progress") {
        upsertTransfer(id, {
          currentFile: ev.current_file,
          bytesDone: ev.bytes_done,
          bytesTotal: ev.bytes_total,
          filesDone: ev.files_done,
          filesTotal: ev.files_total,
          status: "running",
        });
      } else if (ev.event === "completed") {
        upsertTransfer(id, {
          bytesDone: ev.bytes_total,
          bytesTotal: ev.bytes_total,
          filesDone: ev.files_total,
          filesTotal: ev.files_total,
          status: "completed",
        });
        if (localPath === destDir) {
          loadLocalDir(destDir);
        }
      } else if (ev.event === "failed") {
        upsertTransfer(id, {
          status: ev.cancelled ? "cancelled" : "failed",
          error: ev.error,
        });
        if (localPath === destDir) {
          loadLocalDir(destDir);
        }
      }
    };

    transfers = [
      {
        id: tempId,
        direction: "download",
        label,
        currentFile: firstBase,
        bytesDone: 0,
        bytesTotal: 0,
        filesDone: 0,
        filesTotal: paths.length,
        status: "running",
      },
      ...transfers,
    ];

    try {
      const realId = await api.sftpDownload(
        sftpSessionId,
        paths,
        destDir,
        handleEvent,
      );
      if (tempId !== realId && transfers.some((t) => t.id === tempId)) {
        transfers = transfers.map((t) =>
          t.id === tempId ? { ...t, id: realId } : t,
        );
      }
    } catch (err) {
      upsertTransfer(tempId, {
        status: "failed",
        error: typeof err === "string" ? err : String(err),
      });
    }
  }

  function cancelTransfer(id: string) {
    if (id.startsWith("pending-")) return;
    api.sftpCancelTransfer(id).catch(() => {});
  }

  function clearFinishedTransfers() {
    transfers = transfers.filter((t) => t.status === "running");
  }

  // --- Pointer-Based Pane-to-Pane Drag-and-Drop ---

  function cleanupPointerDragListeners() {
    window.removeEventListener("pointermove", handleDragPointerMove);
    window.removeEventListener("pointerup", handleDragPointerUp);
    window.removeEventListener("pointercancel", handleDragPointerUp);
  }

  function handleRowPointerDown(
    e: PointerEvent,
    side: PaneSide,
    entry: FsEntry,
  ) {
    if (e.button !== 0) return;
    const target = e.target as HTMLElement | null;
    if (target?.closest("button, input")) return;

    pendingDrag = {
      source: side,
      pointerId: e.pointerId,
      startX: e.clientX,
      startY: e.clientY,
      entry,
    };

    window.addEventListener("pointermove", handleDragPointerMove);
    window.addEventListener("pointerup", handleDragPointerUp);
    window.addEventListener("pointercancel", handleDragPointerUp);
  }

  function hitTestPane(clientX: number, clientY: number): PaneSide | null {
    if (localPaneEl) {
      const r = localPaneEl.getBoundingClientRect();
      if (
        clientX >= r.left &&
        clientX <= r.right &&
        clientY >= r.top &&
        clientY <= r.bottom
      ) {
        return "local";
      }
    }
    if (remotePaneEl) {
      const r = remotePaneEl.getBoundingClientRect();
      if (
        clientX >= r.left &&
        clientX <= r.right &&
        clientY >= r.top &&
        clientY <= r.bottom
      ) {
        return "remote";
      }
    }
    return null;
  }

  function handleDragPointerMove(e: PointerEvent) {
    if (!pendingDrag || e.pointerId !== pendingDrag.pointerId) return;

    if (!dragState) {
      const dist = Math.hypot(
        e.clientX - pendingDrag.startX,
        e.clientY - pendingDrag.startY,
      );
      if (dist < 6) return;

      closeContextMenu();
      const selSet =
        pendingDrag.source === "local" ? localSelected : remoteSelected;
      const paths = selSet.has(pendingDrag.entry.path)
        ? [...selSet]
        : [pendingDrag.entry.path];

      if (!selSet.has(pendingDrag.entry.path)) {
        if (pendingDrag.source === "local") {
          localSelected = new Set(paths);
        } else {
          remoteSelected = new Set(paths);
        }
      }

      const label =
        paths.length === 1
          ? pendingDrag.entry.name
          : `${paths.length} item dipilih`;

      dragState = {
        source: pendingDrag.source,
        paths,
        label,
        x: e.clientX,
        y: e.clientY,
        hoverTarget: hitTestPane(e.clientX, e.clientY),
      };
      return;
    }

    dragState = {
      ...dragState,
      x: e.clientX,
      y: e.clientY,
      hoverTarget: hitTestPane(e.clientX, e.clientY),
    };
  }

  function handleDragPointerUp(e: PointerEvent) {
    if (!pendingDrag || e.pointerId !== pendingDrag.pointerId) return;
    cleanupPointerDragListeners();

    const active = dragState;
    pendingDrag = null;
    dragState = null;

    if (active) {
      suppressRowClick = true;
      setTimeout(() => {
        suppressRowClick = false;
      }, 0);

      const dropSide = hitTestPane(e.clientX, e.clientY);
      if (active.source === "local" && dropSide === "remote") {
        startUpload(active.paths);
      } else if (active.source === "remote" && dropSide === "local") {
        startDownload(active.paths);
      }
    }
  }

  // --- Center Divider Resize ---

  function startSplitResize(e: MouseEvent) {
    e.preventDefault();
    splitResizeCleanup?.();
    resizingSplit = true;

    const onMove = (ev: MouseEvent) => {
      if (!splitContainerEl) return;
      const rect = splitContainerEl.getBoundingClientRect();
      const ratio = (ev.clientX - rect.left) / Math.max(1, rect.width);
      splitRatio = Math.min(0.75, Math.max(0.25, ratio));
    };

    const cleanup = () => {
      resizingSplit = false;
      window.removeEventListener("mousemove", onMove);
      window.removeEventListener("mouseup", cleanup);
      splitResizeCleanup = null;
    };

    splitResizeCleanup = cleanup;
    window.addEventListener("mousemove", onMove);
    window.addEventListener("mouseup", cleanup);
  }

  // --- Row Context Menu ---

  function closeContextMenu() {
    contextMenu = null;
    window.removeEventListener("mousedown", handleOutsideContextMenu, true);
    window.removeEventListener("keydown", handleContextMenuKeydown);
    window.removeEventListener("resize", closeContextMenu);
  }

  function handleOutsideContextMenu(e: MouseEvent) {
    if (contextMenuEl?.contains(e.target as Node)) return;
    closeContextMenu();
  }

  function handleContextMenuKeydown(e: KeyboardEvent) {
    if (e.key === "Escape") {
      e.preventDefault();
      closeContextMenu();
    }
  }

  function openRowContextMenu(
    e: MouseEvent,
    side: PaneSide,
    entry: FsEntry,
    index: number,
  ) {
    e.preventDefault();
    e.stopPropagation();

    const sel = side === "local" ? localSelected : remoteSelected;
    if (!sel.has(entry.path)) {
      if (side === "local") {
        localSelected = new Set([entry.path]);
        localLastClickedIdx = index;
      } else {
        remoteSelected = new Set([entry.path]);
        remoteLastClickedIdx = index;
      }
    }

    const menuW = 228;
    const menuH = 310;
    const x = Math.max(8, Math.min(e.clientX, window.innerWidth - menuW - 8));
    const y = Math.max(8, Math.min(e.clientY, window.innerHeight - menuH - 8));
    contextMenu = { side, entry, x, y };

    window.addEventListener("mousedown", handleOutsideContextMenu, true);
    window.addEventListener("keydown", handleContextMenuKeydown);
    window.addEventListener("resize", closeContextMenu);
  }

  onMount(() => {
    sessionsStore.registerController(sessionId, {
      sendText: () => {},
      focus: () => {},
      reconnect: () => connectSftp(),
      clear: () => {},
      fit: () => {},
    });

    api
      .localFsHome()
      .then((home) => {
        localHome = home || "/";
        return loadLocalDir(localHome);
      })
      .catch(() => {
        loadLocalDir("/");
      });

    connectSftp();

    getCurrentWebview()
      .onDragDropEvent((ev) => {
        if (!isActiveTab) {
          osDragHovering = false;
          return;
        }
        const payload = ev.payload;
        if (payload.type === "enter" || payload.type === "over") {
          osDragHovering = true;
        } else if (payload.type === "leave") {
          osDragHovering = false;
        } else if (payload.type === "drop") {
          osDragHovering = false;
          if (payload.paths && payload.paths.length > 0 && sftpSessionId) {
            startUpload(payload.paths);
          }
        }
      })
      .then((unlisten) => {
        unlistenOsDrop = unlisten;
      })
      .catch(() => {
        // Ignore outside Tauri desktop context
      });
  });

  onDestroy(() => {
    connectGeneration += 1;
    if (copiedToastTimer) clearTimeout(copiedToastTimer);
    cleanupPointerDragListeners();
    splitResizeCleanup?.();
    closeContextMenu();
    unlistenOsDrop?.();
    sessionsStore.unregisterController(sessionId);
    if (sftpSessionId) {
      const sid = sftpSessionId;
      sftpSessionId = null;
      api.sftpDisconnect(sid).catch(() => {});
    }
  });
</script>

{#snippet paneTable(
  side: PaneSide,
  currentPath: string,
  entries: FsEntry[],
  selectedSet: Set<string>,
  loading: boolean,
  errMsg: string | null,
  sortKey: SortKey,
  sortAsc: boolean,
)}
  <div class="min-h-0 flex-1 overflow-y-auto">
    {#if errMsg}
      <div class="m-3 flex flex-col gap-2 rounded-[12px] border p-3.5 text-xs" style="background-color: var(--ord-error-bg); border-color: var(--ord-error-border); color: var(--ord-on-error-container);">
        <div class="flex items-center gap-2 font-semibold">
          <AlertCircle class="h-4 w-4 shrink-0" />
          <span>Gagal memuat direktori</span>
        </div>
        <p class="break-words">{errMsg}</p>
        <div>
          <button
            type="button"
            class="ord-btn-secondary px-3 py-1 text-xs"
            onclick={() =>
              side === "local"
                ? loadLocalDir(currentPath || localHome)
                : sftpSessionId
                  ? loadRemoteDir(currentPath || remoteHome)
                  : connectSftp()}
          >
            Coba Lagi
          </button>
        </div>
      </div>
    {:else}
      <table class="w-full border-collapse text-left text-xs">
        <thead
          class="sticky top-0 z-10 border-b text-[11px] font-semibold"
          style="background-color: var(--ord-container-low); border-color: var(--ord-outline-variant); color: var(--ord-on-surface-variant);"
        >
          <tr>
            <th class="px-3 py-2">
              <button
                type="button"
                class="inline-flex items-center gap-1 hover:text-[var(--ord-on-surface)]"
                onclick={() => toggleSort(side, "name")}
              >
                <span>Nama</span>
                {#if sortKey === "name"}
                  <span class="text-[10px]">{sortAsc ? "▲" : "▼"}</span>
                {:else}
                  <ArrowUpDown class="h-3 w-3 opacity-45" />
                {/if}
              </button>
            </th>
            <th class="w-24 px-2 py-2 text-right">
              <button
                type="button"
                class="inline-flex items-center justify-end gap-1 hover:text-[var(--ord-on-surface)]"
                onclick={() => toggleSort(side, "size")}
              >
                <span>Ukuran</span>
                {#if sortKey === "size"}
                  <span class="text-[10px]">{sortAsc ? "▲" : "▼"}</span>
                {/if}
              </button>
            </th>
            <th class="hidden w-36 px-2 py-2 lg:table-cell">
              <button
                type="button"
                class="inline-flex items-center gap-1 hover:text-[var(--ord-on-surface)]"
                onclick={() => toggleSort(side, "modified")}
              >
                <span>Diubah</span>
                {#if sortKey === "modified"}
                  <span class="text-[10px]">{sortAsc ? "▲" : "▼"}</span>
                {/if}
              </button>
            </th>
            <th class="hidden w-32 px-3 py-2 xl:table-cell">
              <button
                type="button"
                class="inline-flex items-center gap-1 hover:text-[var(--ord-on-surface)]"
                onclick={() => toggleSort(side, "permissions")}
              >
                <span>Izin</span>
                {#if sortKey === "permissions"}
                  <span class="text-[10px]">{sortAsc ? "▲" : "▼"}</span>
                {/if}
              </button>
            </th>
          </tr>
        </thead>

        <tbody class="divide-y" style="border-color: var(--ord-outline-variant);">
          {#if currentPath && currentPath !== "/"}
            <!-- Parent Directory (..) Row -->
            <tr
              class="cursor-pointer select-none transition-colors hover:bg-[var(--ord-container-low)]"
              title="Klik 2x untuk naik ke folder induk (..)"
              ondblclick={() => {
                const parent = parentPosixPath(currentPath);
                if (side === "local") loadLocalDir(parent);
                else loadRemoteDir(parent);
              }}
            >
              <td class="px-3 py-1.5" colspan="4">
                <div class="flex items-center gap-2 font-medium" style="color: var(--ord-on-surface-variant);">
                  <Folder class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-primary);" />
                  <span>..</span>
                </div>
              </td>
            </tr>
          {/if}

          {#if loading && entries.length === 0}
            <tr>
              <td colspan="4" class="px-3 py-8 text-center" style="color: var(--ord-on-surface-variant);">
                Memuat isi direktori...
              </td>
            </tr>
          {:else if entries.length === 0}
            <tr>
              <td colspan="4" class="px-3 py-8 text-center" style="color: var(--ord-on-surface-variant);">
                {side === "remote" && !sftpSessionId
                  ? "Menunggu koneksi SFTP..."
                  : "Folder kosong atau tidak ada item yang cocok dengan filter."}
              </td>
            </tr>
          {:else}
            {#each entries as entry, idx (entry.path)}
              {@const isSelected = selectedSet.has(entry.path)}
              {@const isDir = isNavigableDir(entry)}
              <tr
                class="group cursor-pointer select-none transition-colors"
                style={isSelected
                  ? "background-color: var(--ord-secondary-container-soft); color: var(--ord-on-secondary-container);"
                  : undefined}
                onpointerdown={(e) => handleRowPointerDown(e, side, entry)}
                onclick={(e) => handleRowClick(e, side, entry, idx)}
                ondblclick={() => handleRowDblClick(side, entry)}
                oncontextmenu={(e) => openRowContextMenu(e, side, entry, idx)}
              >
                <td class="max-w-0 px-3 py-1.5">
                  <div class="flex items-center justify-between gap-2">
                    <div class="flex min-w-0 items-center gap-2">
                      {#if isDir}
                        <Folder
                          class="h-3.5 w-3.5 shrink-0"
                          style="color: var(--ord-primary);"
                        />
                      {:else if entry.kind === "symlink"}
                        <Link2
                          class="h-3.5 w-3.5 shrink-0"
                          style="color: var(--ord-secondary);"
                        />
                      {:else}
                        <FileText
                          class="h-3.5 w-3.5 shrink-0"
                          style="color: var(--ord-on-surface-variant);"
                        />
                      {/if}
                      <span
                        class="truncate font-medium"
                        style={isSelected
                          ? "color: var(--ord-on-secondary-container);"
                          : "color: var(--ord-on-surface);"}
                        title={entry.path}
                      >
                        {entry.name}
                      </span>
                    </div>

                    <div class="hidden shrink-0 items-center gap-0.5 group-hover:flex">
                      {#if !isDir}
                        <button
                          type="button"
                          disabled={openingEditorPath === entry.path}
                          class="rounded-[6px] p-1 hover:bg-[var(--ord-card)] disabled:opacity-40"
                          style="color: var(--ord-primary);"
                          title="Edit file teks (Quick Editor)"
                          onclick={(e) => {
                            e.stopPropagation();
                            openQuickEditor(side, entry.path, entry.name);
                          }}
                        >
                          <FileCode2 class="h-3 w-3" />
                        </button>
                      {/if}

                      {#if side === "local"}
                        <button
                          type="button"
                          disabled={!sftpSessionId}
                          class="rounded-[6px] p-1 hover:bg-[var(--ord-card)] disabled:opacity-40"
                          style="color: var(--ord-primary);"
                          title="Upload ke folder Remote aktif"
                          onclick={(e) => {
                            e.stopPropagation();
                            startUpload([entry.path]);
                          }}
                        >
                          <Upload class="h-3 w-3" />
                        </button>
                      {:else}
                        <button
                          type="button"
                          disabled={!sftpSessionId}
                          class="rounded-[6px] p-1 hover:bg-[var(--ord-card)] disabled:opacity-40"
                          style="color: var(--ord-primary);"
                          title="Download ke folder Lokal aktif"
                          onclick={(e) => {
                            e.stopPropagation();
                            startDownload([entry.path]);
                          }}
                        >
                          <Download class="h-3 w-3" />
                        </button>
                      {/if}

                      <button
                        type="button"
                        class="rounded-[6px] p-1 hover:bg-[var(--ord-card)]"
                        style="color: var(--ord-on-surface-variant);"
                        title="Salin path lengkap"
                        onclick={(e) => {
                          e.stopPropagation();
                          copyText(entry.path);
                        }}
                      >
                        <Copy class="h-3 w-3" />
                      </button>
                    </div>
                  </div>
                </td>

                <td
                  class="ord-mono whitespace-nowrap px-2 py-1.5 text-right text-[11px]"
                  style="color: var(--ord-on-surface-variant);"
                >
                  {entry.kind === "dir" ? "—" : formatBytes(entry.size)}
                </td>

                <td
                  class="ord-mono hidden whitespace-nowrap px-2 py-1.5 text-[11px] lg:table-cell"
                  style="color: var(--ord-on-surface-variant);"
                >
                  {formatModified(entry.modified_unix)}
                </td>

                <td
                  class="ord-mono hidden whitespace-nowrap px-3 py-1.5 text-[11px] xl:table-cell"
                  style="color: var(--ord-on-surface-variant);"
                >
                  {entry.permissions_rwx} ({entry.permissions_octal})
                </td>
              </tr>
            {/each}
          {/if}
        </tbody>
      </table>
    {/if}
  </div>
{/snippet}

<div
  class="relative flex h-full w-full flex-col gap-2 overflow-hidden"
  class:select-none={resizingSplit || dragState !== null}
  style="background-color: var(--ord-surface);"
>
  <!-- Top Stitch SFTP Session Info & Global Toolbar Card -->
  <section
    aria-label="Info sesi SFTP"
    class="flex shrink-0 items-center justify-between gap-3 rounded-[12px] border px-4 py-2"
    style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
  >
    <div class="flex min-w-0 items-center gap-3">
      {#if session?.status === "connected"}
        <span
          class="inline-flex shrink-0 items-center gap-1 rounded-full px-2 py-0.5 text-[11px] font-medium"
          style="background-color: var(--ord-success-container); color: var(--ord-on-success-container);"
        >
          <span
            class="h-1.5 w-1.5 shrink-0 rounded-full"
            style="background-color: var(--ord-success);"
          ></span>
          <span>Terhubung</span>
        </span>
      {:else if session?.status === "connecting" || isConnecting}
        <span
          class="inline-flex shrink-0 items-center gap-1 rounded-full px-2 py-0.5 text-[11px] font-medium"
          style="background-color: var(--ord-warning-container); color: var(--ord-on-warning-container);"
        >
          <span
            class="h-1.5 w-1.5 shrink-0 animate-pulse rounded-full"
            style="background-color: var(--ord-warning);"
          ></span>
          <span>Menghubungkan</span>
        </span>
      {:else}
        <span
          class="inline-flex shrink-0 items-center gap-1 rounded-full px-2 py-0.5 text-[11px] font-medium"
          style="background-color: var(--ord-error-bg); color: var(--ord-on-error-container);"
        >
          <span
            class="h-1.5 w-1.5 shrink-0 rounded-full"
            style="background-color: var(--ord-error);"
          ></span>
          <span>Terputus</span>
        </span>
      {/if}

      <div class="flex min-w-0 items-center gap-2">
        <FolderSync class="h-4 w-4 shrink-0" style="color: var(--ord-primary);" />
        <h1
          class="ord-display shrink-0 text-[14px] font-semibold leading-5"
          style="color: var(--ord-on-surface);"
        >
          {session?.title ?? "SFTP"}
        </h1>
      </div>

      <span
        class="ord-mono hidden truncate text-xs sm:inline"
        style="color: var(--ord-on-surface-variant);"
      >
        {session?.subtitle}
      </span>
    </div>

    <div class="flex shrink-0 items-center gap-1.5">
      {#if copiedToast}
        <span
          class="mr-1 rounded-full px-2.5 py-0.5 text-[11px] font-medium"
          style="background-color: var(--ord-success-container); color: var(--ord-on-success-container);"
        >
          {copiedToast}
        </span>
      {/if}

      <button
        type="button"
        class="inline-flex items-center gap-1.5 rounded-[8px] border px-2.5 py-1 text-xs font-medium transition-colors"
        style={showHidden
          ? "background-color: var(--ord-secondary-container); border-color: var(--ord-primary-border); color: var(--ord-on-secondary-container);"
          : "background-color: var(--ord-container-low); border-color: var(--ord-outline-variant); color: var(--ord-on-surface-variant);"}
        title="Tampilkan atau sembunyikan dotfiles (.)"
        onclick={() => (showHidden = !showHidden)}
      >
        {#if showHidden}
          <Eye class="h-3.5 w-3.5" />
        {:else}
          <EyeOff class="h-3.5 w-3.5" />
        {/if}
        <span class="hidden md:inline">Dotfiles</span>
      </button>

      {#if transfers.length > 0}
        <button
          type="button"
          class="inline-flex items-center gap-1.5 rounded-[8px] border px-2.5 py-1 text-xs font-medium transition-colors"
          style={transferDrawerOpen
            ? "background-color: var(--ord-secondary-container); border-color: var(--ord-primary-border); color: var(--ord-on-secondary-container);"
            : "background-color: var(--ord-container-low); border-color: var(--ord-outline-variant); color: var(--ord-on-surface-variant);"}
          title="Tampilkan / sembunyikan antrean transfer"
          onclick={() => (transferDrawerOpen = !transferDrawerOpen)}
        >
          <span>Transfer ({runningTransferCount > 0 ? `${runningTransferCount} jalan` : transfers.length})</span>
        </button>
      {/if}

      <button
        type="button"
        class="inline-flex h-8 w-8 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-on-surface)]"
        style="color: var(--ord-on-surface-variant);"
        title="Sambungkan ulang SFTP"
        aria-label="Sambungkan ulang SFTP"
        onclick={() => connectSftp()}
      >
        <RotateCw class={`h-3.5 w-3.5 ${isConnecting ? "animate-spin" : ""}`} />
      </button>
    </div>
  </section>

  <!-- Inline Password Prompt Banner if required -->
  {#if promptPasswordOpen}
    <form
      onsubmit={submitPasswordRetry}
      class="flex shrink-0 flex-wrap items-center gap-2.5 rounded-[12px] border px-4 py-2.5 text-xs"
      style="background-color: var(--ord-warning-container); border-color: var(--ord-outline-variant);"
    >
      <span class="font-medium" style="color: var(--ord-on-warning-container);">
        Masukkan password SSH untuk SFTP:
      </span>
      <input
        bind:this={promptPasswordEl}
        type="password"
        bind:value={promptPassword}
        placeholder="Password..."
        class="ord-input-pill w-56 px-3 py-1 text-xs"
      />
      <label
        class="flex cursor-pointer items-center gap-1.5 text-[11px]"
        style="color: var(--ord-on-warning-container);"
      >
        <input
          type="checkbox"
          bind:checked={savePromptPassword}
          class="h-3.5 w-3.5 accent-[#3525CD]"
        />
        Simpan password di Vault
      </label>
      <button type="submit" class="ord-btn-primary px-3.5 py-1 text-xs">
        Konek SFTP
      </button>
      <button
        type="button"
        class="rounded-full px-2.5 py-1 text-xs hover:bg-[var(--ord-card)]"
        style="color: var(--ord-on-warning-container);"
        onclick={() => (promptPasswordOpen = false)}
      >
        Batal
      </button>
    </form>
  {/if}

  {#if actionError}
    <div
      class="flex shrink-0 items-center justify-between gap-3 rounded-[12px] border px-4 py-2 text-xs"
      style="background-color: var(--ord-error-bg); border-color: var(--ord-error-border); color: var(--ord-on-error-container);"
    >
      <div class="flex min-w-0 items-center gap-2">
        <AlertCircle class="h-4 w-4 shrink-0" />
        <span class="truncate font-medium">{actionError}</span>
      </div>
      <button
        type="button"
        aria-label="Tutup pesan error"
        class="rounded-full p-1 hover:bg-[var(--ord-card)]"
        onclick={() => (actionError = null)}
      >
        <X class="h-3.5 w-3.5" />
      </button>
    </div>
  {/if}

  <!-- Dual-Pane Local <-> Remote Workspace -->
  <div
    bind:this={splitContainerEl}
    class="flex min-h-0 flex-1 overflow-hidden"
  >
    <!-- LEFT PANE: KOMPUTER LOKAL -->
    <section
      bind:this={localPaneEl}
      aria-label="Panel file lokal"
      class="relative flex min-h-0 min-w-0 flex-col overflow-hidden rounded-[12px] border transition-colors"
      style:flex-basis={`calc(${(splitRatio * 100).toFixed(2)}% - 5px)`}
      style:flex-grow="0"
      style:flex-shrink="0"
      style:background-color="var(--ord-card)"
      style:border-color={dragState?.source === "remote" && dragState?.hoverTarget === "local"
        ? "var(--ord-primary)"
        : "var(--ord-outline-variant)"}
    >
      {#if dragState?.source === "remote" && dragState?.hoverTarget === "local"}
        <div
          class="pointer-events-none absolute inset-0 z-20 flex items-center justify-center rounded-[12px] border-2 border-dashed p-4"
          style="background-color: var(--ord-primary-tint); border-color: var(--ord-primary);"
        >
          <div
            class="flex items-center gap-2 rounded-full border px-4 py-2 text-xs font-semibold"
            style="background-color: var(--ord-card); border-color: var(--ord-primary); color: var(--ord-primary); box-shadow: var(--ord-shadow-pop);"
          >
            <Download class="h-4 w-4" />
            <span>Lepaskan untuk Download {dragState.label} ke {localPath}</span>
          </div>
        </div>
      {/if}

      <!-- Local Pane Header -->
      <div
        class="flex items-center justify-between gap-2 border-b px-3.5 py-2.5"
        style="border-color: var(--ord-outline-variant);"
      >
        <div class="flex min-w-0 items-center gap-2">
          <Laptop class="h-4 w-4 shrink-0" style="color: var(--ord-primary);" />
          <span class="truncate text-xs font-semibold" style="color: var(--ord-on-surface);">
            Komputer Lokal
          </span>
          <span
            class="ord-mono rounded-full px-2 py-0.5 text-[10.5px]"
            style="background-color: var(--ord-container-low); color: var(--ord-on-surface-variant);"
          >
            {visibleLocalEntries.length}
          </span>
        </div>

        <div class="flex shrink-0 items-center gap-1">
          <button
            type="button"
            disabled={!localPath}
            class="inline-flex h-7 w-7 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-on-surface)] disabled:opacity-40"
            style="color: var(--ord-on-surface-variant);"
            title="Buat file teks baru"
            onclick={() => openNameDialog("mkfile", "local", localPath)}
          >
            <FilePlus2 class="h-3.5 w-3.5" />
          </button>

          <button
            type="button"
            disabled={!localPath}
            class="inline-flex h-7 w-7 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-on-surface)] disabled:opacity-40"
            style="color: var(--ord-on-surface-variant);"
            title="Buat folder baru"
            onclick={() => openNameDialog("mkdir", "local", localPath)}
          >
            <FolderPlus class="h-3.5 w-3.5" />
          </button>

          <button
            type="button"
            disabled={localSelected.size === 0}
            class="inline-flex h-7 w-7 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-error-bg)] hover:text-[var(--ord-on-error-container)] disabled:opacity-40"
            style="color: var(--ord-on-surface-variant);"
            title="Hapus item terpilih"
            onclick={() => openDeleteConfirmation("local", [...localSelected])}
          >
            <Trash2 class="h-3.5 w-3.5" />
          </button>

          <button
            type="button"
            disabled={localSelected.size === 0 || !sftpSessionId}
            class="ord-btn-primary ml-0.5 inline-flex items-center gap-1.5 px-3 py-1 text-[11px] disabled:opacity-40"
            title="Upload file/folder terpilih ke folder Remote aktif"
            onclick={() => startUpload([...localSelected])}
          >
            <Upload class="h-3 w-3" />
            <span>Upload{localSelected.size > 0 ? ` (${localSelected.size})` : ""} →</span>
          </button>
        </div>
      </div>

      <!-- Local Navigation & Filter Bar -->
      <div
        class="flex flex-wrap items-center gap-1.5 border-b px-3 py-2"
        style="background-color: var(--ord-surface); border-color: var(--ord-outline-variant);"
      >
        <button
          type="button"
          disabled={!localPath || localPath === "/"}
          class="inline-flex h-7 w-7 shrink-0 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)] disabled:opacity-40"
          style="color: var(--ord-on-surface-variant);"
          title="Naik satu folder (..)"
          onclick={() => loadLocalDir(parentPosixPath(localPath))}
        >
          <ArrowUp class="h-3.5 w-3.5" />
        </button>

        <button
          type="button"
          class="inline-flex h-7 w-7 shrink-0 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)]"
          style="color: var(--ord-on-surface-variant);"
          title="Ke folder Home lokal"
          onclick={() => loadLocalDir(localHome)}
        >
          <Home class="h-3.5 w-3.5" />
        </button>

        <button
          type="button"
          class="inline-flex h-7 w-7 shrink-0 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)]"
          style="color: var(--ord-on-surface-variant);"
          title="Refresh direktori lokal"
          onclick={() => loadLocalDir(localPath || localHome)}
        >
          <RotateCw class={`h-3.5 w-3.5 ${localLoading ? "animate-spin" : ""}`} />
        </button>

        <!-- Breadcrumb / Editable Path Box -->
        {#if localEditingPath}
          <input
            bind:this={localPathInputEl}
            type="text"
            bind:value={localPathInput}
            class="ord-input ord-mono min-w-0 flex-1 px-2.5 py-1 text-xs"
            onblur={() => (localEditingPath = false)}
            onkeydown={(e) => {
              if (e.key === "Enter") {
                e.preventDefault();
                submitPathEdit("local");
              } else if (e.key === "Escape") {
                e.preventDefault();
                localEditingPath = false;
              }
            }}
          />
        {:else}
          <!-- svelte-ignore a11y_click_events_have_key_events -->
          <!-- svelte-ignore a11y_no_static_element_interactions -->
          <div
            class="ord-mono flex min-w-0 flex-1 cursor-text items-center gap-0.5 overflow-x-auto rounded-[8px] border px-2 py-1 text-[11.5px]"
            style="background-color: var(--ord-card); border-color: var(--ord-outline-variant); color: var(--ord-on-surface);"
            title="Klik segmen untuk pindah folder, atau klik area kosong untuk ketik path"
            onclick={(e) => {
              if (e.target === e.currentTarget) beginEditPath("local");
            }}
          >
            {#each localBreadcrumbs as crumb, i (crumb.fullPath)}
              {#if i > 0 && crumb.label !== "/"}
                <span class="px-0.5 opacity-45">/</span>
              {/if}
              <button
                type="button"
                class="shrink-0 rounded px-1 py-0.2 hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-primary)]"
                onclick={(e) => {
                  e.stopPropagation();
                  loadLocalDir(crumb.fullPath);
                }}
              >
                {crumb.label}
              </button>
            {/each}
            <button
              type="button"
              aria-label="Ketik path lokal"
              class="min-w-4 flex-1 self-stretch text-left"
              onclick={() => beginEditPath("local")}
            ></button>
          </div>
        {/if}

        <div class="relative flex w-32 shrink-0 items-center">
          <Search
            class="pointer-events-none absolute left-2 h-3 w-3"
            style="color: var(--ord-on-surface-variant);"
          />
          <input
            type="search"
            bind:value={localFilter}
            placeholder="Filter..."
            class="ord-input w-full py-1 pr-2 pl-6 text-xs"
          />
        </div>
      </div>

      {@render paneTable(
        "local",
        localPath,
        visibleLocalEntries,
        localSelected,
        localLoading,
        localError,
        localSortKey,
        localSortAsc,
      )}
    </section>

    <!-- RESIZABLE CENTER HANDLE -->
    <!-- svelte-ignore a11y_no_static_element_interactions -->
    <div
      class="group flex w-2.5 shrink-0 cursor-col-resize items-center justify-center"
      onmousedown={startSplitResize}
    >
      <span
        class="h-10 w-1 rounded-full transition-colors"
        style={resizingSplit
          ? "background-color: var(--ord-primary);"
          : "background-color: var(--ord-outline-variant);"}
      ></span>
    </div>

    <!-- RIGHT PANE: SERVER REMOTE SFTP -->
    <section
      bind:this={remotePaneEl}
      aria-label="Panel file remote SFTP"
      class="relative flex min-h-0 min-w-0 flex-1 flex-col overflow-hidden rounded-[12px] border transition-colors"
      style:background-color="var(--ord-card)"
      style:border-color={osDragHovering ||
      (dragState?.source === "local" && dragState?.hoverTarget === "remote")
        ? "var(--ord-primary)"
        : "var(--ord-outline-variant)"}
    >
      {#if osDragHovering || (dragState?.source === "local" && dragState?.hoverTarget === "remote")}
        <div
          class="pointer-events-none absolute inset-0 z-20 flex items-center justify-center rounded-[12px] border-2 border-dashed p-4"
          style="background-color: var(--ord-primary-tint); border-color: var(--ord-primary);"
        >
          <div
            class="flex items-center gap-2 rounded-full border px-4 py-2 text-xs font-semibold"
            style="background-color: var(--ord-card); border-color: var(--ord-primary); color: var(--ord-primary); box-shadow: var(--ord-shadow-pop);"
          >
            <Upload class="h-4 w-4" />
            <span>
              Lepaskan untuk Upload {dragState ? dragState.label : "file"} ke {remotePath}
            </span>
          </div>
        </div>
      {/if}

      <!-- Remote Pane Header -->
      <div
        class="flex items-center justify-between gap-2 border-b px-3.5 py-2.5"
        style="border-color: var(--ord-outline-variant);"
      >
        <div class="flex min-w-0 items-center gap-2">
          <Server class="h-4 w-4 shrink-0" style="color: var(--ord-primary);" />
          <span class="truncate text-xs font-semibold" style="color: var(--ord-on-surface);">
            Server Remote
          </span>
          <span
            class="ord-mono rounded-full px-2 py-0.5 text-[10.5px]"
            style="background-color: var(--ord-container-low); color: var(--ord-on-surface-variant);"
          >
            {visibleRemoteEntries.length}
          </span>
        </div>

        <div class="flex shrink-0 items-center gap-1">
          <button
            type="button"
            disabled={!sftpSessionId}
            class="inline-flex h-7 w-7 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-on-surface)] disabled:opacity-40"
            style="color: var(--ord-on-surface-variant);"
            title="Buat file teks baru di Server"
            onclick={() => openNameDialog("mkfile", "remote", remotePath)}
          >
            <FilePlus2 class="h-3.5 w-3.5" />
          </button>

          <button
            type="button"
            disabled={!sftpSessionId}
            class="inline-flex h-7 w-7 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-on-surface)] disabled:opacity-40"
            style="color: var(--ord-on-surface-variant);"
            title="Buat folder baru di Server"
            onclick={() => openNameDialog("mkdir", "remote", remotePath)}
          >
            <FolderPlus class="h-3.5 w-3.5" />
          </button>

          <button
            type="button"
            disabled={remoteSelected.size === 0 || !sftpSessionId}
            class="inline-flex h-7 w-7 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-error-bg)] hover:text-[var(--ord-on-error-container)] disabled:opacity-40"
            style="color: var(--ord-on-surface-variant);"
            title="Hapus item terpilih di Server"
            onclick={() => openDeleteConfirmation("remote", [...remoteSelected])}
          >
            <Trash2 class="h-3.5 w-3.5" />
          </button>

          <button
            type="button"
            disabled={remoteSelected.size === 0 || !sftpSessionId || !localPath}
            class="ord-btn-primary ml-0.5 inline-flex items-center gap-1.5 px-3 py-1 text-[11px] disabled:opacity-40"
            title="Download file/folder terpilih ke folder Lokal aktif"
            onclick={() => startDownload([...remoteSelected])}
          >
            <Download class="h-3 w-3" />
            <span>← Download{remoteSelected.size > 0 ? ` (${remoteSelected.size})` : ""}</span>
          </button>
        </div>
      </div>

      <!-- Remote Navigation & Filter Bar -->
      <div
        class="flex flex-wrap items-center gap-1.5 border-b px-3 py-2"
        style="background-color: var(--ord-surface); border-color: var(--ord-outline-variant);"
      >
        <button
          type="button"
          disabled={!sftpSessionId || !remotePath || remotePath === "/"}
          class="inline-flex h-7 w-7 shrink-0 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)] disabled:opacity-40"
          style="color: var(--ord-on-surface-variant);"
          title="Naik satu folder (..)"
          onclick={() => loadRemoteDir(parentPosixPath(remotePath))}
        >
          <ArrowUp class="h-3.5 w-3.5" />
        </button>

        <button
          type="button"
          disabled={!sftpSessionId}
          class="inline-flex h-7 w-7 shrink-0 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)] disabled:opacity-40"
          style="color: var(--ord-on-surface-variant);"
          title="Ke folder Home server"
          onclick={() => loadRemoteDir(remoteHome)}
        >
          <Home class="h-3.5 w-3.5" />
        </button>

        <button
          type="button"
          disabled={!sftpSessionId}
          class="inline-flex h-7 w-7 shrink-0 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)] disabled:opacity-40"
          style="color: var(--ord-on-surface-variant);"
          title="Refresh direktori remote"
          onclick={() => loadRemoteDir(remotePath || remoteHome)}
        >
          <RotateCw class={`h-3.5 w-3.5 ${remoteLoading ? "animate-spin" : ""}`} />
        </button>

        {#if remoteEditingPath}
          <input
            bind:this={remotePathInputEl}
            type="text"
            bind:value={remotePathInput}
            class="ord-input ord-mono min-w-0 flex-1 px-2.5 py-1 text-xs"
            onblur={() => (remoteEditingPath = false)}
            onkeydown={(e) => {
              if (e.key === "Enter") {
                e.preventDefault();
                submitPathEdit("remote");
              } else if (e.key === "Escape") {
                e.preventDefault();
                remoteEditingPath = false;
              }
            }}
          />
        {:else}
          <!-- svelte-ignore a11y_click_events_have_key_events -->
          <!-- svelte-ignore a11y_no_static_element_interactions -->
          <div
            class="ord-mono flex min-w-0 flex-1 cursor-text items-center gap-0.5 overflow-x-auto rounded-[8px] border px-2 py-1 text-[11.5px]"
            style="background-color: var(--ord-card); border-color: var(--ord-outline-variant); color: var(--ord-on-surface);"
            title="Klik segmen untuk pindah folder, atau klik area kosong untuk ketik path remote"
            onclick={(e) => {
              if (sftpSessionId && e.target === e.currentTarget) {
                beginEditPath("remote");
              }
            }}
          >
            {#each remoteBreadcrumbs as crumb, i (crumb.fullPath)}
              {#if i > 0 && crumb.label !== "/"}
                <span class="px-0.5 opacity-45">/</span>
              {/if}
              <button
                type="button"
                disabled={!sftpSessionId}
                class="shrink-0 rounded px-1 py-0.2 hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-primary)] disabled:opacity-50"
                onclick={(e) => {
                  e.stopPropagation();
                  loadRemoteDir(crumb.fullPath);
                }}
              >
                {crumb.label}
              </button>
            {/each}
            <button
              type="button"
              aria-label="Ketik path remote"
              disabled={!sftpSessionId}
              class="min-w-4 flex-1 self-stretch text-left"
              onclick={() => beginEditPath("remote")}
            ></button>
          </div>
        {/if}

        <div class="relative flex w-32 shrink-0 items-center">
          <Search
            class="pointer-events-none absolute left-2 h-3 w-3"
            style="color: var(--ord-on-surface-variant);"
          />
          <input
            type="search"
            bind:value={remoteFilter}
            placeholder="Filter..."
            class="ord-input w-full py-1 pr-2 pl-6 text-xs"
          />
        </div>
      </div>

      {@render paneTable(
        "remote",
        remotePath,
        visibleRemoteEntries,
        remoteSelected,
        remoteLoading,
        remoteError,
        remoteSortKey,
        remoteSortAsc,
      )}
    </section>
  </div>

  <!-- Bottom Transfer Progress Queue Drawer (Phase 2) -->
  {#if transfers.length > 0 && transferDrawerOpen}
    <section
      aria-label="Antrean transfer SFTP"
      class="flex max-h-44 shrink-0 flex-col overflow-hidden rounded-[12px] border"
      style="background-color: var(--ord-card); border-color: var(--ord-outline-variant);"
    >
      <div
        class="flex items-center justify-between border-b px-3.5 py-2 text-xs"
        style="background-color: var(--ord-container-low); border-color: var(--ord-outline-variant);"
      >
        <span class="font-semibold" style="color: var(--ord-on-surface);">
          Antrean Transfer ({transfers.length})
        </span>

        <div class="flex items-center gap-2">
          {#if transfers.some((t) => t.status !== "running")}
            <button
              type="button"
              class="rounded-full px-2.5 py-0.5 text-[11px] font-medium hover:bg-[var(--ord-card)]"
              style="color: var(--ord-on-surface-variant);"
              onclick={clearFinishedTransfers}
            >
              Bersihkan Selesai
            </button>
          {/if}

          <button
            type="button"
            aria-label="Sembunyikan antrean transfer"
            class="rounded-[6px] p-0.5 hover:bg-[var(--ord-card)]"
            style="color: var(--ord-on-surface-variant);"
            onclick={() => (transferDrawerOpen = false)}
          >
            <X class="h-3.5 w-3.5" />
          </button>
        </div>
      </div>

      <div class="divide-y overflow-y-auto" style="border-color: var(--ord-outline-variant);">
        {#each transfers as xfer (xfer.id)}
          {@const pct =
            xfer.bytesTotal > 0
              ? Math.min(100, Math.round((xfer.bytesDone / xfer.bytesTotal) * 100))
              : xfer.status === "completed"
                ? 100
                : 0}
          <div class="flex items-center justify-between gap-3 px-3.5 py-2 text-xs">
            <div class="flex min-w-0 flex-1 flex-col gap-1">
              <div class="flex items-center justify-between gap-2">
                <div class="flex min-w-0 items-center gap-2">
                  {#if xfer.direction === "upload"}
                    <Upload class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-primary);" />
                  {:else}
                    <Download class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-primary);" />
                  {/if}
                  <span class="truncate font-medium" style="color: var(--ord-on-surface);">
                    {xfer.label}
                  </span>
                  {#if xfer.status === "running" && xfer.currentFile}
                    <span class="ord-mono hidden truncate text-[11px] sm:inline" style="color: var(--ord-on-surface-variant);">
                      ({xfer.currentFile})
                    </span>
                  {/if}
                </div>

                <span class="ord-mono shrink-0 text-[11px]" style="color: var(--ord-on-surface-variant);">
                  {#if xfer.status === "completed"}
                    Selesai · {formatBytes(xfer.bytesTotal)} ({xfer.filesTotal} file)
                  {:else if xfer.status === "cancelled"}
                    Dibatalkan
                  {:else if xfer.status === "failed"}
                    Gagal
                  {:else}
                    {formatBytes(xfer.bytesDone)} / {formatBytes(xfer.bytesTotal)} · {pct}%
                  {/if}
                </span>
              </div>

              {#if xfer.error}
                <span class="truncate text-[11px]" style="color: var(--ord-error);">
                  {xfer.error}
                </span>
              {:else}
                <div
                  class="h-1.5 w-full overflow-hidden rounded-full"
                  style="background-color: var(--ord-container-high);"
                >
                  <div
                    class="h-full rounded-full transition-all duration-100"
                    style:width={`${pct}%`}
                    style:background-color={xfer.status === "completed"
                      ? "var(--ord-success)"
                      : xfer.status === "failed" || xfer.status === "cancelled"
                        ? "var(--ord-error)"
                        : "var(--ord-primary)"}
                  ></div>
                </div>
              {/if}
            </div>

            <div class="flex shrink-0 items-center">
              {#if xfer.status === "running"}
                <button
                  type="button"
                  class="ord-btn-secondary px-2.5 py-1 text-[11px]"
                  onclick={() => cancelTransfer(xfer.id)}
                >
                  Batal
                </button>
              {:else if xfer.status === "completed"}
                <CheckCircle2 class="h-4 w-4" style="color: var(--ord-success);" />
              {:else}
                <AlertCircle class="h-4 w-4" style="color: var(--ord-error);" />
              {/if}
            </div>
          </div>
        {/each}
      </div>
    </section>
  {/if}
</div>

<!-- Floating Drag Ghost Pill during Pointer Drag-and-Drop -->
{#if dragState}
  <div
    class="pointer-events-none fixed z-[150] flex items-center gap-2 rounded-full border px-3.5 py-1.5 text-xs font-semibold"
    style={`left: ${dragState.x + 14}px; top: ${dragState.y + 14}px; background-color: var(--ord-card); border-color: var(--ord-primary); color: var(--ord-primary); box-shadow: var(--ord-shadow-pop);`}
  >
    {#if dragState.source === "local"}
      <Upload class="h-3.5 w-3.5" />
      <span>Upload: {dragState.label} →</span>
    {:else}
      <Download class="h-3.5 w-3.5" />
      <span>← Download: {dragState.label}</span>
    {/if}
  </div>
{/if}

<!-- Row Context Menu -->
{#if contextMenu}
  {@const ctx = contextMenu}
  {@const selPaths =
    ctx.side === "local" ? [...localSelected] : [...remoteSelected]}
  {@const parentDir = ctx.side === "local" ? localPath : remotePath}
  <div
    bind:this={contextMenuEl}
    role="menu"
    tabindex="-1"
    class="fixed z-[140] w-56 overflow-hidden rounded-[12px] border p-1.5 text-xs outline-none"
    style={`left: ${ctx.x}px; top: ${ctx.y}px; background-color: var(--ord-card); border-color: var(--ord-outline-variant); box-shadow: var(--ord-shadow-pop); color: var(--ord-on-surface);`}
  >
    {#if isNavigableDir(ctx.entry)}
      <button
        type="button"
        class="flex w-full items-center gap-2.5 rounded-[8px] px-2.5 py-1.5 text-left transition-colors hover:bg-[var(--ord-container-low)]"
        onclick={() => {
          const target = ctx.entry.path;
          const side = ctx.side;
          closeContextMenu();
          if (side === "local") loadLocalDir(target);
          else loadRemoteDir(target);
        }}
      >
        <Folder class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-primary);" />
        <span>Buka Folder</span>
      </button>
    {:else}
      <button
        type="button"
        class="flex w-full items-center gap-2.5 rounded-[8px] px-2.5 py-1.5 text-left transition-colors hover:bg-[var(--ord-container-low)]"
        onclick={() => {
          const { side, entry } = ctx;
          closeContextMenu();
          openQuickEditor(side, entry.path, entry.name);
        }}
      >
        <FileCode2 class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-primary);" />
        <span>Edit / Lihat Teks</span>
      </button>
    {/if}

    {#if ctx.side === "local"}
      <button
        type="button"
        disabled={!sftpSessionId}
        class="flex w-full items-center gap-2.5 rounded-[8px] px-2.5 py-1.5 text-left transition-colors hover:bg-[var(--ord-container-low)] disabled:opacity-40"
        onclick={() => {
          const targets = selPaths.length > 0 ? selPaths : [ctx.entry.path];
          closeContextMenu();
          startUpload(targets);
        }}
      >
        <Upload class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-primary);" />
        <span>Upload ke Remote ({selPaths.length || 1})</span>
      </button>
    {:else}
      <button
        type="button"
        disabled={!sftpSessionId || !localPath}
        class="flex w-full items-center gap-2.5 rounded-[8px] px-2.5 py-1.5 text-left transition-colors hover:bg-[var(--ord-container-low)] disabled:opacity-40"
        onclick={() => {
          const targets = selPaths.length > 0 ? selPaths : [ctx.entry.path];
          closeContextMenu();
          startDownload(targets);
        }}
      >
        <Download class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-primary);" />
        <span>Download ke Lokal ({selPaths.length || 1})</span>
      </button>
    {/if}

    <div
      class="my-1 h-px w-full"
      style="background-color: var(--ord-outline-variant);"
    ></div>

    <button
      type="button"
      class="flex w-full items-center gap-2.5 rounded-[8px] px-2.5 py-1.5 text-left transition-colors hover:bg-[var(--ord-container-low)]"
      onclick={() => {
        const side = ctx.side;
        closeContextMenu();
        openNameDialog("mkfile", side, parentDir);
      }}
    >
      <FilePlus2 class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-on-surface-variant);" />
      <span>File Teks Baru...</span>
    </button>

    <button
      type="button"
      class="flex w-full items-center gap-2.5 rounded-[8px] px-2.5 py-1.5 text-left transition-colors hover:bg-[var(--ord-container-low)]"
      onclick={() => {
        const side = ctx.side;
        closeContextMenu();
        openNameDialog("mkdir", side, parentDir);
      }}
    >
      <FolderPlus class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-on-surface-variant);" />
      <span>Folder Baru...</span>
    </button>

    <button
      type="button"
      class="flex w-full items-center gap-2.5 rounded-[8px] px-2.5 py-1.5 text-left transition-colors hover:bg-[var(--ord-container-low)]"
      onclick={() => {
        const { side, entry } = ctx;
        closeContextMenu();
        openNameDialog("rename", side, entry.path, entry.name);
      }}
    >
      <Pencil class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-on-surface-variant);" />
      <span>Ganti Nama</span>
    </button>

    <button
      type="button"
      class="flex w-full items-center gap-2.5 rounded-[8px] px-2.5 py-1.5 text-left transition-colors hover:bg-[var(--ord-container-low)]"
      onclick={() => {
        const { side, entry } = ctx;
        closeContextMenu();
        chmodTarget = { side, entry };
      }}
    >
      <Shield class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-on-surface-variant);" />
      <span>Ubah Permission (Chmod)</span>
    </button>

    <div
      class="my-1 h-px w-full"
      style="background-color: var(--ord-outline-variant);"
    ></div>

    <button
      type="button"
      class="flex w-full items-center gap-2.5 rounded-[8px] px-2.5 py-1.5 text-left transition-colors hover:bg-[var(--ord-container-low)]"
      onclick={() => {
        const p = ctx.entry.path;
        closeContextMenu();
        copyText(p, "Path lengkap disalin");
      }}
    >
      <Copy class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-on-surface-variant);" />
      <span>Salin Path Lengkap</span>
    </button>

    <button
      type="button"
      class="flex w-full items-center gap-2.5 rounded-[8px] px-2.5 py-1.5 text-left transition-colors hover:bg-[var(--ord-container-low)]"
      onclick={() => {
        const n = ctx.entry.name;
        closeContextMenu();
        copyText(n, "Nama file disalin");
      }}
    >
      <FileText class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-on-surface-variant);" />
      <span>Salin Nama</span>
    </button>

    <div
      class="my-1 h-px w-full"
      style="background-color: var(--ord-outline-variant);"
    ></div>

    <button
      type="button"
      class="flex w-full items-center gap-2.5 rounded-[8px] px-2.5 py-1.5 text-left transition-colors hover:bg-[var(--ord-error-bg)] hover:text-[var(--ord-on-error-container)]"
      onclick={() => {
        const side = ctx.side;
        const targets = selPaths.length > 0 ? selPaths : [ctx.entry.path];
        closeContextMenu();
        openDeleteConfirmation(side, targets);
      }}
    >
      <Trash2 class="h-3.5 w-3.5 shrink-0" />
      <span>Hapus ({selPaths.length || 1})</span>
    </button>
  </div>
{/if}

<!-- Stitch Create Folder / Create File / Rename Dialog -->
{#if nameDialog}
  <!-- svelte-ignore a11y_click_events_have_key_events -->
  <!-- svelte-ignore a11y_no_static_element_interactions -->
  <div
    class="fixed inset-0 z-50 flex items-center justify-center p-6"
    style="background-color: var(--ord-scrim);"
    onclick={() => (nameDialog = null)}
  >
    <div
      role="dialog"
      tabindex="-1"
      aria-modal="true"
      aria-labelledby="sftp-name-dialog-title"
      class="flex w-full max-w-md flex-col gap-3.5 rounded-[20px] border p-5 outline-none"
      style="background-color: var(--ord-card); border-color: var(--ord-outline-variant); box-shadow: var(--ord-shadow-pop);"
      onclick={(e) => e.stopPropagation()}
    >
      <div class="flex items-center justify-between gap-2">
        <h2
          id="sftp-name-dialog-title"
          class="ord-display text-[17px] font-semibold"
          style="color: var(--ord-on-surface);"
        >
          {#if nameDialog.kind === "mkdir"}
            Buat Folder Baru
          {:else if nameDialog.kind === "mkfile"}
            Buat File Teks Baru
          {:else}
            Ganti Nama
          {/if}
        </h2>
        <button
          type="button"
          aria-label="Tutup dialog"
          class="rounded-full p-1 hover:bg-[var(--ord-container-low)]"
          style="color: var(--ord-on-surface-variant);"
          onclick={() => (nameDialog = null)}
        >
          <X class="h-4 w-4" />
        </button>
      </div>

      <form onsubmit={submitNameDialog} class="flex flex-col gap-3 text-xs">
        <label class="flex flex-col gap-1">
          <span style="color: var(--ord-on-surface-variant);">
            {nameDialog.side === "local" ? "Komputer Lokal" : "Server Remote"} · {nameDialog.targetPath}
          </span>
          <input
            bind:this={nameDialogInputEl}
            type="text"
            bind:value={nameDialogValue}
            placeholder={nameDialog.kind === "mkdir"
              ? "mis. releases"
              : nameDialog.kind === "mkfile"
                ? "mis. .env atau nginx.conf"
                : "Nama baru..."}
            class="ord-input-pill w-full px-4 py-2 text-[13px]"
            onkeydown={(e) => {
              if (e.key === "Escape") {
                e.preventDefault();
                nameDialog = null;
              }
            }}
          />
        </label>

        {#if nameDialogError}
          <div
            class="rounded-[10px] border px-3 py-2 text-xs"
            style="background-color: var(--ord-error-bg); border-color: var(--ord-error-border); color: var(--ord-on-error-container);"
          >
            {nameDialogError}
          </div>
        {/if}

        <div class="flex justify-end gap-2 pt-1">
          <button
            type="button"
            class="ord-btn-secondary px-4 py-1.5 text-xs"
            onclick={() => (nameDialog = null)}
          >
            Batal
          </button>
          <button
            type="submit"
            disabled={nameDialogBusy}
            class="ord-btn-primary px-4 py-1.5 text-xs disabled:opacity-50"
          >
            {nameDialogBusy
              ? "Memproses..."
              : nameDialog.kind === "mkfile"
                ? "Buat & Buka Editor"
                : "Simpan"}
          </button>
        </div>
      </form>
    </div>
  </div>
{/if}

<!-- Stitch Delete Confirmation Dialog -->
{#if deleteDialog}
  <!-- svelte-ignore a11y_click_events_have_key_events -->
  <!-- svelte-ignore a11y_no_static_element_interactions -->
  <div
    class="fixed inset-0 z-50 flex items-center justify-center p-6"
    style="background-color: var(--ord-scrim);"
    onclick={() => (deleteDialog = null)}
  >
    <div
      role="dialog"
      tabindex="-1"
      aria-modal="true"
      aria-labelledby="sftp-delete-dialog-title"
      class="flex w-full max-w-md flex-col gap-3.5 rounded-[20px] border p-5 text-xs outline-none"
      style="background-color: var(--ord-card); border-color: var(--ord-outline-variant); box-shadow: var(--ord-shadow-pop);"
      onclick={(e) => e.stopPropagation()}
    >
      <div class="flex items-center gap-2">
        <Trash2 class="h-4 w-4 shrink-0" style="color: var(--ord-error);" />
        <h2
          id="sftp-delete-dialog-title"
          class="ord-display text-[17px] font-semibold"
          style="color: var(--ord-on-surface);"
        >
          Konfirmasi Hapus
        </h2>
      </div>

      <p class="leading-5" style="color: var(--ord-on-surface-variant);">
        Hapus permanen <strong style="color: var(--ord-on-surface);">{deleteDialog.label}</strong> dari
        <strong>{deleteDialog.side === "local" ? "Komputer Lokal" : "Server Remote"}</strong>?
        Folder akan dihapus beserta seluruh isinya.
      </p>

      {#if deleteError}
        <div
          class="rounded-[10px] border px-3 py-2 text-xs"
          style="background-color: var(--ord-error-bg); border-color: var(--ord-error-border); color: var(--ord-on-error-container);"
        >
          {deleteError}
        </div>
      {/if}

      <div class="flex justify-end gap-2 pt-1">
        <button
          type="button"
          class="ord-btn-secondary px-4 py-1.5 text-xs"
          onclick={() => (deleteDialog = null)}
        >
          Batal
        </button>
        <button
          type="button"
          disabled={deleteBusy}
          class="rounded-full px-4 py-1.5 text-xs font-semibold text-white disabled:opacity-50"
          style="background-color: #BA1A1A;"
          onclick={confirmDeleteItems}
        >
          {deleteBusy ? "Menghapus..." : "Hapus Permanen"}
        </button>
      </div>
    </div>
  </div>
{/if}

<!-- Chmod Matrix Modal -->
{#if chmodTarget}
  {@const target = chmodTarget}
  <SftpChmodModal
    entry={target.entry}
    sideLabel={target.side === "local" ? "Komputer Lokal" : "Server Remote"}
    onSave={(mode) => applyChmod(target.side, target.entry.path, mode)}
    onClose={() => (chmodTarget = null)}
  />
{/if}

<!-- Quick Text Editor Modal -->
{#if editorTarget}
  {@const ed = editorTarget}
  <SftpEditorModal
    path={ed.path}
    filename={ed.filename}
    sideLabel={ed.side === "local" ? "Komputer Lokal" : "Server Remote"}
    initialContent={ed.content}
    onSave={(nextContent) => saveQuickEditorContent(ed.side, ed.path, nextContent)}
    onClose={() => (editorTarget = null)}
  />
{/if}
