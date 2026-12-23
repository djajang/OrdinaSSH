export type AuthType = "password" | "key" | "agent";

export interface Group {
  id: string;
  name: string;
  parent_id: string | null;
  color: string;
  sort_order: number;
}

export interface Host {
  id: string;
  group_id: string | null;
  label: string;
  hostname: string;
  port: number;
  username: string;
  auth_type: AuthType;
  has_password: boolean;
  key_id: string | null;
  tags: string[];
  color: string;
  keepalive_secs: number;
  startup_command: string;
  last_connected_at: string | null;
  created_at: string;
}

export interface HostInput {
  id?: string | null;
  group_id: string | null;
  label: string;
  hostname: string;
  port: number;
  username: string;
  auth_type: AuthType;
  password?: string | null;
  key_id: string | null;
  tags: string[];
  color: string;
  keepalive_secs: number;
  startup_command: string;
}

export interface SshKey {
  id: string;
  name: string;
  key_type: string;
  public_key: string;
  source_path: string | null;
  has_passphrase: boolean;
  created_at: string;
}

export interface SshKeyInput {
  id?: string | null;
  name: string;
  private_key?: string | null;
  passphrase?: string | null;
  source_path?: string | null;
}

export interface Snippet {
  id: string;
  name: string;
  command: string;
  description: string;
  folder: string;
  tags: string[];
  auto_execute: boolean;
  created_at: string;
}

export interface SnippetInput {
  id?: string | null;
  name: string;
  command: string;
  description: string;
  folder?: string;
  tags: string[];
  auto_execute: boolean;
}

export interface KnownHost {
  hostname_port: string;
  key_type: string;
  fingerprint: string;
  trusted_at: string;
}

export interface ImportedSshHost {
  alias: string;
  hostname: string;
  port: number;
  username: string;
  identity_file: string | null;
}

export interface PickedBackupFile {
  path: string;
  filename: string;
  format: "ordina" | "openssh";
}

export interface ImportSummary {
  groups_added: number;
  keys_added: number;
  hosts_added: number;
  hosts_skipped: number;
  snippets_added: number;
  settings_restored: boolean;
}

export interface TerminalSettings {
  uiTheme: "dark" | "light";
  fontFamily: string;
  fontSize: number;
  lineHeight: number;
  letterSpacing: number;
  cursorStyle: "block" | "underline" | "bar";
  cursorBlink: boolean;
  themeId: string;
  scrollback: number;
  copyOnSelect: boolean;
  rightClickPaste: boolean;
  useWebgl: boolean;
  stitchThemeMigrated?: boolean;
}

export interface VaultStatus {
  initialized: boolean;
  unlocked: boolean;
  uses_keyring: boolean;
  has_master_password: boolean;
}

export type SessionKind = "ssh" | "local" | "sftp";
export type SessionStatus = "connecting" | "connected" | "disconnected" | "error";

export interface SessionInfo {
  id: string;
  kind: SessionKind;
  title: string;
  subtitle: string;
  hostId?: string;
  color: string;
  status: SessionStatus;
  errorMessage?: string;
  backendSessionId?: string;
}

export type SplitDirection = "horizontal" | "vertical";

export type SplitNode =
  | {
      type: "leaf";
      id: string;
      sessionId: string;
      mountOrder: number;
    }
  | {
      type: "branch";
      id: string;
      direction: SplitDirection;
      ratio: number; // 0.15 to 0.85
      first: SplitNode;
      second: SplitNode;
    };

export interface WorkspaceTab {
  id: string;
  title: string;
  kind: SessionKind;
  color: string;
  root: SplitNode;
  activePaneId: string;
  mountOrder: number;
}

export interface HostKeyPromptEvent {
  request_id: string;
  hostname_port: string;
  key_type: string;
  fingerprint: string;
  mismatch: boolean;
  previous_fingerprint: string | null;
}

export type TerminalStreamEvent =
  | { event: "data"; data: number[] }
  | { event: "status"; status: SessionStatus; message?: string | null }
  | { event: "closed"; reason?: string | null };

export type FsEntryKind = "dir" | "file" | "symlink";

export interface FsEntry {
  name: string;
  path: string;
  kind: FsEntryKind;
  symlink_to_dir: boolean;
  size: number;
  modified_unix: number | null;
  permissions_octal: string;
  permissions_rwx: string;
}

export interface FsDirListing {
  path: string;
  entries: FsEntry[];
}

export interface SftpConnectResult {
  sftp_session_id: string;
  remote_cwd: string;
}

export interface FsTextContent {
  path: string;
  content: string;
  size: number;
}

export type SftpTransferDirection = "upload" | "download";

export type SftpTransferEvent =
  | {
      event: "progress";
      transfer_id: string;
      direction: SftpTransferDirection;
      current_file: string;
      bytes_done: number;
      bytes_total: number;
      files_done: number;
      files_total: number;
    }
  | {
      event: "completed";
      transfer_id: string;
      direction: SftpTransferDirection;
      files_total: number;
      bytes_total: number;
    }
  | {
      event: "failed";
      transfer_id: string;
      direction: SftpTransferDirection;
      error: string;
      cancelled: boolean;
    };

export interface SftpTransferItem {
  id: string;
  direction: SftpTransferDirection;
  label: string;
  currentFile: string;
  bytesDone: number;
  bytesTotal: number;
  filesDone: number;
  filesTotal: number;
  status: "running" | "completed" | "failed" | "cancelled";
  error?: string;
}
