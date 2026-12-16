use std::collections::HashMap;
use std::fs::{self, OpenOptions};
use std::io::Write;
#[cfg(unix)]
use std::os::unix::fs::OpenOptionsExt;
use std::path::Path;
use std::process::Command;

use base64::{engine::general_purpose::STANDARD as B64, Engine};
use chrono::Utc;
use serde::{Deserialize, Serialize};
use zeroize::Zeroizing;

use crate::config_import;
use crate::error::{AppError, AppResult};
use crate::models::{Group, GroupInput, HostInput, Snippet, SnippetInput, SshKeyInput};
use crate::vault::{crypto, VaultManager};

const BACKUP_FORMAT: &str = "ordina-ssh-backup";
const BACKUP_VERSION: u32 = 1;
const BACKUP_AAD: &[u8] = b"ordina-ssh-backup:v1";
const MAX_BACKUP_BYTES: usize = 20 * 1024 * 1024;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ExportOptions {
    pub include_credentials: bool,
    pub include_snippets: bool,
    pub include_settings: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct ExportedSshKey {
    id: String,
    name: String,
    source_path: Option<String>,
    private_key: Option<String>,
    passphrase: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct ExportedHost {
    group_id: Option<String>,
    label: String,
    hostname: String,
    port: u16,
    username: String,
    auth_type: String,
    password: Option<String>,
    key_id: Option<String>,
    tags: Vec<String>,
    color: String,
    keepalive_secs: u64,
    startup_command: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct BackupPayload {
    groups: Vec<Group>,
    ssh_keys: Vec<ExportedSshKey>,
    hosts: Vec<ExportedHost>,
    snippets: Vec<Snippet>,
    settings: Vec<(String, String)>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct BackupKdf {
    algorithm: String,
    m_cost: u32,
    t_cost: u32,
    p_cost: u32,
    salt_b64: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct EncryptedBackupEnvelope {
    format: String,
    version: u32,
    exported_at: String,
    kdf: BackupKdf,
    ciphertext: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ImportSummary {
    pub groups_added: usize,
    pub keys_added: usize,
    pub hosts_added: usize,
    pub hosts_skipped: usize,
    pub snippets_added: usize,
    pub settings_restored: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PickedBackupFile {
    pub path: String,
    pub filename: String,
    pub format: String, // "ordina" | "openssh"
}

pub fn build_encrypted_backup(
    vault: &VaultManager,
    passphrase: &str,
    opts: ExportOptions,
) -> AppResult<String> {
    vault.ensure_unlocked()?;
    crypto::validate_master_password(passphrase)?;

    let groups = vault.list_groups()?;
    let hosts_raw = vault.list_hosts()?;

    let ssh_keys = if opts.include_credentials {
        vault
            .list_ssh_keys_with_secrets()?
            .into_iter()
            .map(|(k, pk, pp)| ExportedSshKey {
                id: k.id,
                name: k.name,
                source_path: k.source_path,
                private_key: pk.map(|z| z.to_string()),
                passphrase: pp.map(|z| z.to_string()),
            })
            .collect()
    } else {
        vec![]
    };

    let mut hosts = Vec::with_capacity(hosts_raw.len());
    for h in hosts_raw {
        let (password, key_id, auth_type) = if opts.include_credentials {
            let secrets = vault.get_host_secrets(&h.id)?;
            (
                secrets.password.map(|z| z.to_string()),
                h.key_id,
                h.auth_type,
            )
        } else {
            let safe_auth = if h.auth_type == "key" {
                "agent".to_string()
            } else {
                h.auth_type
            };
            (None, None, safe_auth)
        };
        hosts.push(ExportedHost {
            group_id: h.group_id,
            label: h.label,
            hostname: h.hostname,
            port: h.port,
            username: h.username,
            auth_type,
            password,
            key_id,
            tags: h.tags,
            color: h.color,
            keepalive_secs: h.keepalive_secs,
            startup_command: h.startup_command,
        });
    }

    let snippets = if opts.include_snippets {
        vault.list_snippets()?
    } else {
        vec![]
    };

    let settings = if opts.include_settings {
        vault.list_all_settings()?
    } else {
        vec![]
    };

    let payload = BackupPayload {
        groups,
        ssh_keys,
        hosts,
        snippets,
        settings,
    };

    let payload_json = Zeroizing::new(serde_json::to_string(&payload)?);
    let salt = crypto::generate_random_bytes::<16>();
    let kdf_cfg = crypto::Argon2Config::default();
    let derived_key = crypto::derive_key_from_password(passphrase, &salt, Some(kdf_cfg))?;
    let ciphertext = crypto::encrypt_string_with_aad(&derived_key, &payload_json, BACKUP_AAD)?;

    let envelope = EncryptedBackupEnvelope {
        format: BACKUP_FORMAT.to_string(),
        version: BACKUP_VERSION,
        exported_at: Utc::now().to_rfc3339(),
        kdf: BackupKdf {
            algorithm: "argon2id".to_string(),
            m_cost: kdf_cfg.m_cost,
            t_cost: kdf_cfg.t_cost,
            p_cost: kdf_cfg.p_cost,
            salt_b64: B64.encode(salt),
        },
        ciphertext,
    };

    Ok(serde_json::to_string_pretty(&envelope)?)
}

pub fn import_encrypted_backup(
    vault: &VaultManager,
    content: &str,
    passphrase: &str,
) -> AppResult<ImportSummary> {
    vault.ensure_unlocked()?;
    if content.len() > MAX_BACKUP_BYTES {
        return Err(AppError::Message("Backup file exceeds 20 MiB limit".into()));
    }

    let envelope: EncryptedBackupEnvelope = serde_json::from_str(content)
        .map_err(|_| AppError::Message("Invalid Ordina SSH backup file format".into()))?;
    if envelope.format != BACKUP_FORMAT || envelope.version != BACKUP_VERSION {
        return Err(AppError::Message(format!(
            "Unsupported backup format or version ({} v{})",
            envelope.format, envelope.version
        )));
    }
    if envelope.kdf.algorithm != "argon2id" {
        return Err(AppError::Message("Unsupported backup KDF algorithm".into()));
    }

    let salt = B64
        .decode(&envelope.kdf.salt_b64)
        .map_err(|_| AppError::Message("Corrupted backup salt".into()))?;
    let kdf_cfg = crypto::Argon2Config {
        m_cost: envelope.kdf.m_cost.clamp(8_192, 524_288),
        t_cost: envelope.kdf.t_cost.clamp(1, 20),
        p_cost: envelope.kdf.p_cost.clamp(1, 16),
    };
    let derived_key = crypto::derive_key_from_password(passphrase, &salt, Some(kdf_cfg))?;
    let decrypted =
        crypto::decrypt_string_with_aad(&derived_key, &envelope.ciphertext, BACKUP_AAD, false)
            .map_err(|_| {
                AppError::Message("Passphrase backup salah atau file backup rusak".into())
            })?;

    let payload: BackupPayload = serde_json::from_str(&decrypted)
        .map_err(|_| AppError::Message("Corrupted backup payload JSON".into()))?;

    let mut summary = ImportSummary {
        groups_added: 0,
        keys_added: 0,
        hosts_added: 0,
        hosts_skipped: 0,
        snippets_added: 0,
        settings_restored: false,
    };

    // 1. Merge groups by case-insensitive name
    let existing_groups = vault.list_groups()?;
    let mut group_name_to_id: HashMap<String, String> = existing_groups
        .into_iter()
        .map(|g| (g.name.to_lowercase(), g.id))
        .collect();
    let mut group_id_map: HashMap<String, String> = HashMap::new();

    for g in payload.groups {
        let key = g.name.trim().to_lowercase();
        if let Some(existing_id) = group_name_to_id.get(&key) {
            group_id_map.insert(g.id, existing_id.clone());
        } else {
            let saved = vault.save_group(GroupInput {
                id: None,
                name: g.name,
                parent_id: None,
                color: g.color,
                sort_order: Some(g.sort_order),
            })?;
            group_name_to_id.insert(key, saved.id.clone());
            group_id_map.insert(g.id, saved.id);
            summary.groups_added += 1;
        }
    }

    // 2. Merge SSH keys by case-insensitive name
    let existing_keys = vault.list_ssh_keys()?;
    let mut key_name_to_id: HashMap<String, String> = existing_keys
        .into_iter()
        .map(|k| (k.name.to_lowercase(), k.id))
        .collect();
    let mut key_id_map: HashMap<String, String> = HashMap::new();

    for k in payload.ssh_keys {
        let name_key = k.name.trim().to_lowercase();
        if let Some(existing_id) = key_name_to_id.get(&name_key) {
            key_id_map.insert(k.id, existing_id.clone());
        } else if k.private_key.as_deref().is_some_and(|s| !s.trim().is_empty())
            || k.source_path.as_deref().is_some_and(|p| Path::new(p).is_file())
        {
            if let Ok(saved) = vault.save_ssh_key(SshKeyInput {
                id: None,
                name: k.name,
                private_key: k.private_key,
                passphrase: k.passphrase,
                source_path: k.source_path,
            }) {
                key_name_to_id.insert(name_key, saved.id.clone());
                key_id_map.insert(k.id, saved.id);
                summary.keys_added += 1;
            }
        }
    }

    // 3. Merge hosts (deduplicate by label + hostname + port + username)
    let existing_hosts = vault.list_hosts()?;
    let mut existing_host_sigs: Vec<(String, String, u16, String)> = existing_hosts
        .into_iter()
        .map(|h| {
            (
                h.label.to_lowercase(),
                h.hostname.to_lowercase(),
                h.port,
                h.username.to_lowercase(),
            )
        })
        .collect();

    for h in payload.hosts {
        let sig = (
            h.label.trim().to_lowercase(),
            h.hostname.trim().to_lowercase(),
            h.port,
            h.username.trim().to_lowercase(),
        );
        if existing_host_sigs.contains(&sig) {
            summary.hosts_skipped += 1;
            continue;
        }
        let mapped_group = h
            .group_id
            .as_ref()
            .and_then(|gid| group_id_map.get(gid))
            .cloned();
        let mapped_key = h
            .key_id
            .as_ref()
            .and_then(|kid| key_id_map.get(kid))
            .cloned();
        let final_auth = if h.auth_type == "key" && mapped_key.is_none() {
            "agent".to_string()
        } else {
            h.auth_type
        };

        vault.save_host(HostInput {
            id: None,
            group_id: mapped_group,
            label: h.label,
            hostname: h.hostname,
            port: h.port,
            username: h.username,
            auth_type: final_auth,
            password: h.password,
            key_id: mapped_key,
            tags: h.tags,
            color: h.color,
            keepalive_secs: h.keepalive_secs,
            startup_command: h.startup_command,
        })?;
        existing_host_sigs.push(sig);
        summary.hosts_added += 1;
    }

    // 4. Merge snippets (deduplicate by name + command)
    let existing_snippets = vault.list_snippets()?;
    let mut existing_snip_sigs: Vec<(String, String)> = existing_snippets
        .into_iter()
        .map(|s| (s.name.to_lowercase(), s.command))
        .collect();

    for s in payload.snippets {
        let sig = (s.name.trim().to_lowercase(), s.command.clone());
        if existing_snip_sigs.contains(&sig) {
            continue;
        }
        vault.save_snippet(SnippetInput {
            id: None,
            name: s.name,
            command: s.command,
            description: s.description,
            folder: s.folder,
            tags: s.tags,
            auto_execute: s.auto_execute,
        })?;
        existing_snip_sigs.push(sig);
        summary.snippets_added += 1;
    }

    // 5. Restore settings
    for (k, v) in payload.settings {
        if vault.set_setting(&k, &v).is_ok() {
            summary.settings_restored = true;
        }
    }

    Ok(summary)
}

fn sanitize_ssh_token(s: &str) -> String {
    s.replace(['\r', '\n', '\0'], " ").trim().to_string()
}

fn format_ssh_alias(label: &str, fallback_host: &str) -> String {
    let cleaned: String = sanitize_ssh_token(label)
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.') {
                c
            } else {
                '-'
            }
        })
        .collect();
    let trimmed = cleaned.trim_matches('-');
    if trimmed.is_empty() {
        sanitize_ssh_token(fallback_host)
    } else {
        trimmed.to_string()
    }
}

pub fn generate_openssh_config(vault: &VaultManager) -> AppResult<String> {
    vault.ensure_unlocked()?;
    let hosts = vault.list_hosts()?;
    let keys = vault.list_ssh_keys()?;
    let key_paths: HashMap<String, String> = keys
        .into_iter()
        .filter_map(|k| k.source_path.map(|p| (k.id, p)))
        .collect();

    let mut out = String::new();
    out.push_str("# Exported from Ordina SSH (passwords and private keys are never included)\n");
    out.push_str(&format!("# Generated: {}\n\n", Utc::now().format("%Y-%m-%d %H:%M:%S UTC")));

    for h in hosts {
        let alias = format_ssh_alias(&h.label, &h.hostname);
        let hostname = sanitize_ssh_token(&h.hostname);
        let username = sanitize_ssh_token(&h.username);

        out.push_str(&format!("Host {alias}\n"));
        out.push_str(&format!("    HostName {hostname}\n"));
        out.push_str(&format!("    User {username}\n"));
        if h.port != 22 {
            out.push_str(&format!("    Port {}\n", h.port));
        }
        if h.keepalive_secs > 0 {
            out.push_str(&format!("    ServerAliveInterval {}\n", h.keepalive_secs));
        }
        if h.auth_type == "key" {
            if let Some(path) = h.key_id.as_ref().and_then(|kid| key_paths.get(kid)) {
                let clean_path = sanitize_ssh_token(path);
                if clean_path.contains(' ') {
                    out.push_str(&format!("    IdentityFile \"{clean_path}\"\n"));
                } else {
                    out.push_str(&format!("    IdentityFile {clean_path}\n"));
                }
            }
        }
        out.push('\n');
    }

    Ok(out)
}

pub fn import_openssh_config_content(
    vault: &VaultManager,
    content: &str,
) -> AppResult<ImportSummary> {
    vault.ensure_unlocked()?;
    if content.len() > MAX_BACKUP_BYTES {
        return Err(AppError::Message("Config file exceeds 20 MiB limit".into()));
    }

    let discovered = config_import::parse_ssh_config_str(content);
    let mut summary = ImportSummary {
        groups_added: 0,
        keys_added: 0,
        hosts_added: 0,
        hosts_skipped: 0,
        snippets_added: 0,
        settings_restored: false,
    };

    let mut key_path_to_id: HashMap<String, String> = vault
        .list_ssh_keys()?
        .into_iter()
        .filter_map(|k| k.source_path.map(|p| (p, k.id)))
        .collect();

    let mut existing_host_sigs: Vec<(String, String, u16, String)> = vault
        .list_hosts()?
        .into_iter()
        .map(|h| {
            (
                h.label.to_lowercase(),
                h.hostname.to_lowercase(),
                h.port,
                h.username.to_lowercase(),
            )
        })
        .collect();

    for h in discovered {
        let sig = (
            h.alias.trim().to_lowercase(),
            h.hostname.trim().to_lowercase(),
            h.port,
            h.username.trim().to_lowercase(),
        );
        if existing_host_sigs.contains(&sig) {
            summary.hosts_skipped += 1;
            continue;
        }

        let mut key_id: Option<String> = None;
        let mut auth_type = "agent".to_string();

        if let Some(ref id_path) = h.identity_file {
            if let Some(existing) = key_path_to_id.get(id_path) {
                key_id = Some(existing.clone());
                auth_type = "key".to_string();
            } else if Path::new(id_path).is_file() {
                let key_name = Path::new(id_path)
                    .file_name()
                    .and_then(|s| s.to_str())
                    .unwrap_or("Imported Key")
                    .to_string();
                if let Ok(saved_key) = vault.save_ssh_key(SshKeyInput {
                    id: None,
                    name: key_name,
                    private_key: None,
                    passphrase: None,
                    source_path: Some(id_path.clone()),
                }) {
                    key_path_to_id.insert(id_path.clone(), saved_key.id.clone());
                    key_id = Some(saved_key.id);
                    auth_type = "key".to_string();
                    summary.keys_added += 1;
                }
            }
        }

        vault.save_host(HostInput {
            id: None,
            group_id: None,
            label: h.alias,
            hostname: h.hostname,
            port: h.port,
            username: h.username,
            auth_type,
            password: None,
            key_id,
            tags: vec!["ssh-config".into()],
            color: "#4F46E5".into(),
            keepalive_secs: 30,
            startup_command: String::new(),
        })?;
        existing_host_sigs.push(sig);
        summary.hosts_added += 1;
    }

    Ok(summary)
}

pub fn detect_backup_format(content: &str) -> &'static str {
    if let Ok(v) = serde_json::from_str::<serde_json::Value>(content) {
        if v.get("format").and_then(|f| f.as_str()) == Some(BACKUP_FORMAT) {
            return "ordina";
        }
    }
    "openssh"
}

pub fn save_file_with_dialog(
    default_filename: &str,
    kdialog_filter: &str,
    content: &str,
    sensitive: bool,
) -> AppResult<Option<String>> {
    let default_dir = dirs::download_dir()
        .or_else(dirs::home_dir)
        .unwrap_or_else(|| std::path::PathBuf::from("."));
    let default_dir_str = default_dir.to_string_lossy().to_string();
    let default_path = default_dir.join(default_filename);
    let default_str = default_path.to_string_lossy().to_string();

    #[cfg(target_os = "macos")]
    let chosen_path = {
        let _ = (kdialog_filter, &default_str);
        let output = Command::new("/usr/bin/osascript")
            .args([
                "-e",
                "on run argv",
                "-e",
                "POSIX path of (choose file name with prompt \"Export Ordina SSH\" default name (item 1 of argv) default location (POSIX file (item 2 of argv)))",
                "-e",
                "end run",
                "--",
                default_filename,
                &default_dir_str,
            ])
            .output()
            .map_err(|e| AppError::Message(format!("Failed opening macOS save dialog: {e}")))?;
        if !output.status.success() {
            return Ok(None);
        }
        String::from_utf8_lossy(&output.stdout).trim().to_string()
    };

    #[cfg(not(target_os = "macos"))]
    let chosen_path = {
        let _ = &default_dir_str;
        if Path::new("/usr/bin/kdialog").is_file() {
            let output = Command::new("/usr/bin/kdialog")
                .args([
                    "--getsavefilename",
                    &default_str,
                    kdialog_filter,
                    "--title",
                    "Export Ordina SSH",
                ])
                .output()
                .map_err(|e| AppError::Message(format!("Failed opening save dialog: {e}")))?;
            if !output.status.success() {
                return Ok(None);
            }
            String::from_utf8_lossy(&output.stdout).trim().to_string()
        } else if Path::new("/usr/bin/zenity").is_file() {
            let output = Command::new("/usr/bin/zenity")
                .args([
                    "--file-selection",
                    "--save",
                    "--confirm-overwrite",
                    "--title=Export Ordina SSH",
                    &format!("--filename={default_str}"),
                ])
                .output()
                .map_err(|e| AppError::Message(format!("Failed opening save dialog: {e}")))?;
            if !output.status.success() {
                return Ok(None);
            }
            String::from_utf8_lossy(&output.stdout).trim().to_string()
        } else {
            default_str
        }
    };

    if chosen_path.is_empty() {
        return Ok(None);
    }

    let mut opts = OpenOptions::new();
    opts.write(true).create(true).truncate(true);
    #[cfg(unix)]
    opts.mode(if sensitive { 0o600 } else { 0o644 });

    let mut file = opts
        .open(&chosen_path)
        .map_err(|e| AppError::Message(format!("Failed writing file '{chosen_path}': {e}")))?;
    file.write_all(content.as_bytes())?;
    file.sync_all()?;

    Ok(Some(chosen_path))
}

pub fn pick_backup_file_with_dialog() -> AppResult<Option<PickedBackupFile>> {
    let default_dir = dirs::download_dir()
        .or_else(dirs::home_dir)
        .unwrap_or_else(|| std::path::PathBuf::from("."));
    let default_str = default_dir.to_string_lossy().to_string();

    #[cfg(target_os = "macos")]
    let chosen_path = {
        let output = Command::new("/usr/bin/osascript")
            .args([
                "-e",
                "on run argv",
                "-e",
                "POSIX path of (choose file with prompt \"Import Ordina SSH Backup / Config\" default location (POSIX file (item 1 of argv)))",
                "-e",
                "end run",
                "--",
                &default_str,
            ])
            .output()
            .map_err(|e| AppError::Message(format!("Failed opening macOS file picker: {e}")))?;
        if !output.status.success() {
            return Ok(None);
        }
        String::from_utf8_lossy(&output.stdout).trim().to_string()
    };

    #[cfg(not(target_os = "macos"))]
    let chosen_path = if Path::new("/usr/bin/kdialog").is_file() {
        let output = Command::new("/usr/bin/kdialog")
            .args([
                "--getopenfilename",
                &default_str,
                "*.ordina *.sshconfig *.json * | Ordina Backup / OpenSSH Config",
                "--title",
                "Import Ordina SSH Backup / Config",
            ])
            .output()
            .map_err(|e| AppError::Message(format!("Failed opening file picker: {e}")))?;
        if !output.status.success() {
            return Ok(None);
        }
        String::from_utf8_lossy(&output.stdout).trim().to_string()
    } else if Path::new("/usr/bin/zenity").is_file() {
        let output = Command::new("/usr/bin/zenity")
            .args([
                "--file-selection",
                "--title=Import Ordina SSH Backup / Config",
                &format!("--filename={default_str}/"),
            ])
            .output()
            .map_err(|e| AppError::Message(format!("Failed opening file picker: {e}")))?;
        if !output.status.success() {
            return Ok(None);
        }
        String::from_utf8_lossy(&output.stdout).trim().to_string()
    } else {
        return Err(AppError::Message(
            "System file picker (kdialog/zenity) not found".into(),
        ));
    };

    if chosen_path.is_empty() {
        return Ok(None);
    }

    let filename = Path::new(&chosen_path)
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("backup.ordina")
        .to_string();

    let preview_content = read_backup_file(&chosen_path)?;
    let format = detect_backup_format(&preview_content).to_string();

    Ok(Some(PickedBackupFile {
        path: chosen_path,
        filename,
        format,
    }))
}

pub fn read_backup_file(path: &str) -> AppResult<String> {
    let meta = fs::metadata(path)
        .map_err(|e| AppError::Message(format!("Could not read backup file: {e}")))?;
    if meta.len() as usize > MAX_BACKUP_BYTES {
        return Err(AppError::Message("Backup file exceeds 20 MiB limit".into()));
    }
    fs::read_to_string(path)
        .map_err(|e| AppError::Message(format!("Could not read backup file: {e}")))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sanitizes_openssh_aliases() {
        assert_eq!(format_ssh_alias("Prod API (SG)", "10.0.0.1"), "Prod-API--SG");
        assert_eq!(format_ssh_alias("  \n\r ", "10.0.0.1"), "10.0.0.1");
        assert_eq!(sanitize_ssh_token("10.0.0.1\nProxyCommand evil"), "10.0.0.1 ProxyCommand evil");
    }

    #[test]
    fn encrypted_envelope_roundtrip_and_wrong_passphrase_rejected() {
        let payload = BackupPayload {
            groups: vec![],
            ssh_keys: vec![],
            hosts: vec![ExportedHost {
                group_id: None,
                label: "prod".into(),
                hostname: "10.0.1.2".into(),
                port: 2222,
                username: "deploy".into(),
                auth_type: "password".into(),
                password: Some("secret-pw".into()),
                key_id: None,
                tags: vec!["prod".into()],
                color: "#4F46E5".into(),
                keepalive_secs: 30,
                startup_command: String::new(),
            }],
            snippets: vec![],
            settings: vec![],
        };

        let json = serde_json::to_string(&payload).unwrap();
        let salt = crypto::generate_random_bytes::<16>();
        let cfg = crypto::Argon2Config {
            m_cost: 8_192,
            t_cost: 1,
            p_cost: 1,
        };
        let key = crypto::derive_key_from_password("backup-pass-1234", &salt, Some(cfg)).unwrap();
        let ct = crypto::encrypt_string_with_aad(&key, &json, BACKUP_AAD).unwrap();

        // Wrong passphrase must fail
        let bad_key = crypto::derive_key_from_password("wrong-pass-1234", &salt, Some(cfg)).unwrap();
        assert!(crypto::decrypt_string_with_aad(&bad_key, &ct, BACKUP_AAD, false).is_err());

        // Correct passphrase decrypts cleanly
        let dec = crypto::decrypt_string_with_aad(&key, &ct, BACKUP_AAD, false).unwrap();
        let parsed: BackupPayload = serde_json::from_str(&dec).unwrap();
        assert_eq!(parsed.hosts.len(), 1);
        assert_eq!(parsed.hosts[0].password.as_deref(), Some("secret-pw"));
    }

    #[test]
    fn full_vault_export_and_import_roundtrip_both_formats() {
        let tmp_dir = std::env::temp_dir().join(format!("ordina-test-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&tmp_dir).unwrap();
        let db_a_path = tmp_dir.join("vault_a.db");
        let db_b_path = tmp_dir.join("vault_b.db");
        let db_c_path = tmp_dir.join("vault_c.db");

        // 1. Populate Vault A
        let vault_a = VaultManager::open_at(&db_a_path).unwrap();
        vault_a
            .initialize(Some("vault-a-master-pass".into()), false)
            .unwrap();
        let grp = vault_a
            .save_group(GroupInput {
                id: None,
                name: "Production".into(),
                parent_id: None,
                color: "#4F46E5".into(),
                sort_order: Some(0),
            })
            .unwrap();
        vault_a
            .save_host(HostInput {
                id: None,
                group_id: Some(grp.id.clone()),
                label: "api-prod".into(),
                hostname: "10.10.0.5".into(),
                port: 2222,
                username: "deploy".into(),
                auth_type: "password".into(),
                password: Some("prod-secret-999!".into()),
                key_id: None,
                tags: vec!["prod".into(), "api".into()],
                color: "#4F46E5".into(),
                keepalive_secs: 45,
                startup_command: "cd /srv/app".into(),
            })
            .unwrap();
        vault_a
            .save_snippet(SnippetInput {
                id: None,
                name: "Check API".into(),
                command: "curl -s localhost:8080/health".into(),
                description: "Health check".into(),
                folder: "Backend Ops".into(),
                tags: vec!["api".into()],
                auto_execute: true,
            })
            .unwrap();

        // 2. Export encrypted .ordina backup from Vault A
        let backup_str = build_encrypted_backup(
            &vault_a,
            "export-passphrase-1234",
            ExportOptions {
                include_credentials: true,
                include_snippets: true,
                include_settings: true,
            },
        )
        .unwrap();
        assert_eq!(detect_backup_format(&backup_str), "ordina");

        // 3. Import .ordina into brand-new Vault B (different master password!)
        let vault_b = VaultManager::open_at(&db_b_path).unwrap();
        vault_b
            .initialize(Some("vault-b-different-pass".into()), false)
            .unwrap();

        // Wrong backup passphrase must fail
        assert!(import_encrypted_backup(&vault_b, &backup_str, "wrong-passphrase-1234").is_err());

        // Correct backup passphrase restores everything
        let sum = import_encrypted_backup(&vault_b, &backup_str, "export-passphrase-1234").unwrap();
        assert_eq!(sum.groups_added, 1);
        assert_eq!(sum.hosts_added, 1);
        assert_eq!(sum.hosts_skipped, 0);
        assert!(sum.snippets_added >= 1);
        let b_snips = vault_b.list_snippets().unwrap();
        let api_snip = b_snips.iter().find(|s| s.name == "Check API").unwrap();
        assert_eq!(api_snip.folder, "Backend Ops");

        let b_hosts = vault_b.list_hosts().unwrap();
        assert_eq!(b_hosts.len(), 1);
        assert_eq!(b_hosts[0].label, "api-prod");
        assert!(b_hosts[0].group_id.is_some());
        let b_secrets = vault_b.get_host_secrets(&b_hosts[0].id).unwrap();
        assert_eq!(
            b_secrets.password.as_deref().map(|s| s.as_str()),
            Some("prod-secret-999!")
        );
        assert_eq!(b_secrets.host.startup_command, "cd /srv/app");

        // Re-importing same backup deduplicates cleanly
        let sum2 =
            import_encrypted_backup(&vault_b, &backup_str, "export-passphrase-1234").unwrap();
        assert_eq!(sum2.hosts_added, 0);
        assert_eq!(sum2.hosts_skipped, 1);

        // 4. Export OpenSSH config from Vault A and import into Vault C
        let ssh_cfg = generate_openssh_config(&vault_a).unwrap();
        assert_eq!(detect_backup_format(&ssh_cfg), "openssh");
        assert!(!ssh_cfg.contains("prod-secret-999!"));

        let vault_c = VaultManager::open_at(&db_c_path).unwrap();
        vault_c
            .initialize(Some("vault-c-master-pass".into()), false)
            .unwrap();
        let sum_c = import_openssh_config_content(&vault_c, &ssh_cfg).unwrap();
        assert_eq!(sum_c.hosts_added, 1);
        let c_hosts = vault_c.list_hosts().unwrap();
        assert_eq!(c_hosts[0].hostname, "10.10.0.5");
        assert_eq!(c_hosts[0].port, 2222);
        assert_eq!(c_hosts[0].username, "deploy");

        let _ = fs::remove_dir_all(&tmp_dir);
    }
}
