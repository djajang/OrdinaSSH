use std::path::Path;
use std::process::{Command, Stdio};

use tauri::ipc::Channel;
use tauri::{AppHandle, State};

use crate::config_import;
use crate::error::{AppError, AppResult};
use crate::export_import::{self, ExportOptions, ImportSummary, PickedBackupFile};
use crate::fonts;
use crate::models::{
    FsDirListing, FsTextContent, Group, GroupInput, Host, HostInput, ImportedSshHost, KnownHost,
    SftpConnectResult, SftpTransferEvent, Snippet, SnippetInput, SshKey, SshKeyInput,
    TerminalStreamEvent, VaultStatus,
};
use crate::pty::LocalPtyManager;
use crate::sftp::{self, SftpManager};
use crate::ssh::SshManager;
use crate::vault::VaultManager;

pub struct AppState {
    pub vault: VaultManager,
    pub pty: LocalPtyManager,
    pub ssh: SshManager,
    pub sftp: SftpManager,
}

// --- Vault lifecycle ---

#[tauri::command]
pub fn vault_status(state: State<'_, AppState>) -> AppResult<VaultStatus> {
    state.vault.status()
}

#[tauri::command]
pub fn vault_init(
    state: State<'_, AppState>,
    master_password: Option<String>,
    use_keyring: bool,
) -> AppResult<VaultStatus> {
    state.vault.initialize(master_password, use_keyring)
}

#[tauri::command]
pub fn vault_unlock(
    state: State<'_, AppState>,
    master_password: String,
    remember_in_keyring: bool,
) -> AppResult<VaultStatus> {
    state.vault.unlock(&master_password, remember_in_keyring)
}

#[tauri::command]
pub fn vault_unlock_keyring(state: State<'_, AppState>) -> AppResult<VaultStatus> {
    state.vault.unlock_from_keyring()
}

#[tauri::command]
pub fn vault_lock(state: State<'_, AppState>) -> AppResult<()> {
    // Terminate all active terminal/SSH/SFTP sessions and pending host-key prompts when locking
    state.sftp.close_all();
    state.ssh.close_all();
    state.pty.close_all();
    state.vault.lock()
}

// --- Groups ---

#[tauri::command]
pub fn list_groups(state: State<'_, AppState>) -> AppResult<Vec<Group>> {
    state.vault.list_groups()
}

#[tauri::command]
pub fn save_group(state: State<'_, AppState>, input: GroupInput) -> AppResult<Group> {
    state.vault.save_group(input)
}

#[tauri::command]
pub fn delete_group(state: State<'_, AppState>, id: String) -> AppResult<()> {
    state.vault.delete_group(&id)
}

// --- Hosts ---

#[tauri::command]
pub fn list_hosts(state: State<'_, AppState>) -> AppResult<Vec<Host>> {
    state.vault.list_hosts()
}

#[tauri::command]
pub fn save_host(state: State<'_, AppState>, input: HostInput) -> AppResult<Host> {
    state.vault.save_host(input)
}

#[tauri::command]
pub fn delete_host(state: State<'_, AppState>, id: String) -> AppResult<()> {
    state.vault.delete_host(&id)
}

// --- SSH Keys ---

#[tauri::command]
pub fn list_ssh_keys(state: State<'_, AppState>) -> AppResult<Vec<SshKey>> {
    state.vault.list_ssh_keys()
}

#[tauri::command]
pub fn save_ssh_key(state: State<'_, AppState>, input: SshKeyInput) -> AppResult<SshKey> {
    state.vault.save_ssh_key(input)
}

#[tauri::command]
pub fn delete_ssh_key(state: State<'_, AppState>, id: String) -> AppResult<()> {
    state.vault.delete_ssh_key(&id)
}

#[tauri::command]
pub fn discover_local_ssh_keys(state: State<'_, AppState>) -> AppResult<Vec<String>> {
    state.vault.ensure_unlocked()?;
    Ok(config_import::list_local_ssh_key_paths())
}

// --- Known Hosts ---

#[tauri::command]
pub fn list_known_hosts(state: State<'_, AppState>) -> AppResult<Vec<KnownHost>> {
    state.vault.list_known_hosts()
}

#[tauri::command]
pub fn delete_known_host(
    state: State<'_, AppState>,
    hostname_port: String,
    key_type: Option<String>,
) -> AppResult<()> {
    state
        .vault
        .delete_known_host(&hostname_port, key_type.as_deref())
}

