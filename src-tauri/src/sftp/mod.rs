use std::collections::{HashMap, VecDeque};
#[cfg(unix)]
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::sync::{
    atomic::{AtomicBool, Ordering},
    Arc, Mutex,
};
use std::time::{Instant, UNIX_EPOCH};

use russh::client;
use russh::Disconnect;
use russh_sftp::client::SftpSession;
use russh_sftp::protocol::{FileAttributes, OpenFlags};
use tauri::ipc::Channel;
use tauri::AppHandle;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::sync::RwLock;
use uuid::Uuid;

use crate::error::{AppError, AppResult};
use crate::models::{
    FsDirListing, FsEntry, FsTextContent, HostSecretData, SftpConnectResult, SftpTransferEvent,
};
use crate::ssh::{ClientHandler, SshManager};
use crate::vault::VaultManager;

const TRANSFER_CHUNK_BYTES: usize = 64 * 1024;
const MAX_TRANSFER_DEPTH: usize = 32;
const MAX_DELETE_DEPTH: usize = 32;
const MAX_SYMLINK_PROBES_PER_DIR: usize = 16;
const PROGRESS_THROTTLE_MS: u128 = 60;
pub const MAX_QUICK_EDIT_BYTES: u64 = 2 * 1024 * 1024; // 2 MiB
const BINARY_PROBE_BYTES: usize = 8192;

struct ActiveSftpSession {
    handle: tokio::sync::Mutex<client::Handle<ClientHandler>>,
    sftp: SftpSession,
}

#[derive(Clone, Default)]
pub struct SftpManager {
    sessions: Arc<RwLock<HashMap<String, Arc<ActiveSftpSession>>>>,
    transfers: Arc<Mutex<HashMap<String, Arc<AtomicBool>>>>,
}

#[derive(Debug, Clone)]
struct UploadPlanItem {
    local_path: PathBuf,
    remote_path: String,
    display_name: String,
    size: u64,
}

#[derive(Debug, Clone)]
struct DownloadPlanItem {
    remote_path: String,
    local_path: PathBuf,
    display_name: String,
    size: u64,
}

pub fn validate_safe_entry_name(name: &str) -> AppResult<&str> {
    let trimmed = name.trim();
    if trimmed.is_empty()
        || name == "."
        || name == ".."
        || name.contains('/')
        || name.contains('\\')
        || name.contains('\0')
    {
        return Err(AppError::Message(format!(
            "Unsafe or invalid file name rejected: '{name}'"
        )));
    }
    Ok(name)
}

pub fn normalize_remote_path(path: &str) -> String {
    let raw = path.trim();
    if raw.is_empty() {
        return "/".to_string();
    }
    let is_abs = raw.starts_with('/');
    let mut stack: Vec<&str> = Vec::new();
    for part in raw.split('/') {
        if part.is_empty() || part == "." {
            continue;
        }
        if part == ".." {
            stack.pop();
        } else {
            stack.push(part);
        }
    }
    if is_abs {
        if stack.is_empty() {
            "/".to_string()
        } else {
            format!("/{}", stack.join("/"))
        }
    } else if stack.is_empty() {
        ".".to_string()
    } else {
        stack.join("/")
    }
}

pub fn join_remote_path(parent: &str, child_name: &str) -> AppResult<String> {
    validate_safe_entry_name(child_name)?;
    let base = normalize_remote_path(parent);
    if base == "/" {
        Ok(format!("/{child_name}"))
    } else if base == "." {
        Ok(child_name.to_string())
    } else {
        Ok(format!("{}/{}", base.trim_end_matches('/'), child_name))
    }
}

pub fn format_unix_permissions(mode: u32, kind: &str) -> (String, String) {
    let perm_bits = mode & 0o7777;
    let octal = format!("{:04o}", perm_bits & 0o777);
    let prefix = match kind {
        "dir" => 'd',
        "symlink" => 'l',
        _ => '-',
    };
    let bit = |mask: u32, ch: char| if (mode & mask) != 0 { ch } else { '-' };
    let rwx = format!(
        "{}{}{}{}{}{}{}{}{}{}",
        prefix,
        bit(0o400, 'r'),
        bit(0o200, 'w'),
        bit(0o100, 'x'),
        bit(0o040, 'r'),
        bit(0o020, 'w'),
        bit(0o010, 'x'),
        bit(0o004, 'r'),
        bit(0o002, 'w'),
        bit(0o001, 'x'),
    );
    (octal, rwx)
}

fn sort_fs_entries(entries: &mut [FsEntry]) {
    entries.sort_by(|a, b| {
        let a_is_dir = a.kind == "dir" || a.symlink_to_dir;
        let b_is_dir = b.kind == "dir" || b.symlink_to_dir;
        match (a_is_dir, b_is_dir) {
            (true, false) => std::cmp::Ordering::Less,
            (false, true) => std::cmp::Ordering::Greater,
            _ => a
                .name
                .to_lowercase()
                .cmp(&b.name.to_lowercase())
                .then_with(|| a.name.cmp(&b.name)),
        }
    });
}

pub fn local_home_dir() -> String {
    dirs::home_dir()
        .map(|p| p.to_string_lossy().into_owned())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "/".to_string())
}

pub fn validate_chmod_mode(mode: u32) -> AppResult<u32> {
    if mode > 0o7777 {
        return Err(AppError::Message(format!(
            "Mode permission tidak valid (maksimal oktal 7777): {mode:o}"
        )));
    }
    Ok(mode & 0o7777)
}

pub fn decode_quick_edit_text(bytes: Vec<u8>, path_label: &str) -> AppResult<FsTextContent> {
    if bytes.len() as u64 > MAX_QUICK_EDIT_BYTES {
        return Err(AppError::Message(
            "Ukuran file melebihi batas Quick Edit (2 MiB). Silakan Download file untuk mengedit secara lokal.".into(),
        ));
    }
    if bytes.iter().take(BINARY_PROBE_BYTES).any(|&b| b == 0u8) {
        return Err(AppError::Message(
            "File terdeteksi sebagai file biner dan tidak dapat diedit di Quick Text Editor.".into(),
        ));
    }
    let size = bytes.len() as u64;
    let content = String::from_utf8(bytes).map_err(|_| {
        AppError::Message(
            "File bukan teks UTF-8 yang valid sehingga tidak dapat dibuka di Quick Text Editor.".into(),
        )
    })?;
    Ok(FsTextContent {
        path: path_label.to_string(),
        content,
        size,
    })
}

