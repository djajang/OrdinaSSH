<script lang="ts">
  import { onDestroy, onMount } from "svelte";
  import { Terminal } from "@xterm/xterm";
  import { FitAddon } from "@xterm/addon-fit";
  import { WebLinksAddon } from "@xterm/addon-web-links";
  import { SearchAddon } from "@xterm/addon-search";
  import { Unicode11Addon } from "@xterm/addon-unicode11";
  import { WebglAddon } from "@xterm/addon-webgl";
  import {
    Columns2,
    Rows2,
    RotateCw,
    Search,
    Copy,
    X,
    ChevronUp,
    ChevronDown,
    ExternalLink,
    FolderSync,
  } from "@lucide/svelte";
  import { api } from "../api/tauri";
  import { getTerminalTheme } from "../themes/terminalThemes";
  import { settingsStore } from "../stores/settings.svelte";
  import { sessionsStore } from "../stores/sessions.svelte";
  import { vaultStore } from "../stores/vault.svelte";
  import type { SplitDirection, TerminalStreamEvent } from "../types";

  interface Props {
    tabId: string;
    paneId: string;
    sessionId: string;
    isActive: boolean;
    showHeader: boolean;
    onRequestSplit: (direction: SplitDirection) => void;
  }

  let {
    tabId,
    paneId,
    sessionId,
    isActive,
    showHeader,
    onRequestSplit,
  }: Props = $props();

  let containerEl: HTMLDivElement | undefined = $state();
  let term: Terminal | null = null;
  let fitAddon: FitAddon | null = null;
  let searchAddon: SearchAddon | null = null;
  let webglAddon: WebglAddon | null = null;
  let resizeObserver: ResizeObserver | null = null;
  let resizeTimer: ReturnType<typeof setTimeout> | null = null;

  let backendSessionId = $state<string | null>(null);
  let searchOpen = $state(false);
  let searchQuery = $state("");
  let searchInputEl: HTMLInputElement | undefined = $state();

  // Optional one-off password prompt when a password host has no saved password or auth failed
  let promptPasswordOpen = $state(false);
  let promptPassword = $state("");
  let savePromptPassword = $state(true);
  let promptPasswordEl: HTMLInputElement | undefined = $state();

  // Multi-line paste confirmation banner to prevent pastejacking
  let pendingPasteText = $state<string | null>(null);
  let lastCustomPasteAt = 0;
  let copiedBadgeVisible = $state(false);
  let copiedBadgeTimer: ReturnType<typeof setTimeout> | null = null;

  // External link click confirmation popover (prevents accidental browser launches)
  let linkPopover = $state<{
    url: string;
    host: string;
    x: number;
    y: number;
  } | null>(null);
  let linkPopoverEl: HTMLDivElement | undefined = $state();

  function closeLinkPopover(refocusTerminal = false) {
    if (!linkPopover) return;
    linkPopover = null;
    window.removeEventListener("mousedown", handleOutsideLinkPopover, true);
    window.removeEventListener("keydown", handleLinkPopoverKeydown, true);
    window.removeEventListener("resize", handleLinkPopoverResize);
    if (refocusTerminal) {
      term?.focus();
    }
  }

  function handleOutsideLinkPopover(e: MouseEvent) {
    if (linkPopoverEl?.contains(e.target as Node)) return;
    closeLinkPopover(false);
  }

  function handleLinkPopoverKeydown(e: KeyboardEvent) {
    if (!linkPopover) return;
    if (e.key === "Escape") {
      e.preventDefault();
      e.stopPropagation();
      closeLinkPopover(true);
    }
  }

  function handleLinkPopoverResize() {
    closeLinkPopover(false);
  }

  function handleLinkActivate(event: MouseEvent, rawUri: string) {
    // Ignore when user dragged across text to make a selection
    if (term?.hasSelection()) return;

    const trimmed = rawUri.trim();
    let parsed: URL;
    try {
      parsed = new URL(trimmed);
    } catch {
      return;
    }
    if (parsed.protocol !== "http:" && parsed.protocol !== "https:") {
      return;
    }

    const popWidth = 328;
    const popHeight = 148;
    const clientX = typeof event?.clientX === "number" ? event.clientX : window.innerWidth / 2;
    const clientY = typeof event?.clientY === "number" ? event.clientY : window.innerHeight / 2;

    const x = Math.max(12, Math.min(clientX - 24, window.innerWidth - popWidth - 12));
    const placeAbove = clientY + 14 + popHeight > window.innerHeight - 12;
    const y = placeAbove
      ? Math.max(12, clientY - popHeight - 10)
      : Math.max(12, clientY + 14);

    closeLinkPopover(false);
    linkPopover = {
      url: parsed.toString(),
      host: parsed.host,
      x,
      y,
    };

    window.addEventListener("mousedown", handleOutsideLinkPopover, true);
    window.addEventListener("keydown", handleLinkPopoverKeydown, true);
    window.addEventListener("resize", handleLinkPopoverResize);
  }

  function confirmOpenLink() {
    if (!linkPopover) return;
    const targetUrl = linkPopover.url;
    closeLinkPopover(true);
    api.openExternalUrl(targetUrl).catch((err) => {
      console.error("Failed opening external URL:", err);
    });
  }

  function copyPopoverLink() {
    if (!linkPopover) return;
    const targetUrl = linkPopover.url;
    closeLinkPopover(true);
    copyTextToClipboard(targetUrl, false);
  }

  // Smart auto-reconnect state (for unexpected SSH disconnects / sleep-resume)
  const RECONNECT_DELAYS_SEC = [2, 4, 8, 15, 30];
  let reconnectAttempt = $state(0);
  let reconnectCountdown = $state<number | null>(null);
  let reconnectInterval: ReturnType<typeof setInterval> | null = null;
  let manualClosing = false;
  let isConnecting = false;
  let connectGeneration = 0;

  function clearAutoReconnect() {
    if (reconnectInterval) {
      clearInterval(reconnectInterval);
      reconnectInterval = null;
    }
    reconnectCountdown = null;
  }

  function scheduleAutoReconnect() {
    if (manualClosing || session?.kind !== "ssh") return;
    if (reconnectAttempt >= RECONNECT_DELAYS_SEC.length) {
      clearAutoReconnect();
      return;
    }
    clearAutoReconnect();
    const delaySec = RECONNECT_DELAYS_SEC[reconnectAttempt];
    reconnectAttempt += 1;
    reconnectCountdown = delaySec;

    reconnectInterval = setInterval(() => {
      if (manualClosing) {
        clearAutoReconnect();
        return;
      }
      if (reconnectCountdown === null) {
        clearAutoReconnect();
        return;
      }
      if (reconnectCountdown <= 1) {
        clearAutoReconnect();
        startConnection(undefined, true, true);
      } else {
        reconnectCountdown -= 1;
      }
    }, 1000);
  }

  function shouldAutoReconnectReason(reason?: string | null): boolean {
    if (!reason) return true;
    const lower = reason.toLowerCase();
    // Do NOT auto-reconnect when user cleanly exited or closed, or on auth/host-key rejection
    if (
      lower.includes("disconnected by user") ||
      lower.includes("code 0") ||
      lower.includes("auth") ||
      lower.includes("password") ||
      lower.includes("ssh-agent") ||
      lower.includes("unknown key") ||
      lower.includes("host key") ||
      lower.includes("vault is locked")
    ) {
      return false;
    }
    return true;
  }

  const session = $derived(sessionsStore.sessions[sessionId]);
  const settings = $derived(settingsStore.terminal);
  const terminalBg = $derived(getTerminalTheme(settings.themeId).background ?? "#ffffff");
  const encoder = new TextEncoder();
  const utf8Decoder = new TextDecoder("utf-8", { fatal: false });

  function flashCopiedBadge() {
    copiedBadgeVisible = true;
    if (copiedBadgeTimer) clearTimeout(copiedBadgeTimer);
    copiedBadgeTimer = setTimeout(() => {
      copiedBadgeVisible = false;
    }, 1400);
  }

  async function copyTextToClipboard(text: string, alsoPrimary = false) {
    if (!text) return;
    try {
      await api.clipboardWrite(text, alsoPrimary);
      flashCopiedBadge();
      return;
    } catch {
      // Fallback to Web Clipboard API if outside native desktop context
    }
    try {
      await navigator.clipboard.writeText(text);
      flashCopiedBadge();
    } catch {
      // Ignore if clipboard unavailable
    }
  }

  async function readTextFromClipboard(): Promise<string> {
    try {
      const text = await api.clipboardRead();
      if (text) return text;
    } catch {
      // Fallback to Web Clipboard API
    }
    try {
      return await navigator.clipboard.readText();
    } catch {
      return "";
    }
  }

  function decodeBase64Utf8(b64: string): string | null {
    try {
      const clean = b64.replace(/\s+/g, "");
      if (!clean || clean.length > 2_800_000) return null;
      const binary = atob(clean);
      const bytes = new Uint8Array(binary.length);
      for (let i = 0; i < binary.length; i++) {
        bytes[i] = binary.charCodeAt(i);
      }
      return utf8Decoder.decode(bytes);
    } catch {
      return null;
    }
  }

  function sanitizeTerminalText(text: string): string {
    // Strip ANSI escape sequences and C0/C1 control characters before printing untrusted text
    return text
      .replace(/\x1b\[[0-?]*[ -/]*[@-~]/g, "")
      .replace(/\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)/g, "")
      .replace(/[\x00-\x1f\x7f-\x9f]/g, " ");
  }

  function dispatchPaste(text: string) {
    if (!text) return;
    if (term?.modes?.bracketedPasteMode) {
      // Strip embedded bracketed-paste end sequence to prevent escaping paste mode
      const safe = text.replace(/\x1b\[201~/g, "");
      sendDataToBackend(`\x1b[200~${safe}\x1b[201~`);
    } else {
      sendDataToBackend(text);
    }
  }

  function handlePasteText(text: string) {
    if (!text) return;
    if (/[\r\n]/.test(text)) {
      pendingPasteText = text;
    } else {
      dispatchPaste(text);
    }
  }

  function confirmPendingPaste() {
    if (pendingPasteText !== null) {
      const toSend = pendingPasteText;
      pendingPasteText = null;
      dispatchPaste(toSend);
      term?.focus();
    }
  }

  function safeFit() {
    if (!fitAddon || !term || !containerEl) return;
    if (containerEl.clientWidth < 40 || containerEl.clientHeight < 40) return;
    try {
      fitAddon.fit();
      if (backendSessionId) {
        api
          .terminalResize(backendSessionId, term.cols, term.rows)
          .catch(() => {});
      }
    } catch {
      // Ignore layout timing glitches
    }
  }

  function sendDataToBackend(text: string) {
    if (!backendSessionId) return;
    api
      .terminalWrite(backendSessionId, encoder.encode(text))
      .catch((err) => console.error("Write failed:", err));
  }

  async function startConnection(
    overridePassword?: string,
    savePassword = true,
    isAutoRetry = false,
  ) {
    if (!term || !session) return;

    clearAutoReconnect();
    if (!isAutoRetry) {
      reconnectAttempt = 0;
    }

    const gen = ++connectGeneration;
    isConnecting = true;

    // Close existing backend session if reconnecting
    if (backendSessionId) {
      const prev = backendSessionId;
      backendSessionId = null;
      await api.terminalClose(prev).catch(() => {});
    }

    promptPasswordOpen = false;
    sessionsStore.updateSession(sessionId, {
      status: "connecting",
      errorMessage: undefined,
      backendSessionId: undefined,
    });

    safeFit();
    const cols = term.cols || 100;
    const rows = term.rows || 30;

    const handleEvent = (ev: TerminalStreamEvent) => {
      if (!term || gen !== connectGeneration) return;
      if (ev.event === "data") {
        term.write(new Uint8Array(ev.data));
      } else if (ev.event === "status") {
        sessionsStore.updateSession(sessionId, {
          status: ev.status,
          errorMessage: ev.status === "error" ? (ev.message ?? undefined) : undefined,
        });
      } else if (ev.event === "closed") {
        backendSessionId = null;
        sessionsStore.updateSession(sessionId, {
          status: "disconnected",
          backendSessionId: undefined,
          errorMessage: ev.reason ?? "Koneksi terputus",
        });
        term.writeln(
          `\r\n\x1b[90m--- ${sanitizeTerminalText(ev.reason ?? "Session closed")} (tekan Enter untuk reconnect) ---\x1b[0m`,
        );
        if (session?.kind === "ssh" && shouldAutoReconnectReason(ev.reason)) {
          scheduleAutoReconnect();
        }
      }
    };

    try {
      if (session.kind === "local") {
        const sid = await api.spawnLocalTerminal(cols, rows, handleEvent);
        if (gen !== connectGeneration) {
          api.terminalClose(sid).catch(() => {});
          return;
        }
        backendSessionId = sid;
        reconnectAttempt = 0;
        sessionsStore.updateSession(sessionId, {
          status: "connected",
          backendSessionId: sid,
          errorMessage: undefined,
        });
      } else if (session.hostId) {
        const host = vaultStore.hosts.find((h) => h.id === session.hostId);
        if (
          host &&
          host.auth_type === "password" &&
          !host.has_password &&
          !overridePassword
        ) {
          sessionsStore.updateSession(sessionId, {
            status: "disconnected",
            errorMessage: "Password diperlukan untuk terhubung",
          });
          promptPasswordOpen = true;
          setTimeout(() => promptPasswordEl?.focus(), 20);
          return;
        }

        term.writeln(
          isAutoRetry
            ? `\r\n\x1b[33mReconnecting to ${sanitizeTerminalText(session.subtitle)} (attempt ${reconnectAttempt}/${RECONNECT_DELAYS_SEC.length})...\x1b[0m`
            : `\r\n\x1b[36mConnecting to ${sanitizeTerminalText(session.subtitle)}...\x1b[0m`,
        );
        const sid = await api.connectSshSession(
          session.hostId,
          cols,
          rows,
          handleEvent,
          overridePassword ?? null,
          savePassword,
        );
        if (gen !== connectGeneration) {
          api.terminalClose(sid).catch(() => {});
          return;
        }
        backendSessionId = sid;
        reconnectAttempt = 0;
        clearAutoReconnect();
        sessionsStore.updateSession(sessionId, {
          status: "connected",
          backendSessionId: sid,
          errorMessage: undefined,
        });
        vaultStore.loadAll().catch(() => {});
      }
    } catch (err) {
      if (gen !== connectGeneration) return;
      const msg = typeof err === "string" ? err : String(err);
      sessionsStore.updateSession(sessionId, {
        status: "error",
        errorMessage: msg,
        backendSessionId: undefined,
      });
      term.writeln(`\r\n\x1b[31mError: ${sanitizeTerminalText(msg)}\x1b[0m`);
      if (
        session.kind === "ssh" &&
        (msg.toLowerCase().includes("auth") ||
          msg.toLowerCase().includes("password") ||
          msg.toLowerCase().includes("ssh-agent"))
      ) {
        promptPasswordOpen = true;
        setTimeout(() => promptPasswordEl?.focus(), 20);
      } else if (session.kind === "ssh" && shouldAutoReconnectReason(msg)) {
        scheduleAutoReconnect();
      }
    } finally {
      if (gen === connectGeneration) {
        isConnecting = false;
      }
    }
  }

  function applyTerminalSettings() {
    if (!term) return;
    term.options.fontFamily = settings.fontFamily;
    term.options.fontSize = settings.fontSize;
    term.options.lineHeight = settings.lineHeight;
    term.options.letterSpacing = settings.letterSpacing;
    term.options.cursorStyle = settings.cursorStyle;
    term.options.cursorBlink = settings.cursorBlink;
    term.options.scrollback = settings.scrollback;
    term.options.theme = getTerminalTheme(settings.themeId);
    safeFit();
  }

  function initWebgl() {
    if (!term || !settings.useWebgl) return;
    try {
      const addon = new WebglAddon();
      addon.onContextLoss(() => {
        addon.dispose();
        webglAddon = null;
      });
      term.loadAddon(addon);
      webglAddon = addon;
    } catch {
      // Gracefully fall back to DOM renderer on WebKitGTK/Wayland if WebGL is unavailable
      webglAddon = null;
    }
  }

  onMount(() => {
    if (!containerEl) return;

    term = new Terminal({
      fontFamily: settings.fontFamily,
      fontSize: settings.fontSize,
      lineHeight: settings.lineHeight,
      letterSpacing: settings.letterSpacing,
      cursorStyle: settings.cursorStyle,
      cursorBlink: settings.cursorBlink,
      scrollback: settings.scrollback,
      theme: getTerminalTheme(settings.themeId),
      allowProposedApi: true,
      macOptionIsMeta: true,
      drawBoldTextInBrightColors: true,
      linkHandler: {
        activate: (event, uri) => handleLinkActivate(event, uri),
      },
    });

    fitAddon = new FitAddon();
    searchAddon = new SearchAddon();
    term.loadAddon(fitAddon);
    term.loadAddon(searchAddon);
    term.loadAddon(
      new WebLinksAddon((event, uri) => {
        handleLinkActivate(event, uri);
      }),
    );
    term.loadAddon(new Unicode11Addon());
    term.unicode.activeVersion = "11";

    term.open(containerEl);
    initWebgl();
    safeFit();

    // OSC 52 Clipboard Write handler (used by TUI apps over SSH like opencode, tmux, neovim, helix)
    // Security: ONLY write is supported; read queries ("?") are always ignored so remote servers cannot read local clipboard.
    term.parser.registerOscHandler(52, (data: string) => {
      const sep = data.indexOf(";");
      if (sep === -1) return true;
      const selection = data.slice(0, sep);
      const payload = data.slice(sep + 1);
      if (!payload || payload === "?") {
        return true;
      }
      const decoded = decodeBase64Utf8(payload);
      if (decoded !== null) {
        copyTextToClipboard(decoded, selection.includes("p"));
      }
      return true;
    });

    term.onData((data) => {
      if (
        !backendSessionId &&
        !isConnecting &&
        !promptPasswordOpen &&
        (session?.status === "disconnected" || session?.status === "error") &&
        (data === "\r" || data === "\n")
      ) {
        startConnection();
        return;
      }
      sendDataToBackend(data);
    });

    term.onSelectionChange(() => {
      if (settingsStore.terminal.copyOnSelect && term?.hasSelection()) {
        const text = term.getSelection();
        if (text) copyTextToClipboard(text, true);
      }
    });

    term.attachCustomKeyEventHandler((ev) => {
      if (ev.type !== "keydown") return true;

      // Ctrl+Shift+C or Cmd+C (macOS, when selection exists) => Copy
      if (
        (ev.ctrlKey && ev.shiftKey && ev.code === "KeyC") ||
        (ev.metaKey && !ev.ctrlKey && !ev.shiftKey && ev.code === "KeyC" && term?.hasSelection())
      ) {
        ev.preventDefault();
        const sel = term?.getSelection();
        if (sel) {
          copyTextToClipboard(sel, false);
        }
        return false;
      }

      // Ctrl+Shift+V or Cmd+V (macOS) => Paste (with bracketed paste & multi-line confirmation)
      if (
        (ev.ctrlKey && ev.shiftKey && ev.code === "KeyV") ||
        (ev.metaKey && !ev.ctrlKey && !ev.shiftKey && ev.code === "KeyV")
      ) {
        ev.preventDefault();
        ev.stopPropagation();
        lastCustomPasteAt = Date.now();
        readTextFromClipboard().then((text) => {
          if (text) handlePasteText(text);
        });
        return false;
      }

      // Ctrl+Shift+F or Cmd+F (macOS) => Terminal search
      if (
        (ev.ctrlKey && ev.shiftKey && ev.code === "KeyF") ||
        (ev.metaKey && !ev.ctrlKey && !ev.shiftKey && ev.code === "KeyF")
      ) {
        ev.preventDefault();
        searchOpen = !searchOpen;
        if (searchOpen) {
          setTimeout(() => searchInputEl?.focus(), 20);
        }
        return false;
      }

      // Allow app-level shortcuts to bubble up
      if (
        ((ev.ctrlKey || ev.metaKey) && !ev.shiftKey && ev.code === "KeyK") ||
        (ev.ctrlKey && ev.shiftKey && ev.code === "KeyB") ||
        (ev.ctrlKey && ev.shiftKey && ev.code === "KeyS") ||
        (ev.ctrlKey && ev.shiftKey && ev.code === "KeyD") ||
        (ev.ctrlKey && ev.shiftKey && ev.code === "KeyE")
      ) {
        return false;
      }

      return true;
    });

    resizeObserver = new ResizeObserver(() => {
      if (resizeTimer) clearTimeout(resizeTimer);
      resizeTimer = setTimeout(() => safeFit(), 40);
    });
    resizeObserver.observe(containerEl);

    sessionsStore.registerController(sessionId, {
      sendText: (text: string) => sendDataToBackend(text),
      focus: () => term?.focus(),
      reconnect: () => startConnection(),
      clear: () => term?.clear(),
      fit: () => safeFit(),
    });

    const handleNetworkOnline = () => {
      if (
        !manualClosing &&
        session?.kind === "ssh" &&
        !backendSessionId &&
        !isConnecting &&
        !promptPasswordOpen &&
        (session.status === "disconnected" || session.status === "error") &&
        shouldAutoReconnectReason(session.errorMessage)
      ) {
        startConnection();
      }
    };
    const handleDomPaste = (e: ClipboardEvent) => {
      // Intercept native DOM paste on xterm's hidden textarea so WebKitGTK never double-pastes
      e.preventDefault();
      e.stopImmediatePropagation();
      if (Date.now() - lastCustomPasteAt < 250) {
        return;
      }
      const text = e.clipboardData?.getData("text/plain") ?? "";
      if (text) {
        handlePasteText(text);
      }
    };
    containerEl.addEventListener("paste", handleDomPaste, true);

    window.addEventListener("online", handleNetworkOnline);

    startConnection();
    term.focus();

    return () => {
      containerEl?.removeEventListener("paste", handleDomPaste, true);
      window.removeEventListener("online", handleNetworkOnline);
    };
  });

  // React to live settings updates
  $effect(() => {
    void settings.fontFamily;
    void settings.fontSize;
    void settings.lineHeight;
    void settings.letterSpacing;
    void settings.cursorStyle;
    void settings.cursorBlink;
    void settings.themeId;
    void settings.scrollback;
    applyTerminalSettings();
  });

  onDestroy(() => {
    manualClosing = true;
    closeLinkPopover(false);
    clearAutoReconnect();
    if (resizeTimer) clearTimeout(resizeTimer);
    if (copiedBadgeTimer) clearTimeout(copiedBadgeTimer);
    resizeObserver?.disconnect();
    if (backendSessionId) {
      const sid = backendSessionId;
      backendSessionId = null;
      api.terminalClose(sid).catch(() => {});
    }
    sessionsStore.unregisterController(sessionId);
    webglAddon?.dispose();
    term?.dispose();
  });

  function handleContextMenu(e: MouseEvent) {
    if (settingsStore.terminal.rightClickPaste) {
      e.preventDefault();
      e.stopPropagation();
      lastCustomPasteAt = Date.now();
      readTextFromClipboard().then((text) => {
        if (text) handlePasteText(text);
      });
    }
  }

  function submitPasswordRetry(e: SubmitEvent) {
    e.preventDefault();
    const pw = promptPassword;
    promptPassword = "";
    startConnection(pw, savePromptPassword);
  }

  function runSearch(direction: "next" | "prev") {
    if (!searchAddon || !searchQuery) return;
    if (direction === "next") searchAddon.findNext(searchQuery);
    else searchAddon.findPrevious(searchQuery);
  }
</script>

<!-- svelte-ignore a11y_click_events_have_key_events -->
<!-- svelte-ignore a11y_no_static_element_interactions -->
<div
  class="relative flex h-full w-full flex-col gap-2 overflow-hidden"
  style="background-color: var(--ord-surface);"
  onmousedown={() => sessionsStore.setActivePane(tabId, paneId)}
>
  <!-- Stitch Session Info & Terminal Toolbar Strip Card -->
  <section
    aria-label="Info sesi aktif"
    class="flex shrink-0 items-center justify-between gap-3 rounded-[12px] border px-4 py-2"
    style={`background-color: var(--ord-card); border-color: ${
      showHeader && isActive ? "var(--ord-primary)" : "var(--ord-outline-variant)"
    };`}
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
      {:else if session?.status === "connecting"}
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

      <h1
        class="ord-display shrink-0 text-[14px] font-semibold leading-5"
        style="color: var(--ord-on-surface);"
      >
        {session?.title}
      </h1>

      <span
        class="ord-mono hidden truncate text-xs sm:inline"
        style="color: var(--ord-on-surface-variant);"
      >
        {session?.subtitle}
      </span>
    </div>

    <div class="flex shrink-0 items-center gap-1">
      {#if copiedBadgeVisible}
        <span
          class="mr-1 rounded-full px-2 py-0.5 text-[11px] font-medium"
          style="background-color: var(--ord-success-container); color: var(--ord-on-success-container);"
        >
          Disalin
        </span>
      {/if}

      {#if session?.kind === "ssh" && session.hostId}
        <button
          type="button"
          class="inline-flex items-center gap-1.5 rounded-[8px] border px-2.5 py-1 text-xs font-medium transition-colors hover:bg-[var(--ord-secondary-container-soft)] hover:text-[var(--ord-primary)]"
          style="background-color: var(--ord-container-low); border-color: var(--ord-outline-variant); color: var(--ord-on-surface-variant);"
          title="Buka SFTP File Manager untuk server ini"
          aria-label="Buka SFTP"
          onclick={() => {
            const host = vaultStore.hosts.find((h) => h.id === session.hostId);
            if (host) sessionsStore.openSftpTab(host);
          }}
        >
          <FolderSync class="h-3.5 w-3.5" style="color: var(--ord-primary);" />
          <span class="hidden md:inline">SFTP</span>
        </button>
      {/if}

      <button
        type="button"
        class="inline-flex h-8 w-8 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-on-surface)]"
        style="color: var(--ord-on-surface-variant);"
        title="Sambungkan ulang"
        aria-label="Sambungkan ulang"
        onclick={() => startConnection()}
      >
        <RotateCw
          class={`h-3.5 w-3.5 ${session?.status === "connecting" ? "animate-spin" : ""}`}
        />
      </button>

      <button
        type="button"
        class="inline-flex h-8 w-8 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-on-surface)]"
        style={searchOpen
          ? "background-color: var(--ord-secondary-container); color: var(--ord-on-secondary-container);"
          : "color: var(--ord-on-surface-variant);"}
        title="Cari di terminal (Ctrl+Shift+F)"
        aria-label="Cari di terminal"
        onclick={() => {
          searchOpen = !searchOpen;
          if (searchOpen) setTimeout(() => searchInputEl?.focus(), 20);
        }}
      >
        <Search class="h-3.5 w-3.5" />
      </button>

      <button
        type="button"
        class="inline-flex h-8 w-8 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-on-surface)]"
        style="color: var(--ord-on-surface-variant);"
        title="Duplikat koneksi ke tab baru"
        aria-label="Duplikat koneksi"
        onclick={() => sessionsStore.duplicateTab(tabId, vaultStore.hosts)}
      >
        <Copy class="h-3.5 w-3.5" />
      </button>

      <button
        type="button"
        class="inline-flex h-8 w-8 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-on-surface)]"
        style="color: var(--ord-on-surface-variant);"
        title="Split Kanan (Ctrl+Shift+D)"
        aria-label="Split terminal kanan"
        onclick={() => onRequestSplit("horizontal")}
      >
        <Columns2 class="h-3.5 w-3.5" />
      </button>

      <button
        type="button"
        class="inline-flex h-8 w-8 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-container-low)] hover:text-[var(--ord-on-surface)]"
        style="color: var(--ord-on-surface-variant);"
        title="Split Bawah (Ctrl+Shift+E)"
        aria-label="Split terminal bawah"
        onclick={() => onRequestSplit("vertical")}
      >
        <Rows2 class="h-3.5 w-3.5" />
      </button>

      {#if showHeader}
        <button
          type="button"
          class="inline-flex h-8 w-8 items-center justify-center rounded-[8px] transition-colors hover:bg-[var(--ord-error-bg)] hover:text-[var(--ord-on-error-container)]"
          style="color: var(--ord-on-surface-variant);"
          title="Tutup pane"
          aria-label="Tutup pane"
          onclick={() => sessionsStore.closePane(tabId, paneId)}
        >
          <X class="h-3.5 w-3.5" />
        </button>
      {/if}
    </div>
  </section>

  <!-- Stitch Framed Terminal Viewport Card -->
  <div
    class="relative flex min-h-0 flex-1 flex-col overflow-hidden rounded-[12px] border"
    style:border-color={showHeader && isActive
      ? "var(--ord-primary)"
      : "var(--ord-outline-variant)"}
    style:background-color={terminalBg}
  >
    <!-- Inline Search Bar -->
    {#if searchOpen}
      <div
        class="absolute right-3 top-3 z-20 flex items-center gap-1 rounded-[12px] border px-2.5 py-1.5"
        style="background-color: var(--ord-card); border-color: var(--ord-outline-variant); box-shadow: var(--ord-shadow-pop);"
      >
        <input
          bind:this={searchInputEl}
          bind:value={searchQuery}
          placeholder="Cari di terminal..."
          class="w-44 bg-transparent text-xs outline-none placeholder:text-[var(--ord-outline)]"
          style="color: var(--ord-on-surface);"
          onkeydown={(e) => {
            if (e.key === "Enter") runSearch(e.shiftKey ? "prev" : "next");
            if (e.key === "Escape") {
              searchOpen = false;
              term?.focus();
            }
          }}
        />
        <button
          type="button"
          class="rounded-[6px] p-0.5 hover:bg-[var(--ord-container-low)]"
          style="color: var(--ord-on-surface-variant);"
          onclick={() => runSearch("prev")}
        >
          <ChevronUp class="h-3.5 w-3.5" />
        </button>
        <button
          type="button"
          class="rounded-[6px] p-0.5 hover:bg-[var(--ord-container-low)]"
          style="color: var(--ord-on-surface-variant);"
          onclick={() => runSearch("next")}
        >
          <ChevronDown class="h-3.5 w-3.5" />
        </button>
        <button
          type="button"
          class="rounded-[6px] p-0.5 hover:bg-[var(--ord-container-low)]"
          style="color: var(--ord-on-surface-variant);"
          onclick={() => {
            searchOpen = false;
            term?.focus();
          }}
        >
          <X class="h-3.5 w-3.5" />
        </button>
      </div>
    {/if}

    <!-- Disconnected / Auto-Reconnect Banner -->
    {#if !promptPasswordOpen && (session?.status === "disconnected" || session?.status === "error")}
      <div
        class="flex flex-wrap items-center justify-between gap-2 border-b px-4 py-2 text-xs"
        style={session?.status === "error"
          ? "background-color: var(--ord-error-bg); border-color: var(--ord-error-border); color: var(--ord-on-error-container);"
          : "background-color: var(--ord-warning-container); border-color: var(--ord-outline-variant); color: var(--ord-on-warning-container);"}
      >
        <div class="flex min-w-0 items-center gap-2">
          <RotateCw
            class={`h-3.5 w-3.5 shrink-0 ${reconnectCountdown !== null ? "animate-spin" : ""}`}
          />
          <span class="truncate font-medium">
            {#if reconnectCountdown !== null}
              Koneksi terputus — menyambung ulang dalam {reconnectCountdown} dtk (percobaan {reconnectAttempt}/{RECONNECT_DELAYS_SEC.length})...
            {:else}
              {session?.errorMessage ?? "Sesi terputus"} · tekan Enter di terminal untuk reconnect
            {/if}
          </span>
        </div>
        <div class="flex shrink-0 items-center gap-1.5">
          <button
            type="button"
            class="ord-btn-primary px-3 py-1 text-[11px]"
            onclick={() => startConnection()}
          >
            Reconnect Sekarang
          </button>
          {#if reconnectCountdown !== null}
            <button
              type="button"
              class="ord-btn-secondary px-2.5 py-1 text-[11px]"
              onclick={() => clearAutoReconnect()}
            >
              Batal
            </button>
          {/if}
        </div>
      </div>
    {/if}

    <!-- Password prompt banner if needed -->
    {#if promptPasswordOpen}
      <form
        onsubmit={submitPasswordRetry}
        class="flex flex-wrap items-center gap-2.5 border-b px-4 py-2 text-xs"
        style="background-color: var(--ord-warning-container); border-color: var(--ord-outline-variant);"
      >
        <span class="font-medium" style="color: var(--ord-on-warning-container);">Masukkan password SSH:</span>
        <input
          bind:this={promptPasswordEl}
          type="password"
          bind:value={promptPassword}
          placeholder="Password..."
          class="ord-input-pill w-52 px-3 py-1 text-xs"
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
          Simpan password
        </label>
        <button type="submit" class="ord-btn-primary px-3 py-1 text-xs">
          Konek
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

    <!-- Multi-line paste confirmation banner -->
    {#if pendingPasteText !== null}
      <div
        class="flex flex-wrap items-center justify-between gap-2.5 border-b px-4 py-2 text-xs"
        style="background-color: var(--ord-error-bg); border-color: var(--ord-error-border);"
      >
        <div class="min-w-0 flex-1">
          <span class="font-semibold" style="color: var(--ord-on-error-container);">
            Konfirmasi paste multi-baris ({pendingPasteText.split(/\r\n|\r|\n/).length} baris) — teks mengandung Enter yang dapat langsung mengeksekusi perintah:
          </span>
          <code
            class="ord-mono mt-1 block max-h-16 overflow-y-auto whitespace-pre-wrap break-all rounded-[8px] px-2 py-1 text-[11px]"
            style="background-color: var(--ord-card); color: var(--ord-on-surface);"
          >
            {pendingPasteText.slice(0, 300)}{pendingPasteText.length > 300 ? "…" : ""}
          </code>
        </div>
        <div class="flex shrink-0 items-center gap-1.5">
          <button
            type="button"
            class="ord-btn-secondary px-3 py-1 text-xs"
            onclick={() => {
              pendingPasteText = null;
              term?.focus();
            }}
          >
            Batal
          </button>
          <button
            type="button"
            class="rounded-full px-3 py-1 text-xs font-semibold text-white"
            style="background-color: #BA1A1A;"
            onclick={confirmPendingPaste}
          >
            Tetap Paste
          </button>
        </div>
      </div>
    {/if}

    <!-- Seamless Padded Terminal Area -->
    <div
      class="flex min-h-0 flex-1 cursor-text flex-col overflow-hidden px-[18px] py-[14px]"
      style:background-color={terminalBg}
      oncontextmenu={handleContextMenu}
      onclick={(e) => {
        if (e.target === e.currentTarget) {
          term?.focus();
        }
      }}
    >
      <!-- xterm.js Canvas Container -->
      <div
        bind:this={containerEl}
        class="min-h-0 flex-1 overflow-hidden"
        style:background-color={terminalBg}
      ></div>
    </div>
  </div>
</div>

{#if linkPopover}
  <div
    bind:this={linkPopoverEl}
    role="dialog"
    tabindex="-1"
    aria-label="Konfirmasi tautan eksternal"
    class="fixed z-[130] flex w-[328px] flex-col gap-2.5 rounded-[14px] border p-3.5 text-xs outline-none"
    style={`left: ${linkPopover.x}px; top: ${linkPopover.y}px; background-color: var(--ord-card); border-color: var(--ord-outline-variant); box-shadow: var(--ord-shadow-pop); color: var(--ord-on-surface);`}
  >
    <div class="flex items-center justify-between gap-2">
      <div class="flex min-w-0 items-center gap-1.5">
        <ExternalLink class="h-3.5 w-3.5 shrink-0" style="color: var(--ord-primary);" />
        <span class="truncate font-semibold" style="color: var(--ord-on-surface);">
          Buka link di browser?
        </span>
      </div>
      <span
        class="ord-mono max-w-[140px] truncate rounded-full px-2 py-0.5 text-[10.5px] font-medium"
        style="background-color: var(--ord-secondary-container-soft); color: var(--ord-on-secondary-container);"
        title={linkPopover.host}
      >
        {linkPopover.host}
      </span>
    </div>

    <code
      class="ord-mono block max-h-14 overflow-y-auto break-all rounded-[8px] border px-2.5 py-1.5 text-[11px] leading-4"
      style="background-color: var(--ord-container-low); border-color: var(--ord-outline-variant); color: var(--ord-on-surface-variant);"
    >
      {linkPopover.url}
    </code>

    <div class="flex items-center justify-end gap-1.5 pt-0.5">
      <button
        type="button"
        class="rounded-full px-3 py-1.5 text-xs font-medium transition-colors hover:bg-[var(--ord-container-low)]"
        style="color: var(--ord-on-surface-variant);"
        onclick={() => closeLinkPopover(true)}
      >
        Batal
      </button>

      <button
        type="button"
        class="ord-btn-secondary inline-flex items-center gap-1.5 px-3 py-1.5 text-xs"
        onclick={copyPopoverLink}
      >
        <Copy class="h-3 w-3" />
        <span>Salin Link</span>
      </button>

      <button
        type="button"
        class="ord-btn-primary inline-flex items-center gap-1.5 px-3.5 py-1.5 text-xs"
        onclick={confirmOpenLink}
      >
        <ExternalLink class="h-3 w-3" />
        <span>Buka di Browser</span>
      </button>
    </div>
  </div>
{/if}