#[tauri::command]
pub fn respond_host_key(
    state: State<'_, AppState>,
    request_id: String,
    accept: bool,
) -> AppResult<()> {
    state.vault.ensure_unlocked()?;
    state.ssh.respond_host_key(&request_id, accept)
}

// --- Import ~/.ssh/config ---

#[tauri::command]
pub fn parse_ssh_config(state: State<'_, AppState>) -> AppResult<Vec<ImportedSshHost>> {
    state.vault.ensure_unlocked()?;
    config_import::parse_ssh_config()
}

// --- Export & Import Connections ---

#[tauri::command]
pub fn export_encrypted_backup(
    state: State<'_, AppState>,
    passphrase: String,
    include_credentials: bool,
    include_snippets: bool,
    include_settings: bool,
) -> AppResult<Option<String>> {
    let content = export_import::build_encrypted_backup(
        &state.vault,
        &passphrase,
        ExportOptions {
            include_credentials,
            include_snippets,
            include_settings,
        },
    )?;
    let filename = format!(
        "ordina-ssh-backup-{}.ordina",
        chrono::Utc::now().format("%Y-%m-%d")
    );
    export_import::save_file_with_dialog(
        &filename,
        "*.ordina | Ordina Encrypted Backup",
        &content,
        true,
    )
}

#[tauri::command]
pub fn pick_backup_file(state: State<'_, AppState>) -> AppResult<Option<PickedBackupFile>> {
    state.vault.ensure_unlocked()?;
    export_import::pick_backup_file_with_dialog()
}

#[tauri::command]
pub fn import_encrypted_backup(
    state: State<'_, AppState>,
    path: String,
    passphrase: String,
) -> AppResult<ImportSummary> {
    state.vault.ensure_unlocked()?;
    let content = export_import::read_backup_file(&path)?;
    if export_import::detect_backup_format(&content) == "openssh" {
        export_import::import_openssh_config_content(&state.vault, &content)
    } else {
        export_import::import_encrypted_backup(&state.vault, &content, &passphrase)
    }
}

#[tauri::command]
pub fn preview_openssh_config(state: State<'_, AppState>) -> AppResult<String> {
    export_import::generate_openssh_config(&state.vault)
}

#[tauri::command]
pub fn export_openssh_config_file(state: State<'_, AppState>) -> AppResult<Option<String>> {
    let content = export_import::generate_openssh_config(&state.vault)?;
    let filename = format!(
        "ordina-ssh-config-{}.sshconfig",
        chrono::Utc::now().format("%Y-%m-%d")
    );
    export_import::save_file_with_dialog(
        &filename,
        "*.sshconfig * | OpenSSH Config",
        &content,
        false,
    )
}

// --- Snippets ---

#[tauri::command]
pub fn list_snippets(state: State<'_, AppState>) -> AppResult<Vec<Snippet>> {
    state.vault.list_snippets()
}

#[tauri::command]
pub fn save_snippet(state: State<'_, AppState>, input: SnippetInput) -> AppResult<Snippet> {
    state.vault.save_snippet(input)
}

#[tauri::command]
pub fn delete_snippet(state: State<'_, AppState>, id: String) -> AppResult<()> {
    state.vault.delete_snippet(&id)
}

// --- Settings & Fonts ---

#[tauri::command]
pub fn get_setting(state: State<'_, AppState>, key: String) -> AppResult<Option<String>> {
    state.vault.get_setting(&key)
}

#[tauri::command]
pub fn set_setting(state: State<'_, AppState>, key: String, value_json: String) -> AppResult<()> {
    state.vault.set_setting(&key, &value_json)
}

#[tauri::command]
pub fn list_system_fonts() -> Vec<String> {
    fonts::list_monospace_fonts()
}

// --- Safe External URL Opener ---

#[tauri::command]
pub fn open_external_url(state: State<'_, AppState>, url: String) -> AppResult<()> {
    state.vault.ensure_unlocked()?;
    let trimmed = url.trim();
    if !(trimmed.starts_with("https://") || trimmed.starts_with("http://")) {
        return Err(AppError::Message(
            "Only http:// and https:// URLs are allowed".into(),
        ));
    }
    if trimmed.len() > 2048 || trimmed.chars().any(|c| c.is_control() || c.is_whitespace()) {
        return Err(AppError::Message("Invalid URL".into()));
    }

    #[cfg(target_os = "macos")]
    let opener = "/usr/bin/open";

    #[cfg(not(target_os = "macos"))]
    let opener = ["/usr/bin/xdg-open", "/bin/xdg-open"]
        .into_iter()
        .find(|p| Path::new(p).is_file())
        .ok_or_else(|| AppError::Message("System URL opener (xdg-open) not found".into()))?;

    Command::new(opener)
        .arg(trimmed)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| AppError::Message(format!("Failed to open URL: {e}")))?;
    Ok(())
}