pub async fn create_local_dir(parent_dir: &str, folder_name: &str) -> AppResult<String> {
    validate_safe_entry_name(folder_name)?;
    let target = PathBuf::from(parent_dir.trim()).join(folder_name);
    tokio::fs::create_dir(&target).await.map_err(|e| {
        AppError::Message(format!(
            "Gagal membuat folder lokal '{}': {e}",
            target.display()
        ))
    })?;
    Ok(target.to_string_lossy().into_owned())
}

pub async fn create_local_file(parent_dir: &str, file_name: &str) -> AppResult<String> {
    validate_safe_entry_name(file_name)?;
    let target = PathBuf::from(parent_dir.trim()).join(file_name);
    tokio::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&target)
        .await
        .map_err(|e| {
            AppError::Message(format!(
                "Gagal membuat file lokal '{}': {e}",
                target.display()
            ))
        })?;
    Ok(target.to_string_lossy().into_owned())
}

pub async fn rename_local(old_path: &str, new_name: &str) -> AppResult<String> {
    validate_safe_entry_name(new_name)?;
    let src = PathBuf::from(old_path.trim());
    let parent = src.parent().ok_or_else(|| {
        AppError::Message("Tidak dapat mengganti nama direktori root".into())
    })?;
    let dst = parent.join(new_name);
    if tokio::fs::symlink_metadata(&dst).await.is_ok() {
        return Err(AppError::Message(format!(
            "Nama '{}' sudah digunakan di folder tersebut",
            new_name
        )));
    }
    tokio::fs::rename(&src, &dst).await.map_err(|e| {
        AppError::Message(format!(
            "Gagal mengganti nama '{}' menjadi '{}': {e}",
            src.display(),
            new_name
        ))
    })?;
    Ok(dst.to_string_lossy().into_owned())
}

pub async fn delete_local(paths: Vec<String>) -> AppResult<usize> {
    let home = PathBuf::from(local_home_dir());
    let mut deleted = 0usize;
    for raw in paths {
        let p = PathBuf::from(raw.trim());
        if p == Path::new("/") || p == home {
            return Err(AppError::Message(format!(
                "Menolak menghapus direktori sistem/home terlindungi: '{}'",
                p.display()
            )));
        }
        let sym_meta = tokio::fs::symlink_metadata(&p).await.map_err(|e| {
            AppError::Message(format!("Gagal memeriksa '{}': {e}", p.display()))
        })?;
        let ft = sym_meta.file_type();
        if ft.is_dir() && !ft.is_symlink() {
            tokio::fs::remove_dir_all(&p).await.map_err(|e| {
                AppError::Message(format!("Gagal menghapus folder '{}': {e}", p.display()))
            })?;
        } else {
            tokio::fs::remove_file(&p).await.map_err(|e| {
                AppError::Message(format!("Gagal menghapus file '{}': {e}", p.display()))
            })?;
        }
        deleted += 1;
    }
    Ok(deleted)
}

pub async fn chmod_local(path: &str, mode: u32) -> AppResult<()> {
    let clean_mode = validate_chmod_mode(mode)?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let perms = std::fs::Permissions::from_mode(clean_mode);
        tokio::fs::set_permissions(path.trim(), perms)
            .await
            .map_err(|e| AppError::Message(format!("Gagal mengubah permission lokal: {e}")))?;
    }
    #[cfg(not(unix))]
    {
        let _ = (path, clean_mode);
    }
    Ok(())
}

pub async fn read_local_text(path: &str) -> AppResult<FsTextContent> {
    let target = PathBuf::from(path.trim());
    let meta = tokio::fs::metadata(&target).await.map_err(|e| {
        AppError::Message(format!("Gagal memeriksa file lokal '{}': {e}", target.display()))
    })?;
    if meta.is_dir() {
        return Err(AppError::Message(
            "Tidak dapat membuka folder di Quick Text Editor.".into(),
        ));
    }
    if !meta.is_file() {
        return Err(AppError::Message(
            "Hanya file reguler yang dapat dibuka di Quick Text Editor.".into(),
        ));
    }
    if meta.len() > MAX_QUICK_EDIT_BYTES {
        return Err(AppError::Message(
            "Ukuran file melebihi batas Quick Edit (2 MiB).".into(),
        ));
    }

    let file = tokio::fs::File::open(&target).await.map_err(|e| {
        AppError::Message(format!("Gagal membuka file lokal '{}': {e}", target.display()))
    })?;
    let mut limited = file.take(MAX_QUICK_EDIT_BYTES + 1);
    let mut buf = Vec::with_capacity((meta.len() as usize).min(MAX_QUICK_EDIT_BYTES as usize));
    limited.read_to_end(&mut buf).await.map_err(|e| {
        AppError::Message(format!("Gagal membaca file lokal '{}': {e}", target.display()))
    })?;

    decode_quick_edit_text(buf, &target.to_string_lossy())
}

pub async fn write_local_text(path: &str, content: &str) -> AppResult<u64> {
    let bytes = content.as_bytes();
    if bytes.len() as u64 > MAX_QUICK_EDIT_BYTES {
        return Err(AppError::Message(
            "Konten melebihi batas maksimum Quick Edit (2 MiB).".into(),
        ));
    }
    let target = PathBuf::from(path.trim());
    tokio::fs::write(&target, bytes).await.map_err(|e| {
        AppError::Message(format!("Gagal menyimpan file lokal '{}': {e}", target.display()))
    })?;
    Ok(bytes.len() as u64)
}

