import { Channel, invoke } from "@tauri-apps/api/core";
import { listen, type UnlistenFn } from "@tauri-apps/api/event";
import type {
  FsDirListing,
  FsTextContent,
  Group,
  Host,
  HostInput,
  HostKeyPromptEvent,
  ImportedSshHost,
  ImportSummary,
  KnownHost,
  PickedBackupFile,
  SftpConnectResult,
  SftpTransferEvent,
  Snippet,
  SnippetInput,
  SshKey,
  SshKeyInput,
  TerminalStreamEvent,
  VaultStatus,
} from "../types";

export const api = {
  // Vault
  vaultStatus: () => invoke<VaultStatus>("vault_status"),
  vaultInit: (masterPassword: string | null, useKeyring: boolean) =>
    invoke<VaultStatus>("vault_init", { masterPassword, useKeyring }),
  vaultUnlock: (masterPassword: string, rememberInKeyring: boolean) =>
    invoke<VaultStatus>("vault_unlock", { masterPassword, rememberInKeyring }),
  vaultUnlockKeyring: () => invoke<VaultStatus>("vault_unlock_keyring"),
  vaultLock: () => invoke<void>("vault_lock"),

  // Groups
  listGroups: () => invoke<Group[]>("list_groups"),
  saveGroup: (input: {
    id?: string | null;
    name: string;
    parent_id?: string | null;
    color: string;
    sort_order?: number;
  }) => invoke<Group>("save_group", { input }),
  deleteGroup: (id: string) => invoke<void>("delete_group", { id }),

  // Hosts
  listHosts: () => invoke<Host[]>("list_hosts"),
  saveHost: (input: HostInput) => invoke<Host>("save_host", { input }),
  deleteHost: (id: string) => invoke<void>("delete_host", { id }),

  // SSH Keys
  listSshKeys: () => invoke<SshKey[]>("list_ssh_keys"),
  saveSshKey: (input: SshKeyInput) => invoke<SshKey>("save_ssh_key", { input }),
  deleteSshKey: (id: string) => invoke<void>("delete_ssh_key", { id }),
  discoverLocalSshKeys: () => invoke<string[]>("discover_local_ssh_keys"),

  // Known hosts
  listKnownHosts: () => invoke<KnownHost[]>("list_known_hosts"),
  deleteKnownHost: (hostnamePort: string, keyType?: string | null) =>
    invoke<void>("delete_known_host", { hostnamePort, keyType: keyType ?? null }),
  respondHostKey: (requestId: string, accept: boolean) =>
    invoke<void>("respond_host_key", { requestId, accept }),
  onHostKeyPrompt: (cb: (event: HostKeyPromptEvent) => void): Promise<UnlistenFn> =>
    listen<HostKeyPromptEvent>("host-key-prompt", (e) => cb(e.payload)),

  // Import ~/.ssh/config & Export/Import Vault Backup
  parseSshConfig: () => invoke<ImportedSshHost[]>("parse_ssh_config"),
  exportEncryptedBackup: (
    passphrase: string,
    includeCredentials: boolean,
    includeSnippets: boolean,
    includeSettings: boolean,
  ) =>
    invoke<string | null>("export_encrypted_backup", {
      passphrase,
      includeCredentials,
      includeSnippets,
      includeSettings,
    }),
  pickBackupFile: () => invoke<PickedBackupFile | null>("pick_backup_file"),
  importEncryptedBackup: (path: string, passphrase: string) =>
    invoke<ImportSummary>("import_encrypted_backup", { path, passphrase }),
  previewOpensshConfig: () => invoke<string>("preview_openssh_config"),
  exportOpensshConfigFile: () =>
    invoke<string | null>("export_openssh_config_file"),

  // Snippets
  listSnippets: () => invoke<Snippet[]>("list_snippets"),
  saveSnippet: (input: SnippetInput) => invoke<Snippet>("save_snippet", { input }),
  deleteSnippet: (id: string) => invoke<void>("delete_snippet", { id }),

  // Settings & Fonts
  getSetting: (key: string) => invoke<string | null>("get_setting", { key }),
  setSetting: (key: string, valueJson: string) =>
    invoke<void>("set_setting", { key, valueJson }),
  listSystemFonts: () => invoke<string[]>("list_system_fonts"),
  openExternalUrl: (url: string) => invoke<void>("open_external_url", { url }),
  clipboardWrite: (text: string, alsoPrimary = false) =>
    invoke<void>("clipboard_write", { text, alsoPrimary }),
  clipboardRead: () => invoke<string>("clipboard_read"),

  // Terminal sessions
  spawnLocalTerminal: (
    cols: number,
    rows: number,
    onEvent: (ev: TerminalStreamEvent) => void,
    cwd?: string | null,
  ) => {
    const channel = new Channel<TerminalStreamEvent>();
    channel.onmessage = onEvent;
    return invoke<string>("spawn_local_terminal", {
      cols,
      rows,
      cwd: cwd ?? null,
      onEvent: channel,
    });
  },

  connectSshSession: (
    hostId: string,
    cols: number,
    rows: number,
    onEvent: (ev: TerminalStreamEvent) => void,
    overridePassword?: string | null,
    savePassword = true,
  ) => {
    const channel = new Channel<TerminalStreamEvent>();
    channel.onmessage = onEvent;
    return invoke<string>("connect_ssh_session", {
      hostId,
      overridePassword: overridePassword ?? null,
      savePassword,
      cols,
      rows,
      onEvent: channel,
    });
  },

  terminalWrite: (sessionId: string, data: Uint8Array) =>
    invoke<void>("terminal_write", { sessionId, data: Array.from(data) }),

  terminalResize: (sessionId: string, cols: number, rows: number) =>
    invoke<void>("terminal_resize", { sessionId, cols, rows }),

  terminalClose: (sessionId: string) =>
    invoke<void>("terminal_close", { sessionId }),

  // SFTP & Local Filesystem (Phase 1 & Phase 2)
  sftpConnect: (
    hostId: string,
    overridePassword?: string | null,
    savePassword = true,
  ) =>
    invoke<SftpConnectResult>("sftp_connect", {
      hostId,
      overridePassword: overridePassword ?? null,
      savePassword,
    }),

  sftpDisconnect: (sftpSessionId: string) =>
    invoke<void>("sftp_disconnect", { sftpSessionId }),

  sftpListDir: (sftpSessionId: string, path: string) =>
    invoke<FsDirListing>("sftp_list_dir", { sftpSessionId, path }),

  localFsHome: () => invoke<string>("local_fs_home"),

  localFsListDir: (path: string) =>
    invoke<FsDirListing>("local_fs_list_dir", { path }),

  sftpUpload: (
    sftpSessionId: string,
    localPaths: string[],
    remoteDestDir: string,
    onEvent: (ev: SftpTransferEvent) => void,
  ) => {
    const channel = new Channel<SftpTransferEvent>();
    channel.onmessage = onEvent;
    return invoke<string>("sftp_upload", {
      sftpSessionId,
      localPaths,
      remoteDestDir,
      onEvent: channel,
    });
  },

  sftpDownload: (
    sftpSessionId: string,
    remotePaths: string[],
    localDestDir: string,
    onEvent: (ev: SftpTransferEvent) => void,
  ) => {
    const channel = new Channel<SftpTransferEvent>();
    channel.onmessage = onEvent;
    return invoke<string>("sftp_download", {
      sftpSessionId,
      remotePaths,
      localDestDir,
      onEvent: channel,
    });
  },

  sftpCancelTransfer: (transferId: string) =>
    invoke<void>("sftp_cancel_transfer", { transferId }),

  // SFTP & Local Filesystem Management, Chmod & Quick Edit (Phase 3)
  sftpMkdir: (sftpSessionId: string, parentDir: string, folderName: string) =>
    invoke<string>("sftp_mkdir", { sftpSessionId, parentDir, folderName }),

  sftpCreateFile: (sftpSessionId: string, parentDir: string, fileName: string) =>
    invoke<string>("sftp_create_file", { sftpSessionId, parentDir, fileName }),

  sftpRename: (sftpSessionId: string, oldPath: string, newName: string) =>
    invoke<string>("sftp_rename", { sftpSessionId, oldPath, newName }),

  sftpDelete: (sftpSessionId: string, paths: string[]) =>
    invoke<number>("sftp_delete", { sftpSessionId, paths }),

  sftpChmod: (sftpSessionId: string, path: string, mode: number) =>
    invoke<void>("sftp_chmod", { sftpSessionId, path, mode }),

  sftpReadText: (sftpSessionId: string, path: string) =>
    invoke<FsTextContent>("sftp_read_text", { sftpSessionId, path }),

  sftpWriteText: (sftpSessionId: string, path: string, content: string) =>
    invoke<number>("sftp_write_text", { sftpSessionId, path, content }),

  localFsMkdir: (parentDir: string, folderName: string) =>
    invoke<string>("local_fs_mkdir", { parentDir, folderName }),

  localFsCreateFile: (parentDir: string, fileName: string) =>
    invoke<string>("local_fs_create_file", { parentDir, fileName }),

  localFsRename: (oldPath: string, newName: string) =>
    invoke<string>("local_fs_rename", { oldPath, newName }),

  localFsDelete: (paths: string[]) =>
    invoke<number>("local_fs_delete", { paths }),

  localFsChmod: (path: string, mode: number) =>
    invoke<void>("local_fs_chmod", { path, mode }),

  localFsReadText: (path: string) =>
    invoke<FsTextContent>("local_fs_read_text", { path }),

  localFsWriteText: (path: string, content: string) =>
    invoke<number>("local_fs_write_text", { path, content }),
};