// --- Native System Clipboard (GTK3 on Linux, pbcopy/pbpaste on macOS) ---

const MAX_CLIPBOARD_BYTES: usize = 2 * 1024 * 1024;

#[tauri::command]
pub async fn clipboard_write(
    app: AppHandle,
    state: State<'_, AppState>,
    text: String,
    also_primary: Option<bool>,
) -> AppResult<()> {
    state.vault.ensure_unlocked()?;
    if text.len() > MAX_CLIPBOARD_BYTES {
        return Err(AppError::Message("Clipboard payload exceeds 2 MiB limit".into()));
    }
    let clean = text.replace('\0', "");
    let write_primary = also_primary.unwrap_or(false);

    #[cfg(target_os = "linux")]
    {
        let (tx, rx) = tokio::sync::oneshot::channel::<()>();
        app.run_on_main_thread(move || {
            let clipboard = gtk::Clipboard::get(&gdk::SELECTION_CLIPBOARD);
            clipboard.set_text(&clean);
            clipboard.store();
            if write_primary {
                let primary = gtk::Clipboard::get(&gdk::SELECTION_PRIMARY);
                primary.set_text(&clean);
            }
            let _ = tx.send(());
        })
        .map_err(|e| AppError::Message(format!("Failed dispatching clipboard write: {e}")))?;
        let _ = rx.await;
    }

    #[cfg(target_os = "macos")]
    {
        use std::io::Write;
        let _ = (&app, write_primary);
        let mut child = Command::new("/usr/bin/pbcopy")
            .env("LANG", "en_US.UTF-8")
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|e| AppError::Message(format!("Failed spawning pbcopy: {e}")))?;
        if let Some(mut stdin) = child.stdin.take() {
            stdin
                .write_all(clean.as_bytes())
                .map_err(|e| AppError::Message(format!("Failed writing to pbcopy: {e}")))?;
        }
        let _ = child.wait();
    }

    #[cfg(not(any(target_os = "linux", target_os = "macos")))]
    {
        let _ = (app, clean, write_primary);
    }

    Ok(())
}

#[tauri::command]
pub async fn clipboard_read(
    app: AppHandle,
    state: State<'_, AppState>,
) -> AppResult<String> {
    state.vault.ensure_unlocked()?;

    #[cfg(target_os = "linux")]
    {
        let (tx, rx) = tokio::sync::oneshot::channel::<String>();
        app.run_on_main_thread(move || {
            let clipboard = gtk::Clipboard::get(&gdk::SELECTION_CLIPBOARD);
            let text = clipboard
                .wait_for_text()
                .map(|s| s.to_string())
                .unwrap_or_default();
            let _ = tx.send(text);
        })
        .map_err(|e| AppError::Message(format!("Failed dispatching clipboard read: {e}")))?;
        let text = rx
            .await
            .map_err(|_| AppError::Message("Clipboard read canceled".into()))?;
        return Ok(text);
    }

    #[cfg(target_os = "macos")]
    {
        let _ = app;
        let output = Command::new("/usr/bin/pbpaste")
            .env("LANG", "en_US.UTF-8")
            .output()
            .map_err(|e| AppError::Message(format!("Failed reading clipboard via pbpaste: {e}")))?;
        if output.status.success() {
            return Ok(String::from_utf8_lossy(&output.stdout).to_string());
        }
        return Ok(String::new());
    }

    #[cfg(not(any(target_os = "linux", target_os = "macos")))]
    {
        let _ = app;
        Ok(String::new())
    }
}

// --- Local Terminal PTY ---

#[tauri::command]
pub fn spawn_local_terminal(
    state: State<'_, AppState>,
    cols: u16,
    rows: u16,
    cwd: Option<String>,
    on_event: Channel<TerminalStreamEvent>,
) -> AppResult<String> {
    state.vault.ensure_unlocked()?;
    state.pty.spawn(cols, rows, cwd, on_event)
}