pub async fn list_local_dir(path: &str) -> AppResult<FsDirListing> {
    let requested = if path.trim().is_empty() {
        PathBuf::from(local_home_dir())
    } else if path.trim() == "~" {
        PathBuf::from(local_home_dir())
    } else if let Some(stripped) = path.trim().strip_prefix("~/") {
        PathBuf::from(local_home_dir()).join(stripped)
    } else {
        PathBuf::from(path.trim())
    };

    let resolved = tokio::fs::canonicalize(&requested)
        .await
        .unwrap_or_else(|_| requested.clone());

    let mut rd = tokio::fs::read_dir(&resolved).await.map_err(|e| {
        AppError::Message(format!(
            "Gagal membaca direktori lokal '{}': {e}",
            resolved.display()
        ))
    })?;

    let mut entries = Vec::new();
    let mut symlink_probes = 0usize;

    while let Some(item) = rd
        .next_entry()
        .await
        .map_err(|e| AppError::Message(format!("Gagal membaca isi direktori lokal: {e}")))?
    {
        let name = item.file_name().to_string_lossy().into_owned();
        if name == "." || name == ".." {
            continue;
        }
        let entry_path = item.path();
        let sym_meta = match tokio::fs::symlink_metadata(&entry_path).await {
            Ok(m) => m,
            Err(_) => continue,
        };

        let ft = sym_meta.file_type();
        let mut symlink_to_dir = false;
        let kind = if ft.is_dir() {
            "dir"
        } else if ft.is_symlink() {
            if symlink_probes < MAX_SYMLINK_PROBES_PER_DIR {
                symlink_probes += 1;
                if let Ok(target_meta) = tokio::fs::metadata(&entry_path).await {
                    symlink_to_dir = target_meta.is_dir();
                }
            }
            "symlink"
        } else {
            "file"
        };

        #[cfg(unix)]
        let mode = sym_meta.mode();
        #[cfg(not(unix))]
        let mode = if sym_meta.permissions().readonly() {
            0o555
        } else {
            0o755
        };

        let (permissions_octal, permissions_rwx) = format_unix_permissions(mode, kind);
        let modified_unix = sym_meta
            .modified()
            .ok()
            .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
            .map(|d| d.as_secs() as i64);

        entries.push(FsEntry {
            name,
            path: entry_path.to_string_lossy().into_owned(),
            kind: kind.to_string(),
            symlink_to_dir,
            size: sym_meta.len(),
            modified_unix,
            permissions_octal,
            permissions_rwx,
        });
    }

    sort_fs_entries(&mut entries);

    Ok(FsDirListing {
        path: resolved.to_string_lossy().into_owned(),
        entries,
    })
}

impl SftpManager {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn close_all(&self) {
        if let Ok(mut xfers) = self.transfers.lock() {
            for (_, flag) in xfers.drain() {
                flag.store(true, Ordering::SeqCst);
            }
        }
        let sessions_arc = self.sessions.clone();
        tauri::async_runtime::spawn(async move {
            let drained: Vec<Arc<ActiveSftpSession>> = {
                let mut guard = sessions_arc.write().await;
                guard.drain().map(|(_, v)| v).collect()
            };
            for sess in drained {
                let _ = sess.sftp.close().await;
                let h = sess.handle.lock().await;
                let _ = h
                    .disconnect(Disconnect::ByApplication, "Vault locked", "en")
                    .await;
            }
        });
    }

    async fn get_session(&self, sftp_session_id: &str) -> AppResult<Arc<ActiveSftpSession>> {
        let guard = self.sessions.read().await;
        guard.get(sftp_session_id).cloned().ok_or_else(|| {
            AppError::Message("Sesi SFTP tidak ditemukan atau sudah terputus".into())
        })
    }

    pub async fn connect(
        &self,
        ssh: &SshManager,
        app_handle: AppHandle,
        vault: VaultManager,
        secrets: HostSecretData,
        override_password: Option<String>,
        save_password: bool,
    ) -> AppResult<SftpConnectResult> {
        let handle = ssh
            .connect_authenticated_handle(
                app_handle,
                vault,
                secrets,
                override_password,
                save_password,
            )
            .await?;

        let channel = handle
            .channel_open_session()
            .await
            .map_err(|e| AppError::Message(format!("Gagal membuka channel SFTP: {e}")))?;

        channel
            .request_subsystem(true, "sftp")
            .await
            .map_err(|e| {
                AppError::Message(format!(
                    "Server menolak subsystem SFTP (pastikan sftp-server aktif di sshd_config): {e}"
                ))
            })?;

        let sftp = SftpSession::new(channel.into_stream())
            .await
            .map_err(|e| AppError::Message(format!("Gagal menginisialisasi protokol SFTP: {e}")))?;
        sftp.set_timeout(60);

        let remote_cwd = sftp
            .canonicalize(".")
            .await
            .unwrap_or_else(|_| "/".to_string());

        let sftp_session_id = format!("sftp-{}", Uuid::new_v4());
        let active = Arc::new(ActiveSftpSession {
            handle: tokio::sync::Mutex::new(handle),
            sftp,
        });

        {
            let mut guard = self.sessions.write().await;
            guard.insert(sftp_session_id.clone(), active);
        }

        Ok(SftpConnectResult {
            sftp_session_id,
            remote_cwd,
        })
    }

    pub async fn disconnect(&self, sftp_session_id: &str) -> AppResult<()> {
        let removed = {
            let mut guard = self.sessions.write().await;
            guard.remove(sftp_session_id)
        };
        if let Some(sess) = removed {
            let _ = sess.sftp.close().await;
            let h = sess.handle.lock().await;
            let _ = h
                .disconnect(Disconnect::ByApplication, "Closed by user", "en")
                .await;
        }
        Ok(())
    }

    pub async fn list_remote_dir(
        &self,
        sftp_session_id: &str,
        path: &str,
    ) -> AppResult<FsDirListing> {
        let sess = self.get_session(sftp_session_id).await?;
        let target = if path.trim().is_empty() {
            ".".to_string()
        } else if path.trim() == "~" || path.trim().starts_with("~/") {
            match sess.sftp.expand_path(path.trim()).await {
                Ok(Some(expanded)) => expanded,
                _ => {
                    let home = sess
                        .sftp
                        .canonicalize(".")
                        .await
                        .unwrap_or_else(|_| "/".to_string());
                    if let Some(rest) = path.trim().strip_prefix("~/") {
                        format!("{}/{}", home.trim_end_matches('/'), rest)
                    } else {
                        home
                    }
                }
            }
        } else {
            path.trim().to_string()
        };

        let resolved = sess
            .sftp
            .canonicalize(&target)
            .await
            .unwrap_or_else(|_| normalize_remote_path(&target));

        let read_dir = sess.sftp.read_dir(&resolved).await.map_err(|e| {
            AppError::Message(format!("Gagal membuka direktori remote '{resolved}': {e}"))
        })?;

        let mut entries = Vec::new();
        let mut symlink_probes = 0usize;

        for entry in read_dir {
            let name = entry.file_name();
            if name.is_empty() || name == "." || name == ".." {
                continue;
            }
            let full_path = if resolved == "/" {
                format!("/{name}")
            } else {
                format!("{}/{}", resolved.trim_end_matches('/'), name)
            };

            let meta = entry.metadata();
            let ft = meta.file_type();
            let mut symlink_to_dir = false;
            let kind = if ft.is_dir() {
                "dir"
            } else if ft.is_symlink() {
                if symlink_probes < MAX_SYMLINK_PROBES_PER_DIR {
                    symlink_probes += 1;
                    if let Ok(target_meta) = sess.sftp.metadata(&full_path).await {
                        symlink_to_dir = target_meta.is_dir();
                    }
                }
                "symlink"
            } else {
                "file"
            };

            let raw_mode = meta.permissions.unwrap_or(if kind == "dir" { 0o755 } else { 0o644 });
            let (permissions_octal, permissions_rwx) = format_unix_permissions(raw_mode, kind);

            entries.push(FsEntry {
                name,
                path: full_path,
                kind: kind.to_string(),
                symlink_to_dir,
                size: meta.size.unwrap_or(0),
                modified_unix: meta.mtime.map(|t| t as i64),
                permissions_octal,
                permissions_rwx,
            });
        }

        sort_fs_entries(&mut entries);

        Ok(FsDirListing {
            path: resolved,
            entries,
        })
    }

    // --- Phase 3: Remote File Management, Chmod & Bounded Quick Text Editor ---

    pub async fn mkdir_remote(
        &self,
        sftp_session_id: &str,
        parent_dir: &str,
        folder_name: &str,
    ) -> AppResult<String> {
        let sess = self.get_session(sftp_session_id).await?;
        let target = join_remote_path(parent_dir, folder_name)?;
        sess.sftp.create_dir(&target).await.map_err(|e| {
            AppError::Message(format!("Gagal membuat folder remote '{target}': {e}"))
        })?;
        Ok(target)
    }

    pub async fn create_file_remote(
        &self,
        sftp_session_id: &str,
        parent_dir: &str,
        file_name: &str,
    ) -> AppResult<String> {
        let sess = self.get_session(sftp_session_id).await?;
        let target = join_remote_path(parent_dir, file_name)?;
        if sess.sftp.try_exists(&target).await.unwrap_or(false) {
            return Err(AppError::Message(format!(
                "File atau folder '{file_name}' sudah ada di direktori tersebut"
            )));
        }
        let mut f = sess
            .sftp
            .open_with_flags(&target, OpenFlags::CREATE | OpenFlags::WRITE | OpenFlags::EXCLUDE)
            .await
            .map_err(|e| AppError::Message(format!("Gagal membuat file remote '{target}': {e}")))?;
        let _ = f.shutdown().await;
        Ok(target)
    }

    pub async fn rename_remote(
        &self,
        sftp_session_id: &str,
        old_path: &str,
        new_name: &str,
    ) -> AppResult<String> {
        validate_safe_entry_name(new_name)?;
        let sess = self.get_session(sftp_session_id).await?;
        let norm_old = normalize_remote_path(old_path);
        if norm_old == "/" || norm_old == "." {
            return Err(AppError::Message(
                "Tidak dapat mengganti nama direktori root".into(),
            ));
        }
        let parent = match norm_old.rfind('/') {
            Some(0) | None => "/".to_string(),
            Some(idx) => norm_old[..idx].to_string(),
        };
        let new_path = join_remote_path(&parent, new_name)?;
        if new_path == norm_old {
            return Ok(new_path);
        }
        if sess.sftp.try_exists(&new_path).await.unwrap_or(false) {
            return Err(AppError::Message(format!(
                "Nama '{new_name}' sudah ada di folder tersebut"
            )));
        }
        let used_posix = sess
            .sftp
            .posix_rename(&norm_old, &new_path)
            .await
            .map_err(|e| AppError::Message(format!("Gagal rename remote: {e}")))?;
        if !used_posix {
            sess.sftp
                .rename(&norm_old, &new_path)
                .await
                .map_err(|e| AppError::Message(format!("Gagal rename remote: {e}")))?;
        }
        Ok(new_path)
    }

    pub async fn delete_remote(
        &self,
        sftp_session_id: &str,
        paths: Vec<String>,
    ) -> AppResult<usize> {
        let sess = self.get_session(sftp_session_id).await?;
        let mut deleted = 0usize;
        for raw in paths {
            let norm = normalize_remote_path(&raw);
            if norm == "/" || norm == "." {
                return Err(AppError::Message(
                    "Menolak menghapus direktori root '/' demi keamanan".into(),
                ));
            }
            Self::delete_remote_entry(&sess.sftp, &norm, 0).await?;
            deleted += 1;
        }
        Ok(deleted)
    }

    async fn delete_remote_entry(
        sftp: &SftpSession,
        remote_path: &str,
        depth: usize,
    ) -> AppResult<()> {
        if depth > MAX_DELETE_DEPTH {
            return Err(AppError::Message(format!(
                "Kedalaman penghapusan folder melebihi batas ({MAX_DELETE_DEPTH} level)"
            )));
        }
        let lmeta = sftp.symlink_metadata(remote_path).await.map_err(|e| {
            AppError::Message(format!("Gagal memeriksa '{remote_path}': {e}"))
        })?;
        let ft = lmeta.file_type();
        if ft.is_dir() && !ft.is_symlink() {
            let rd = sftp.read_dir(remote_path).await.map_err(|e| {
                AppError::Message(format!("Gagal membaca folder '{remote_path}': {e}"))
            })?;
            for child in rd {
                let cname = child.file_name();
                if cname.is_empty() || cname == "." || cname == ".." {
                    continue;
                }
                let child_path = join_remote_path(remote_path, &cname)?;
                Box::pin(Self::delete_remote_entry(sftp, &child_path, depth + 1)).await?;
            }
            sftp.remove_dir(remote_path).await.map_err(|e| {
                AppError::Message(format!("Gagal menghapus folder '{remote_path}': {e}"))
            })?;
        } else {
            sftp.remove_file(remote_path).await.map_err(|e| {
                AppError::Message(format!("Gagal menghapus file '{remote_path}': {e}"))
            })?;
        }
        Ok(())
    }