// --- SSH Sessions ---

#[tauri::command]
pub async fn connect_ssh_session(
    app: AppHandle,
    state: State<'_, AppState>,
    host_id: String,
    override_password: Option<String>,
    save_password: Option<bool>,
    cols: u16,
    rows: u16,
    on_event: Channel<TerminalStreamEvent>,
) -> AppResult<String> {
    let secrets = state.vault.get_host_secrets(&host_id)?;
    state
        .ssh
        .connect(
            app,
            state.vault.clone(),
            secrets,
            override_password,
            save_password.unwrap_or(true),
            cols,
            rows,
            on_event,
        )
        .await
}

// --- Unified Terminal I/O (dispatches by session_id prefix) ---

#[tauri::command]
pub fn terminal_write(
    state: State<'_, AppState>,
    session_id: String,
    data: Vec<u8>,
) -> AppResult<()> {
    state.vault.ensure_unlocked()?;
    if session_id.starts_with("local-") {
        state.pty.write(&session_id, &data)
    } else {
        state.ssh.write(&session_id, data)
    }
}

#[tauri::command]
pub fn terminal_resize(
    state: State<'_, AppState>,
    session_id: String,
    cols: u16,
    rows: u16,
) -> AppResult<()> {
    state.vault.ensure_unlocked()?;
    if session_id.starts_with("local-") {
        state.pty.resize(&session_id, cols, rows)
    } else {
        state.ssh.resize(&session_id, cols, rows)
    }
}

#[tauri::command]
pub fn terminal_close(state: State<'_, AppState>, session_id: String) -> AppResult<()> {
    state.vault.ensure_unlocked()?;
    if session_id.starts_with("local-") {
        state.pty.close(&session_id)
    } else {
        state.ssh.close(&session_id)
    }
}

// --- SFTP & Local Filesystem Dual-Pane Commands (Phase 1 & Phase 2) ---

#[tauri::command]
pub async fn sftp_connect(
    app: AppHandle,
    state: State<'_, AppState>,
    host_id: String,
    override_password: Option<String>,
    save_password: Option<bool>,
) -> AppResult<SftpConnectResult> {
    let secrets = state.vault.get_host_secrets(&host_id)?;
    state
        .sftp
        .connect(
            &state.ssh,
            app,
            state.vault.clone(),
            secrets,
            override_password,
            save_password.unwrap_or(true),
        )
        .await
}

#[tauri::command]
pub async fn sftp_disconnect(
    state: State<'_, AppState>,
    sftp_session_id: String,
) -> AppResult<()> {
    state.vault.ensure_unlocked()?;
    state.sftp.disconnect(&sftp_session_id).await
}

#[tauri::command]
pub async fn sftp_list_dir(
    state: State<'_, AppState>,
    sftp_session_id: String,
    path: String,
) -> AppResult<FsDirListing> {
    state.vault.ensure_unlocked()?;
    state.sftp.list_remote_dir(&sftp_session_id, &path).await
}

#[tauri::command]
pub fn local_fs_home(state: State<'_, AppState>) -> AppResult<String> {
    state.vault.ensure_unlocked()?;
    Ok(sftp::local_home_dir())
}

#[tauri::command]
pub async fn local_fs_list_dir(
    state: State<'_, AppState>,
    path: String,
) -> AppResult<FsDirListing> {
    state.vault.ensure_unlocked()?;
    sftp::list_local_dir(&path).await
}

#[tauri::command]
pub async fn sftp_upload(
    state: State<'_, AppState>,
    sftp_session_id: String,
    local_paths: Vec<String>,
    remote_dest_dir: String,
    on_event: Channel<SftpTransferEvent>,
) -> AppResult<String> {
    state.vault.ensure_unlocked()?;
    state
        .sftp
        .upload(&sftp_session_id, local_paths, remote_dest_dir, on_event)
        .await
}

#[tauri::command]
pub async fn sftp_download(
    state: State<'_, AppState>,
    sftp_session_id: String,
    remote_paths: Vec<String>,
    local_dest_dir: String,
    on_event: Channel<SftpTransferEvent>,
) -> AppResult<String> {
    state.vault.ensure_unlocked()?;
    state
        .sftp
        .download(&sftp_session_id, remote_paths, local_dest_dir, on_event)
        .await
}

#[tauri::command]
pub fn sftp_cancel_transfer(
    state: State<'_, AppState>,
    transfer_id: String,
) -> AppResult<()> {
    state.vault.ensure_unlocked()?;
    state.sftp.cancel_transfer(&transfer_id)
}