    pub async fn chmod_remote(
        &self,
        sftp_session_id: &str,
        path: &str,
        mode: u32,
    ) -> AppResult<()> {
        let clean_mode = validate_chmod_mode(mode)?;
        let sess = self.get_session(sftp_session_id).await?;
        let norm = normalize_remote_path(path);
        let mut attrs = FileAttributes::empty();
        attrs.permissions = Some(clean_mode);
        sess.sftp.set_metadata(&norm, attrs).await.map_err(|e| {
            AppError::Message(format!(
                "Gagal mengubah permission '{norm}' ke {:04o}: {e}",
                clean_mode
            ))
        })
    }

    pub async fn read_remote_text(
        &self,
        sftp_session_id: &str,
        path: &str,
    ) -> AppResult<FsTextContent> {
        let sess = self.get_session(sftp_session_id).await?;
        let norm = normalize_remote_path(path);
        let meta = sess.sftp.metadata(&norm).await.map_err(|e| {
            AppError::Message(format!("Gagal memeriksa file remote '{norm}': {e}"))
        })?;
        if meta.is_dir() {
            return Err(AppError::Message(
                "Tidak dapat membuka folder di Quick Text Editor.".into(),
            ));
        }
        if meta.len() > MAX_QUICK_EDIT_BYTES {
            return Err(AppError::Message(
                "Ukuran file melebihi batas Quick Edit (2 MiB). Silakan Download untuk mengedit secara lokal.".into(),
            ));
        }

        let file = sess.sftp.open(&norm).await.map_err(|e| {
            AppError::Message(format!("Gagal membuka file remote '{norm}': {e}"))
        })?;
        let mut limited = file.take(MAX_QUICK_EDIT_BYTES + 1);
        let mut buf = Vec::with_capacity((meta.len() as usize).min(MAX_QUICK_EDIT_BYTES as usize));
        limited.read_to_end(&mut buf).await.map_err(|e| {
            AppError::Message(format!("Gagal membaca file remote '{norm}': {e}"))
        })?;
        let mut inner_file = limited.into_inner();
        let _ = inner_file.shutdown().await;

        decode_quick_edit_text(buf, &norm)
    }

    pub async fn write_remote_text(
        &self,
        sftp_session_id: &str,
        path: &str,
        content: &str,
    ) -> AppResult<u64> {
        let bytes = content.as_bytes();
        if bytes.len() as u64 > MAX_QUICK_EDIT_BYTES {
            return Err(AppError::Message(
                "Konten melebihi batas maksimum Quick Edit (2 MiB).".into(),
            ));
        }
        let sess = self.get_session(sftp_session_id).await?;
        let norm = normalize_remote_path(path);
        let existing_perm = sess
            .sftp
            .metadata(&norm)
            .await
            .ok()
            .and_then(|m| m.permissions)
            .map(|p| p & 0o7777);

        let mut remote_file = sess.sftp.create(&norm).await.map_err(|e| {
            AppError::Message(format!("Gagal membuka file remote '{norm}' untuk ditulis: {e}"))
        })?;
        remote_file.write_all(bytes).await.map_err(|e| {
            AppError::Message(format!("Gagal menulis ke file remote '{norm}': {e}"))
        })?;
        remote_file.shutdown().await.map_err(|e| {
            AppError::Message(format!("Gagal menutup file remote '{norm}': {e}"))
        })?;

        if let Some(perm) = existing_perm {
            let mut attrs = FileAttributes::empty();
            attrs.permissions = Some(perm);
            let _ = sess.sftp.set_metadata(&norm, attrs).await;
        }

        Ok(bytes.len() as u64)
    }

    pub fn cancel_transfer(&self, transfer_id: &str) -> AppResult<()> {
        if let Ok(guard) = self.transfers.lock() {
            if let Some(flag) = guard.get(transfer_id) {
                flag.store(true, Ordering::SeqCst);
            }
        }
        Ok(())
    }

    pub async fn upload(
        &self,
        sftp_session_id: &str,
        local_paths: Vec<String>,
        remote_dest_dir: String,
        on_event: Channel<SftpTransferEvent>,
    ) -> AppResult<String> {
        if local_paths.is_empty() {
            return Err(AppError::Message(
                "Tidak ada file lokal yang dipilih untuk di-upload".into(),
            ));
        }
        let sess = self.get_session(sftp_session_id).await?;
        let transfer_id = format!("xfer-{}", Uuid::new_v4());
        let cancel_flag = Arc::new(AtomicBool::new(false));

        {
            let mut guard = self
                .transfers
                .lock()
                .map_err(|_| AppError::Message("Transfer registry lock poisoned".into()))?;
            guard.insert(transfer_id.clone(), cancel_flag.clone());
        }

        let transfers_ref = self.transfers.clone();
        let tid = transfer_id.clone();

        tokio::spawn(async move {
            let outcome = Self::run_upload_task(
                &sess.sftp,
                &tid,
                local_paths,
                remote_dest_dir,
                &cancel_flag,
                &on_event,
            )
            .await;

            if let Ok(mut guard) = transfers_ref.lock() {
                guard.remove(&tid);
            }

            match outcome {
                Ok((files_total, bytes_total)) => {
                    let _ = on_event.send(SftpTransferEvent::Completed {
                        transfer_id: tid,
                        direction: "upload".into(),
                        files_total,
                        bytes_total,
                    });
                }
                Err(err) => {
                    let cancelled = cancel_flag.load(Ordering::SeqCst);
                    let _ = on_event.send(SftpTransferEvent::Failed {
                        transfer_id: tid,
                        direction: "upload".into(),
                        error: if cancelled {
                            "Transfer dibatalkan oleh pengguna".into()
                        } else {
                            err.to_string()
                        },
                        cancelled,
                    });
                }
            }
        });

        Ok(transfer_id)
    }

    pub async fn download(
        &self,
        sftp_session_id: &str,
        remote_paths: Vec<String>,
        local_dest_dir: String,
        on_event: Channel<SftpTransferEvent>,
    ) -> AppResult<String> {
        if remote_paths.is_empty() {
            return Err(AppError::Message(
                "Tidak ada file remote yang dipilih untuk di-download".into(),
            ));
        }
        let sess = self.get_session(sftp_session_id).await?;
        let transfer_id = format!("xfer-{}", Uuid::new_v4());
        let cancel_flag = Arc::new(AtomicBool::new(false));

        {
            let mut guard = self
                .transfers
                .lock()
                .map_err(|_| AppError::Message("Transfer registry lock poisoned".into()))?;
            guard.insert(transfer_id.clone(), cancel_flag.clone());
        }

        let transfers_ref = self.transfers.clone();
        let tid = transfer_id.clone();

        tokio::spawn(async move {
            let outcome = Self::run_download_task(
                &sess.sftp,
                &tid,
                remote_paths,
                local_dest_dir,
                &cancel_flag,
                &on_event,
            )
            .await;

            if let Ok(mut guard) = transfers_ref.lock() {
                guard.remove(&tid);
            }

            match outcome {
                Ok((files_total, bytes_total)) => {
                    let _ = on_event.send(SftpTransferEvent::Completed {
                        transfer_id: tid,
                        direction: "download".into(),
                        files_total,
                        bytes_total,
                    });
                }
                Err(err) => {
                    let cancelled = cancel_flag.load(Ordering::SeqCst);
                    let _ = on_event.send(SftpTransferEvent::Failed {
                        transfer_id: tid,
                        direction: "download".into(),
                        error: if cancelled {
                            "Transfer dibatalkan oleh pengguna".into()
                        } else {
                            err.to_string()
                        },
                        cancelled,
                    });
                }
            }
        });

        Ok(transfer_id)
    }

    async fn ensure_remote_dir(sftp: &SftpSession, remote_dir: &str) -> AppResult<()> {
        let norm = normalize_remote_path(remote_dir);
        if norm == "/" || norm == "." {
            return Ok(());
        }
        match sftp.metadata(&norm).await {
            Ok(meta) if meta.is_dir() => return Ok(()),
            _ => {}
        }
        sftp.create_dir(&norm)
            .await
            .map_err(|e| AppError::Message(format!("Gagal membuat folder remote '{norm}': {e}")))
    }

    async fn run_upload_task(
        sftp: &SftpSession,
        transfer_id: &str,
        local_paths: Vec<String>,
        remote_dest_dir: String,
        cancel_flag: &AtomicBool,
        on_event: &Channel<SftpTransferEvent>,
    ) -> AppResult<(usize, u64)> {
        let dest_base = normalize_remote_path(&remote_dest_dir);
        let mut remote_dirs_to_create: Vec<String> = Vec::new();
        let mut files: Vec<UploadPlanItem> = Vec::new();
        let mut bytes_total = 0u64;

        // BFS pre-scan of local files and directories (bounded depth, skips symlinks)
        let mut queue: VecDeque<(PathBuf, String, usize)> = VecDeque::new();

        for raw in local_paths {
            if cancel_flag.load(Ordering::SeqCst) {
                return Err(AppError::Message("Cancelled".into()));
            }
            let src = PathBuf::from(raw.trim());
            let file_name = src
                .file_name()
                .map(|n| n.to_string_lossy().into_owned())
                .ok_or_else(|| AppError::Message(format!("Path lokal tidak valid: '{}'", src.display())))?;
            let remote_target = join_remote_path(&dest_base, &file_name)?;
            queue.push_back((src, remote_target, 0));
        }

        while let Some((local_cur, remote_cur, depth)) = queue.pop_front() {
            if cancel_flag.load(Ordering::SeqCst) {
                return Err(AppError::Message("Cancelled".into()));
            }
            if depth > MAX_TRANSFER_DEPTH {
                return Err(AppError::Message(format!(
                    "Kedalaman folder melebihi batas maksimum ({MAX_TRANSFER_DEPTH} level)"
                )));
            }

            let sym_meta = tokio::fs::symlink_metadata(&local_cur).await.map_err(|e| {
                AppError::Message(format!("Gagal membaca '{}': {e}", local_cur.display()))
            })?;
            let ft = sym_meta.file_type();
            if ft.is_symlink() {
                // Skip symlinks during recursive transfer to avoid cycles
                continue;
            } else if ft.is_dir() {
                remote_dirs_to_create.push(remote_cur.clone());
                let mut rd = tokio::fs::read_dir(&local_cur).await.map_err(|e| {
                    AppError::Message(format!(
                        "Gagal membaca folder lokal '{}': {e}",
                        local_cur.display()
                    ))
                })?;
                while let Some(child) = rd
                    .next_entry()
                    .await
                    .map_err(|e| AppError::Message(format!("Gagal membaca entry lokal: {e}")))?
                {
                    let cname = child.file_name().to_string_lossy().into_owned();
                    if cname == "." || cname == ".." {
                        continue;
                    }
                    let next_remote = join_remote_path(&remote_cur, &cname)?;
                    queue.push_back((child.path(), next_remote, depth + 1));
                }
            } else if ft.is_file() {
                let len = sym_meta.len();
                bytes_total = bytes_total.saturating_add(len);
                let display_name = local_cur
                    .file_name()
                    .map(|n| n.to_string_lossy().into_owned())
                    .unwrap_or_else(|| remote_cur.clone());
                files.push(UploadPlanItem {
                    local_path: local_cur,
                    remote_path: remote_cur,
                    display_name,
                    size: len,
                });
            }
        }

        for dir in &remote_dirs_to_create {
            if cancel_flag.load(Ordering::SeqCst) {
                return Err(AppError::Message("Cancelled".into()));
            }
            Self::ensure_remote_dir(sftp, dir).await?;
        }

        let files_total = files.len();
        let mut bytes_done = 0u64;
        let mut buf = vec![0u8; TRANSFER_CHUNK_BYTES];
        let mut last_emit = Instant::now();

        for (idx, item) in files.iter().enumerate() {
            if cancel_flag.load(Ordering::SeqCst) {
                return Err(AppError::Message("Cancelled".into()));
            }

            let _ = on_event.send(SftpTransferEvent::Progress {
                transfer_id: transfer_id.to_string(),
                direction: "upload".into(),
                current_file: item.display_name.clone(),
                bytes_done,
                bytes_total,
                files_done: idx,
                files_total,
            });

            let mut local_file = tokio::fs::File::open(&item.local_path).await.map_err(|e| {
                AppError::Message(format!(
                    "Gagal membuka file lokal '{}': {e}",
                    item.local_path.display()
                ))
            })?;

            let mut remote_file = sftp.create(&item.remote_path).await.map_err(|e| {
                AppError::Message(format!(
                    "Gagal membuat file remote '{}': {e}",
                    item.remote_path
                ))
            })?;

            loop {
                if cancel_flag.load(Ordering::SeqCst) {
                    let _ = remote_file.shutdown().await;
                    return Err(AppError::Message("Cancelled".into()));
                }
                let n = local_file.read(&mut buf).await.map_err(|e| {
                    AppError::Message(format!(
                        "Gagal membaca file lokal '{}': {e}",
                        item.local_path.display()
                    ))
                })?;
                if n == 0 {
                    break;
                }
                remote_file.write_all(&buf[..n]).await.map_err(|e| {
                    AppError::Message(format!(
                        "Gagal menulis ke server SFTP '{}': {e}",
                        item.remote_path
                    ))
                })?;
                bytes_done = bytes_done.saturating_add(n as u64);

                if last_emit.elapsed().as_millis() >= PROGRESS_THROTTLE_MS {
                    last_emit = Instant::now();
                    let _ = on_event.send(SftpTransferEvent::Progress {
                        transfer_id: transfer_id.to_string(),
                        direction: "upload".into(),
                        current_file: item.display_name.clone(),
                        bytes_done,
                        bytes_total: bytes_total.max(bytes_done),
                        files_done: idx,
                        files_total,
                    });
                }
            }

            remote_file.shutdown().await.map_err(|e| {
                AppError::Message(format!(
                    "Gagal menutup file remote '{}': {e}",
                    item.remote_path
                ))
            })?;

            let _ = item.size;
        }

        let _ = on_event.send(SftpTransferEvent::Progress {
            transfer_id: transfer_id.to_string(),
            direction: "upload".into(),
            current_file: files
                .last()
                .map(|f| f.display_name.clone())
                .unwrap_or_default(),
            bytes_done,
            bytes_total: bytes_total.max(bytes_done),
            files_done: files_total,
            files_total,
        });

        Ok((files_total, bytes_done))
    }