// --- SFTP & Local Filesystem Management, Chmod & Quick Edit (Phase 3) ---

#[tauri::command]
pub async fn sftp_mkdir(
    state: State<'_, AppState>,
    sftp_session_id: String,
    parent_dir: String,
    folder_name: String,
) -> AppResult<String> {
    state.vault.ensure_unlocked()?;
    state
        .sftp
        .mkdir_remote(&sftp_session_id, &parent_dir, &folder_name)
        .await
}

#[tauri::command]
pub async fn sftp_create_file(
    state: State<'_, AppState>,
    sftp_session_id: String,
    parent_dir: String,
    file_name: String,
) -> AppResult<String> {
    state.vault.ensure_unlocked()?;
    state
        .sftp
        .create_file_remote(&sftp_session_id, &parent_dir, &file_name)
        .await
}

#[tauri::command]
pub async fn sftp_rename(
    state: State<'_, AppState>,
    sftp_session_id: String,
    old_path: String,
    new_name: String,
) -> AppResult<String> {
    state.vault.ensure_unlocked()?;
    state
        .sftp
        .rename_remote(&sftp_session_id, &old_path, &new_name)
        .await
}

#[tauri::command]
pub async fn sftp_delete(
    state: State<'_, AppState>,
    sftp_session_id: String,
    paths: Vec<String>,
) -> AppResult<usize> {
    state.vault.ensure_unlocked()?;
    state.sftp.delete_remote(&sftp_session_id, paths).await
}

#[tauri::command]
pub async fn sftp_chmod(
    state: State<'_, AppState>,
    sftp_session_id: String,
    path: String,
    mode: u32,
) -> AppResult<()> {
    state.vault.ensure_unlocked()?;
    state.sftp.chmod_remote(&sftp_session_id, &path, mode).await
}

#[tauri::command]
pub async fn sftp_read_text(
    state: State<'_, AppState>,
    sftp_session_id: String,
    path: String,
) -> AppResult<FsTextContent> {
    state.vault.ensure_unlocked()?;
    state.sftp.read_remote_text(&sftp_session_id, &path).await
}

#[tauri::command]
pub async fn sftp_write_text(
    state: State<'_, AppState>,
    sftp_session_id: String,
    path: String,
    content: String,
) -> AppResult<u64> {
    state.vault.ensure_unlocked()?;
    state
        .sftp
        .write_remote_text(&sftp_session_id, &path, &content)
        .await
}

#[tauri::command]
pub async fn local_fs_mkdir(
    state: State<'_, AppState>,
    parent_dir: String,
    folder_name: String,
) -> AppResult<String> {
    state.vault.ensure_unlocked()?;
    sftp::create_local_dir(&parent_dir, &folder_name).await
}

#[tauri::command]
pub async fn local_fs_create_file(
    state: State<'_, AppState>,
    parent_dir: String,
    file_name: String,
) -> AppResult<String> {
    state.vault.ensure_unlocked()?;
    sftp::create_local_file(&parent_dir, &file_name).await
}

#[tauri::command]
pub async fn local_fs_rename(
    state: State<'_, AppState>,
    old_path: String,
    new_name: String,
) -> AppResult<String> {
    state.vault.ensure_unlocked()?;
    sftp::rename_local(&old_path, &new_name).await
}

#[tauri::command]
pub async fn local_fs_delete(
    state: State<'_, AppState>,
    paths: Vec<String>,
) -> AppResult<usize> {
    state.vault.ensure_unlocked()?;
    sftp::delete_local(paths).await
}

#[tauri::command]
pub async fn local_fs_chmod(
    state: State<'_, AppState>,
    path: String,
    mode: u32,
) -> AppResult<()> {
    state.vault.ensure_unlocked()?;
    sftp::chmod_local(&path, mode).await
}

#[tauri::command]
pub async fn local_fs_read_text(
    state: State<'_, AppState>,
    path: String,
) -> AppResult<FsTextContent> {
    state.vault.ensure_unlocked()?;
    sftp::read_local_text(&path).await
}

#[tauri::command]
pub async fn local_fs_write_text(
    state: State<'_, AppState>,
    path: String,
    content: String,
) -> AppResult<u64> {
    state.vault.ensure_unlocked()?;
    sftp::write_local_text(&path, &content).await
}