    async fn run_download_task(
        sftp: &SftpSession,
        transfer_id: &str,
        remote_paths: Vec<String>,
        local_dest_dir: String,
        cancel_flag: &AtomicBool,
        on_event: &Channel<SftpTransferEvent>,
    ) -> AppResult<(usize, u64)> {
        let dest_root = tokio::fs::canonicalize(local_dest_dir.trim())
            .await
            .map_err(|e| {
                AppError::Message(format!(
                    "Folder tujuan lokal '{}' tidak valid: {e}",
                    local_dest_dir
                ))
            })?;

        let mut local_dirs_to_create: Vec<PathBuf> = Vec::new();
        let mut files: Vec<DownloadPlanItem> = Vec::new();
        let mut bytes_total = 0u64;

        let mut queue: VecDeque<(String, PathBuf, usize)> = VecDeque::new();

        for raw in remote_paths {
            if cancel_flag.load(Ordering::SeqCst) {
                return Err(AppError::Message("Cancelled".into()));
            }
            let norm_remote = normalize_remote_path(&raw);
            let raw_name = Path::new(&norm_remote)
                .file_name()
                .map(|n| n.to_string_lossy().into_owned())
                .ok_or_else(|| {
                    AppError::Message(format!("Path remote tidak valid: '{norm_remote}'"))
                })?;
            validate_safe_entry_name(&raw_name)?;
            let target_local = dest_root.join(&raw_name);
            queue.push_back((norm_remote, target_local, 0));
        }

        while let Some((remote_cur, local_cur, depth)) = queue.pop_front() {
            if cancel_flag.load(Ordering::SeqCst) {
                return Err(AppError::Message("Cancelled".into()));
            }
            if depth > MAX_TRANSFER_DEPTH {
                return Err(AppError::Message(format!(
                    "Kedalaman folder remote melebihi batas maksimum ({MAX_TRANSFER_DEPTH} level)"
                )));
            }
            if !local_cur.starts_with(&dest_root) {
                return Err(AppError::Message(
                    "Path tujuan keluar dari direktori lokal yang dipilih (ditolak demi keamanan)"
                        .into(),
                ));
            }

            let lmeta = sftp.symlink_metadata(&remote_cur).await.map_err(|e| {
                AppError::Message(format!("Gagal membaca metadata remote '{remote_cur}': {e}"))
            })?;
            let ft = lmeta.file_type();
            if ft.is_symlink() {
                // Skip symlinks during recursive download to prevent loops & path escapes
                continue;
            } else if ft.is_dir() {
                local_dirs_to_create.push(local_cur.clone());
                let rd = sftp.read_dir(&remote_cur).await.map_err(|e| {
                    AppError::Message(format!(
                        "Gagal membaca folder remote '{remote_cur}': {e}"
                    ))
                })?;
                for child in rd {
                    let cname = child.file_name();
                    if cname.is_empty() || cname == "." || cname == ".." {
                        continue;
                    }
                    validate_safe_entry_name(&cname)?;
                    let next_remote = join_remote_path(&remote_cur, &cname)?;
                    let next_local = local_cur.join(&cname);
                    queue.push_back((next_remote, next_local, depth + 1));
                }
            } else {
                let len = lmeta.size.unwrap_or(0);
                bytes_total = bytes_total.saturating_add(len);
                let display_name = local_cur
                    .file_name()
                    .map(|n| n.to_string_lossy().into_owned())
                    .unwrap_or_else(|| remote_cur.clone());
                files.push(DownloadPlanItem {
                    remote_path: remote_cur,
                    local_path: local_cur,
                    display_name,
                    size: len,
                });
            }
        }

        for dir in &local_dirs_to_create {
            if cancel_flag.load(Ordering::SeqCst) {
                return Err(AppError::Message("Cancelled".into()));
            }
            if !dir.starts_with(&dest_root) {
                return Err(AppError::Message(
                    "Path folder keluar dari direktori tujuan".into(),
                ));
            }
            tokio::fs::create_dir_all(dir).await.map_err(|e| {
                AppError::Message(format!(
                    "Gagal membuat folder lokal '{}': {e}",
                    dir.display()
                ))
            })?;
        }

        let files_total = files.len();
        let mut bytes_done = 0u64;
        let mut buf = vec![0u8; TRANSFER_CHUNK_BYTES];
        let mut last_emit = Instant::now();

        for (idx, item) in files.iter().enumerate() {
            if cancel_flag.load(Ordering::SeqCst) {
                return Err(AppError::Message("Cancelled".into()));
            }
            if !item.local_path.starts_with(&dest_root) {
                return Err(AppError::Message(
                    "Path file keluar dari direktori tujuan".into(),
                ));
            }

            if let Some(parent) = item.local_path.parent() {
                if parent.starts_with(&dest_root) {
                    tokio::fs::create_dir_all(parent).await.ok();
                }
            }

            let _ = on_event.send(SftpTransferEvent::Progress {
                transfer_id: transfer_id.to_string(),
                direction: "download".into(),
                current_file: item.display_name.clone(),
                bytes_done,
                bytes_total,
                files_done: idx,
                files_total,
            });

            let mut remote_file = sftp.open(&item.remote_path).await.map_err(|e| {
                AppError::Message(format!(
                    "Gagal membuka file remote '{}': {e}",
                    item.remote_path
                ))
            })?;

            let mut local_file = tokio::fs::File::create(&item.local_path)
                .await
                .map_err(|e| {
                    AppError::Message(format!(
                        "Gagal membuat file lokal '{}': {e}",
                        item.local_path.display()
                    ))
                })?;

            loop {
                if cancel_flag.load(Ordering::SeqCst) {
                    drop(local_file);
                    let _ = tokio::fs::remove_file(&item.local_path).await;
                    return Err(AppError::Message("Cancelled".into()));
                }
                let n = remote_file.read(&mut buf).await.map_err(|e| {
                    AppError::Message(format!(
                        "Gagal membaca stream SFTP '{}': {e}",
                        item.remote_path
                    ))
                })?;
                if n == 0 {
                    break;
                }
                local_file.write_all(&buf[..n]).await.map_err(|e| {
                    AppError::Message(format!(
                        "Gagal menulis file lokal '{}': {e}",
                        item.local_path.display()
                    ))
                })?;
                bytes_done = bytes_done.saturating_add(n as u64);

                if last_emit.elapsed().as_millis() >= PROGRESS_THROTTLE_MS {
                    last_emit = Instant::now();
                    let _ = on_event.send(SftpTransferEvent::Progress {
                        transfer_id: transfer_id.to_string(),
                        direction: "download".into(),
                        current_file: item.display_name.clone(),
                        bytes_done,
                        bytes_total: bytes_total.max(bytes_done),
                        files_done: idx,
                        files_total,
                    });
                }
            }

            local_file.flush().await.ok();
            let _ = remote_file.shutdown().await;
            let _ = item.size;
        }

        let _ = on_event.send(SftpTransferEvent::Progress {
            transfer_id: transfer_id.to_string(),
            direction: "download".into(),
            current_file: files
                .last()
                .map(|f| f.display_name.clone())
                .unwrap_or_default(),
            bytes_done,
            bytes_total: bytes_total.max(bytes_done),
            files_done: files_total,
            files_total,
        });

        Ok((files_total, bytes_done))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn formats_unix_permissions_octal_and_rwx() {
        assert_eq!(
            format_unix_permissions(0o40755, "dir"),
            ("0755".to_string(), "drwxr-xr-x".to_string())
        );
        assert_eq!(
            format_unix_permissions(0o100644, "file"),
            ("0644".to_string(), "-rw-r--r--".to_string())
        );
        assert_eq!(
            format_unix_permissions(0o120777, "symlink"),
            ("0777".to_string(), "lrwxrwxrwx".to_string())
        );
        assert_eq!(
            format_unix_permissions(0o100600, "file"),
            ("0600".to_string(), "-rw-------".to_string())
        );
    }

    #[test]
    fn normalizes_posix_remote_paths_safely() {
        assert_eq!(normalize_remote_path(""), "/");
        assert_eq!(normalize_remote_path("/var/www/../log/./nginx/"), "/var/log/nginx");
        assert_eq!(normalize_remote_path("/../../etc/ssh"), "/etc/ssh");
        assert_eq!(join_remote_path("/", "etc").unwrap(), "/etc");
        assert_eq!(
            join_remote_path("/var/www", "index.html").unwrap(),
            "/var/www/index.html"
        );
    }

    #[test]
    fn rejects_traversal_and_unsafe_entry_names() {
        assert!(validate_safe_entry_name("..").is_err());
        assert!(validate_safe_entry_name(".").is_err());
        assert!(validate_safe_entry_name("").is_err());
        assert!(validate_safe_entry_name("../passwd").is_err());
        assert!(validate_safe_entry_name("sub/file.txt").is_err());
        assert!(validate_safe_entry_name("sub\\file.txt").is_err());
        assert!(validate_safe_entry_name("bad\0name").is_err());
        assert_eq!(validate_safe_entry_name(".env.production").unwrap(), ".env.production");
        assert!(join_remote_path("/srv/app", "../outside").is_err());
    }

    #[test]
    fn serializes_sftp_transfer_event_matching_frontend_contract() {
        let ev = SftpTransferEvent::Progress {
            transfer_id: "xfer-123".into(),
            direction: "upload".into(),
            current_file: "app.tar.gz".into(),
            bytes_done: 65536,
            bytes_total: 131072,
            files_done: 0,
            files_total: 1,
        };
        let json = serde_json::to_value(&ev).unwrap();
        assert_eq!(json["event"], "progress");
        assert_eq!(json["transfer_id"], "xfer-123");
        assert_eq!(json["current_file"], "app.tar.gz");
        assert_eq!(json["bytes_done"], 65536);
        assert_eq!(json["bytes_total"], 131072);
    }

    #[test]
    fn quick_edit_decoder_accepts_utf8_and_rejects_binary_or_oversized() {
        let valid = decode_quick_edit_text(b"PORT=8080\nNODE_ENV=production\n".to_vec(), "/srv/.env")
            .unwrap();
        assert_eq!(valid.path, "/srv/.env");
        assert!(valid.content.contains("PORT=8080"));

        // Reject binary payload containing NUL bytes
        let binary = vec![0x7f, b'E', b'L', b'F', 0x00, 0x01, 0x02];
        assert!(decode_quick_edit_text(binary, "/usr/bin/ls").is_err());

        // Reject payload > 2 MiB
        let oversized = vec![b'a'; (MAX_QUICK_EDIT_BYTES as usize) + 1];
        assert!(decode_quick_edit_text(oversized, "/var/log/huge.log").is_err());
    }

    #[test]
    fn validates_chmod_mode_bounds() {
        assert_eq!(validate_chmod_mode(0o755).unwrap(), 0o755);
        assert_eq!(validate_chmod_mode(0o4755).unwrap(), 0o4755);
        assert!(validate_chmod_mode(0o10000).is_err());
    }
}
