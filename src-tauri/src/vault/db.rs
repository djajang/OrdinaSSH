use std::fs::{self, OpenOptions};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

#[cfg(unix)]
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};

use base64::{engine::general_purpose::STANDARD as B64, Engine};
use chrono::Utc;
use rusqlite::{params, Connection, OptionalExtension};
use uuid::Uuid;
use zeroize::Zeroizing;

use crate::error::{AppError, AppResult};
use crate::models::{
    Group, GroupInput, Host, HostInput, HostSecretData, KnownHost, Snippet, SnippetInput, SshKey,
    SshKeyInput, VaultStatus,
};
use crate::vault::crypto::{self, Argon2Config};
use crate::vault::read_bounded_regular_file;

const MAX_KEY_FILE_BYTES: u64 = 64 * 1024;
const MAX_SETTING_BYTES: usize = 64 * 1024;
const PUBLIC_SETTINGS_KEY: &str = "terminal_settings_v1";

struct VaultInner {
    conn: Connection,
    key: Option<Zeroizing<[u8; 32]>>,
    allow_legacy_no_aad: bool,
    failed_unlock_attempts: u32,
    unlock_locked_until: Option<Instant>,
}

#[derive(Clone)]
pub struct VaultManager {
    inner: Arc<Mutex<VaultInner>>,
}

#[cfg(unix)]
fn enforce_dir_permissions(dir: &Path) -> AppResult<()> {
    fs::set_permissions(dir, fs::Permissions::from_mode(0o700))?;
    Ok(())
}

#[cfg(not(unix))]
fn enforce_dir_permissions(_dir: &Path) -> AppResult<()> {
    Ok(())
}

#[cfg(unix)]
fn enforce_private_file_permissions(path: &Path) -> AppResult<()> {
    if path.exists() {
        fs::set_permissions(path, fs::Permissions::from_mode(0o600))?;
    }
    Ok(())
}

#[cfg(not(unix))]
fn enforce_private_file_permissions(_path: &Path) -> AppResult<()> {
    Ok(())
}

fn ensure_private_db_file(db_path: &Path) -> AppResult<()> {
    if !db_path.exists() {
        let mut opts = OpenOptions::new();
        opts.create_new(true).write(true);
        #[cfg(unix)]
        opts.mode(0o600);
        let _ = opts.open(db_path)?;
    }
    enforce_private_file_permissions(db_path)?;
    Ok(())
}

fn host_password_aad(id: &str, hostname: &str, username: &str) -> Vec<u8> {
    format!("host:{id}:{hostname}:{username}:password").into_bytes()
}

fn host_startup_aad(id: &str, hostname: &str, username: &str) -> Vec<u8> {
    format!("host:{id}:{hostname}:{username}:startup_command").into_bytes()
}

fn ssh_key_private_aad(id: &str) -> Vec<u8> {
    format!("ssh_key:{id}:private_key").into_bytes()
}

fn ssh_key_passphrase_aad(id: &str) -> Vec<u8> {
    format!("ssh_key:{id}:passphrase").into_bytes()
}

impl VaultManager {
    pub fn open() -> AppResult<Self> {
        let data_dir = dirs::data_local_dir()
            .unwrap_or_else(|| PathBuf::from("."))
            .join("ordina-ssh");
        fs::create_dir_all(&data_dir)?;
        enforce_dir_permissions(&data_dir)?;

        let db_path = data_dir.join("vault.db");
        Self::open_at(&db_path)
    }

    pub fn open_at(db_path: &std::path::Path) -> AppResult<Self> {
        ensure_private_db_file(db_path)?;

        let conn = Connection::open(db_path)?;
        conn.execute_batch(
            "
            PRAGMA foreign_keys = ON;
            PRAGMA journal_mode = WAL;

            CREATE TABLE IF NOT EXISTS vault_meta (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS groups (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                parent_id TEXT REFERENCES groups(id) ON DELETE SET NULL,
                color TEXT NOT NULL DEFAULT '#10b981',
                sort_order INTEGER NOT NULL DEFAULT 0
            );

            CREATE TABLE IF NOT EXISTS ssh_keys (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                key_type TEXT NOT NULL DEFAULT 'unknown',
                private_key_enc TEXT,
                passphrase_enc TEXT,
                public_key TEXT NOT NULL DEFAULT '',
                source_path TEXT,
                created_at TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS hosts (
                id TEXT PRIMARY KEY,
                group_id TEXT REFERENCES groups(id) ON DELETE SET NULL,
                label TEXT NOT NULL,
                hostname TEXT NOT NULL,
                port INTEGER NOT NULL DEFAULT 22,
                username TEXT NOT NULL DEFAULT 'root',
                auth_type TEXT NOT NULL DEFAULT 'agent',
                password_enc TEXT,
                key_id TEXT REFERENCES ssh_keys(id) ON DELETE SET NULL,
                tags_json TEXT NOT NULL DEFAULT '[]',
                color TEXT NOT NULL DEFAULT '#10b981',
                keepalive_secs INTEGER NOT NULL DEFAULT 30,
                startup_command TEXT NOT NULL DEFAULT '',
                startup_command_enc TEXT,
                last_connected_at TEXT,
                created_at TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS known_hosts (
                hostname_port TEXT NOT NULL,
                key_type TEXT NOT NULL,
                fingerprint TEXT NOT NULL,
                public_key_b64 TEXT NOT NULL DEFAULT '',
                trusted_at TEXT NOT NULL,
                PRIMARY KEY (hostname_port, key_type)
            );

            CREATE TABLE IF NOT EXISTS snippets (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                command TEXT NOT NULL,
                description TEXT NOT NULL DEFAULT '',
                folder TEXT NOT NULL DEFAULT '',
                tags_json TEXT NOT NULL DEFAULT '[]',
                auto_execute INTEGER NOT NULL DEFAULT 1,
                created_at TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS settings (
                key TEXT PRIMARY KEY,
                value_json TEXT NOT NULL
            );
            ",
        )?;

        Self::run_migrations(&conn)?;

        // Restrict permissions on WAL/SHM sidecar files created by SQLite
        let wal_path = PathBuf::from(format!("{}-wal", db_path.display()));
        let shm_path = PathBuf::from(format!("{}-shm", db_path.display()));
        let _ = enforce_private_file_permissions(&wal_path);
        let _ = enforce_private_file_permissions(&shm_path);

        let crypto_version: Option<String> = conn
            .query_row(
                "SELECT value FROM vault_meta WHERE key = 'crypto_version'",
                [],
                |r| r.get(0),
            )
            .optional()?;
        let allow_legacy_no_aad = crypto_version.as_deref() != Some("2");

        // Try auto-unlock from system keyring (KWallet / Secret Service) if configured
        let auto_key = {
            let verifier: Option<String> = conn
                .query_row(
                    "SELECT value FROM vault_meta WHERE key = 'verifier'",
                    [],
                    |r| r.get(0),
                )
                .optional()?;
            let uses_keyring: Option<String> = conn
                .query_row(
                    "SELECT value FROM vault_meta WHERE key = 'uses_keyring'",
                    [],
                    |r| r.get(0),
                )
                .optional()?;
            if let (Some(ver), Some(flag)) = (verifier, uses_keyring) {
                if flag == "1" {
                    crypto::load_key_from_keyring().filter(|k| crypto::check_verifier(k, &ver))
                } else {
                    None
                }
            } else {
                None
            }
        };

        let manager = Self {
            inner: Arc::new(Mutex::new(VaultInner {
                conn,
                key: auto_key,
                allow_legacy_no_aad,
                failed_unlock_attempts: 0,
                unlock_locked_until: None,
            })),
        };
        manager.seed_default_snippets_if_empty()?;
        Ok(manager)
    }

    fn run_migrations(conn: &Connection) -> AppResult<()> {
        // 1. Add startup_command_enc column to hosts if upgrading from older schema
        let mut has_startup_enc = false;
        {
            let mut stmt = conn.prepare("PRAGMA table_info(hosts)")?;
            let cols = stmt.query_map([], |row| row.get::<_, String>(1))?;
            for col in cols.flatten() {
                if col == "startup_command_enc" {
                    has_startup_enc = true;
                    break;
                }
            }
        }
        if !has_startup_enc {
            conn.execute("ALTER TABLE hosts ADD COLUMN startup_command_enc TEXT", [])?;
        }

        // 2. Migrate known_hosts from single-column PK (hostname_port) to composite PK (hostname_port, key_type)
        let create_sql: Option<String> = conn
            .query_row(
                "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'known_hosts'",
                [],
                |r| r.get(0),
            )
            .optional()?;
        if let Some(sql) = create_sql {
            if !sql.contains("PRIMARY KEY (hostname_port, key_type)") {
                conn.execute_batch(
                    "
                    BEGIN TRANSACTION;
                    CREATE TABLE known_hosts_v2 (
                        hostname_port TEXT NOT NULL,
                        key_type TEXT NOT NULL,
                        fingerprint TEXT NOT NULL,
                        public_key_b64 TEXT NOT NULL DEFAULT '',
                        trusted_at TEXT NOT NULL,
                        PRIMARY KEY (hostname_port, key_type)
                    );
                    INSERT OR REPLACE INTO known_hosts_v2 (hostname_port, key_type, fingerprint, public_key_b64, trusted_at)
                    SELECT hostname_port, key_type, fingerprint, public_key_b64, trusted_at FROM known_hosts;
                    DROP TABLE known_hosts;
                    ALTER TABLE known_hosts_v2 RENAME TO known_hosts;
                    COMMIT;
                    ",
                )?;
            }
        }

        // 3. Add folder column to snippets if upgrading from older schema
        let mut has_snippet_folder = false;
        {
            let mut stmt = conn.prepare("PRAGMA table_info(snippets)")?;
            let cols = stmt.query_map([], |row| row.get::<_, String>(1))?;
            for col in cols.flatten() {
                if col == "folder" {
                    has_snippet_folder = true;
                    break;
                }
            }
        }
        if !has_snippet_folder {
            conn.execute(
                "ALTER TABLE snippets ADD COLUMN folder TEXT NOT NULL DEFAULT ''",
                [],
            )?;
        }

        Ok(())
    }

    fn seed_default_snippets_if_empty(&self) -> AppResult<()> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        let count: i64 = guard
            .conn
            .query_row("SELECT COUNT(*) FROM snippets", [], |r| r.get(0))?;
        let seeded: Option<String> = guard
            .conn
            .query_row(
                "SELECT value FROM vault_meta WHERE key = 'seeded_snippets'",
                [],
                |r| r.get(0),
            )
            .optional()?;
        if count == 0 && seeded.is_none() {
            let now = Utc::now().to_rfc3339();
            let defaults = [
                (
                    "System Overview",
                    "uptime && df -h / && free -h",
                    "Check load average, root disk, and memory usage",
                    "Monitoring",
                    r#"["monitoring","system"]"#,
                    1,
                ),
                (
                    "Docker Containers",
                    "docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'",
                    "List running Docker containers cleanly",
                    "Docker",
                    r#"["docker"]"#,
                    1,
                ),
                (
                    "Listening Ports",
                    "ss -tulpn",
                    "Show open TCP/UDP listening ports",
                    "Network",
                    r#"["network"]"#,
                    1,
                ),
                (
                    "Tail Journal Logs",
                    "sudo journalctl -n 100 -f -u ",
                    "Paste journalctl command to inspect a systemd service",
                    "Systemd & Logs",
                    r#"["logs","systemd"]"#,
                    0,
                ),
            ];
            for (name, cmd, desc, folder, tags, auto_exec) in defaults {
                guard.conn.execute(
                    "INSERT INTO snippets (id, name, command, description, folder, tags_json, auto_execute, created_at)
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
                    params![
                        Uuid::new_v4().to_string(),
                        name,
                        cmd,
                        desc,
                        folder,
                        tags,
                        auto_exec,
                        now
                    ],
                )?;
            }
            guard.conn.execute(
                "INSERT OR REPLACE INTO vault_meta (key, value) VALUES ('seeded_snippets', '1')",
                [],
            )?;
        }
        Ok(())
    }

    fn get_vault_mode(conn: &Connection) -> AppResult<String> {
        let mode: Option<String> = conn
            .query_row(
                "SELECT value FROM vault_meta WHERE key = 'vault_mode'",
                [],
                |r| r.get(0),
            )
            .optional()?;
        if let Some(m) = mode {
            return Ok(m);
        }
        // Legacy inference: if uses_keyring=1 and no explicit vault_mode, assume password unless salt was unused
        Ok("password".to_string())
    }

    pub fn status(&self) -> AppResult<VaultStatus> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        let initialized: bool = guard
            .conn
            .query_row(
                "SELECT value FROM vault_meta WHERE key = 'verifier'",
                [],
                |r| r.get::<_, String>(0),
            )
            .optional()?
            .is_some();
        let uses_keyring: bool = guard
            .conn
            .query_row(
                "SELECT value FROM vault_meta WHERE key = 'uses_keyring'",
                [],
                |r| r.get::<_, String>(0),
            )
            .optional()?
            .map(|v| v == "1")
            .unwrap_or(false);
        let has_master_password = if initialized {
            Self::get_vault_mode(&guard.conn)? != "keyring_only"
        } else {
            false
        };

        Ok(VaultStatus {
            initialized,
            unlocked: guard.key.is_some(),
            uses_keyring,
            has_master_password,
        })
    }

    pub fn ensure_unlocked(&self) -> AppResult<()> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        Self::require_key(&guard)?;
        Ok(())
    }

    pub fn initialize(&self, master_password: Option<String>, use_keyring: bool) -> AppResult<VaultStatus> {
        let mut guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;

        // Prevent overwriting an already initialized vault!
        let already_initialized: bool = guard
            .conn
            .query_row(
                "SELECT value FROM vault_meta WHERE key = 'verifier'",
                [],
                |r| r.get::<_, String>(0),
            )
            .optional()?
            .is_some();
        if already_initialized {
            return Err(AppError::Message(
                "Vault is already initialized and cannot be re-initialized".into(),
            ));
        }

        let argon_cfg = Argon2Config::default();
        let argon_json = serde_json::to_string(&argon_cfg)?;

        let (key, salt_b64, keyring_saved, vault_mode) =
            if let Some(pw) = master_password.filter(|p| !p.is_empty()) {
                crypto::validate_master_password(&pw)?;
                let salt = crypto::generate_random_bytes::<16>();
                let derived = crypto::derive_key_from_password(&pw, &salt, Some(argon_cfg))?;
                let saved = if use_keyring {
                    crypto::store_key_in_keyring(&derived).is_ok()
                } else {
                    false
                };
                (derived, B64.encode(salt), saved, "password")
            } else {
                let random_key = crypto::generate_random_key();
                let saved = crypto::store_key_in_keyring(&random_key).is_ok();
                if !saved {
                    return Err(AppError::Message(
                        "System keyring (KWallet) unavailable; please set a Master Password instead.".into(),
                    ));
                }
                (
                    random_key,
                    B64.encode(crypto::generate_random_bytes::<16>()),
                    true,
                    "keyring_only",
                )
            };

        let verifier = crypto::create_verifier(&key)?;
        guard.conn.execute(
            "INSERT OR REPLACE INTO vault_meta (key, value) VALUES ('salt', ?1)",
            params![salt_b64],
        )?;
        guard.conn.execute(
            "INSERT OR REPLACE INTO vault_meta (key, value) VALUES ('verifier', ?1)",
            params![verifier],
        )?;
        guard.conn.execute(
            "INSERT OR REPLACE INTO vault_meta (key, value) VALUES ('uses_keyring', ?1)",
            params![if keyring_saved { "1" } else { "0" }],
        )?;
        guard.conn.execute(
            "INSERT OR REPLACE INTO vault_meta (key, value) VALUES ('argon2_params', ?1)",
            params![argon_json],
        )?;
        guard.conn.execute(
            "INSERT OR REPLACE INTO vault_meta (key, value) VALUES ('vault_mode', ?1)",
            params![vault_mode],
        )?;
        guard.conn.execute(
            "INSERT OR REPLACE INTO vault_meta (key, value) VALUES ('crypto_version', '2')",
            [],
        )?;

        guard.key = Some(key);
        guard.allow_legacy_no_aad = false;
        guard.failed_unlock_attempts = 0;
        guard.unlock_locked_until = None;

        Ok(VaultStatus {
            initialized: true,
            unlocked: true,
            uses_keyring: keyring_saved,
            has_master_password: vault_mode == "password",
        })
    }

    pub fn unlock(&self, master_password: &str, remember_in_keyring: bool) -> AppResult<VaultStatus> {
        let mut guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;

        if let Some(until) = guard.unlock_locked_until {
            let now = Instant::now();
            if now < until {
                let secs = (until - now).as_secs().max(1);
                return Err(AppError::Message(format!(
                    "Too many failed unlock attempts. Try again in {secs}s."
                )));
            }
        }

        let salt_b64: String = guard
            .conn
            .query_row("SELECT value FROM vault_meta WHERE key = 'salt'", [], |r| {
                r.get(0)
            })
            .map_err(|_| AppError::Message("Vault is not initialized".into()))?;
        let verifier: String = guard
            .conn
            .query_row(
                "SELECT value FROM vault_meta WHERE key = 'verifier'",
                [],
                |r| r.get(0),
            )
            .map_err(|_| AppError::Message("Vault is not initialized".into()))?;
        let argon_cfg: Option<Argon2Config> = guard
            .conn
            .query_row(
                "SELECT value FROM vault_meta WHERE key = 'argon2_params'",
                [],
                |r| r.get::<_, String>(0),
            )
            .optional()?
            .and_then(|s| serde_json::from_str(&s).ok());

        let salt = B64
            .decode(salt_b64)
            .map_err(|e| AppError::Message(format!("Invalid salt: {e}")))?;
        let derived = crypto::derive_key_from_password(master_password, &salt, argon_cfg)?;
        if !crypto::check_verifier(&derived, &verifier) {
            guard.failed_unlock_attempts = guard.failed_unlock_attempts.saturating_add(1);
            let backoff_secs = (1u64 << (guard.failed_unlock_attempts - 1).min(5)).min(30);
            guard.unlock_locked_until = Some(Instant::now() + Duration::from_secs(backoff_secs));
            return Err(AppError::InvalidPassword);
        }

        let mut keyring_saved = false;
        if remember_in_keyring && crypto::store_key_in_keyring(&derived).is_ok() {
            let _ = guard.conn.execute(
                "INSERT OR REPLACE INTO vault_meta (key, value) VALUES ('uses_keyring', '1')",
                [],
            );
            keyring_saved = true;
        }

        let has_master_password = Self::get_vault_mode(&guard.conn)? != "keyring_only";
        guard.key = Some(derived);
        guard.failed_unlock_attempts = 0;
        guard.unlock_locked_until = None;

        Ok(VaultStatus {
            initialized: true,
            unlocked: true,
            uses_keyring: keyring_saved,
            has_master_password,
        })
    }

    pub fn unlock_from_keyring(&self) -> AppResult<VaultStatus> {
        let mut guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;

        let verifier: String = guard
            .conn
            .query_row(
                "SELECT value FROM vault_meta WHERE key = 'verifier'",
                [],
                |r| r.get(0),
            )
            .map_err(|_| AppError::Message("Vault is not initialized".into()))?;

        let key = crypto::load_key_from_keyring()
            .filter(|k| crypto::check_verifier(k, &verifier))
            .ok_or_else(|| {
                AppError::Message("Could not load valid vault key from system keyring".into())
            })?;

        let has_master_password = Self::get_vault_mode(&guard.conn)? != "keyring_only";
        guard.key = Some(key);
        guard.failed_unlock_attempts = 0;
        guard.unlock_locked_until = None;

        Ok(VaultStatus {
            initialized: true,
            unlocked: true,
            uses_keyring: true,
            has_master_password,
        })
    }

    pub fn lock(&self) -> AppResult<()> {
        let mut guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        // Dropping Zeroizing<[u8; 32]> wipes the key bytes in memory
        guard.key = None;

        // For master-password vaults, also clear cached keyring entry so locking
        // actually requires the master password on next unlock/restart.
        // Never wipe keyring for keyring_only vaults, as that key is the sole copy.
        if Self::get_vault_mode(&guard.conn).unwrap_or_default() == "password" {
            crypto::clear_key_from_keyring();
            let _ = guard.conn.execute(
                "INSERT OR REPLACE INTO vault_meta (key, value) VALUES ('uses_keyring', '0')",
                [],
            );
        }
        Ok(())
    }

    fn require_key(guard: &VaultInner) -> AppResult<&[u8; 32]> {
        guard.key.as_deref().ok_or(AppError::VaultLocked)
    }

    // --- Groups ---
    pub fn list_groups(&self) -> AppResult<Vec<Group>> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        Self::require_key(&guard)?;
        let mut stmt = guard.conn.prepare(
            "SELECT id, name, parent_id, color, sort_order FROM groups ORDER BY sort_order ASC, name ASC",
        )?;
        let rows = stmt.query_map([], |row| {
            Ok(Group {
                id: row.get(0)?,
                name: row.get(1)?,
                parent_id: row.get(2)?,
                color: row.get(3)?,
                sort_order: row.get(4)?,
            })
        })?;
        Ok(rows.collect::<Result<Vec<_>, _>>()?)
    }

    pub fn save_group(&self, input: GroupInput) -> AppResult<Group> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        Self::require_key(&guard)?;
        let id = input.id.unwrap_or_else(|| Uuid::new_v4().to_string());
        let sort_order = input.sort_order.unwrap_or(0);
        guard.conn.execute(
            "INSERT INTO groups (id, name, parent_id, color, sort_order)
             VALUES (?1, ?2, ?3, ?4, ?5)
             ON CONFLICT(id) DO UPDATE SET
               name = excluded.name,
               parent_id = excluded.parent_id,
               color = excluded.color,
               sort_order = excluded.sort_order",
            params![id, input.name.trim(), input.parent_id, input.color, sort_order],
        )?;
        Ok(Group {
            id,
            name: input.name.trim().to_string(),
            parent_id: input.parent_id,
            color: input.color,
            sort_order,
        })
    }

    pub fn delete_group(&self, id: &str) -> AppResult<()> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        Self::require_key(&guard)?;
        guard
            .conn
            .execute("DELETE FROM groups WHERE id = ?1", params![id])?;
        Ok(())
    }

    // --- Hosts ---
    pub fn list_hosts(&self) -> AppResult<Vec<Host>> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        let key = *Self::require_key(&guard)?;
        let allow_legacy = guard.allow_legacy_no_aad;

        let mut stmt = guard.conn.prepare(
            "SELECT id, group_id, label, hostname, port, username, auth_type,
                    password_enc IS NOT NULL AND password_enc != '',
                    key_id, tags_json, color, keepalive_secs, startup_command,
                    startup_command_enc, last_connected_at, created_at
             FROM hosts ORDER BY label COLLATE NOCASE ASC",
        )?;
        let rows = stmt.query_map([], |row| {
            let id: String = row.get(0)?;
            let hostname: String = row.get(3)?;
            let username: String = row.get(5)?;
            let tags_str: String = row.get(9)?;
            let tags: Vec<String> = serde_json::from_str(&tags_str).unwrap_or_default();
            let legacy_startup: String = row.get(12)?;
            let startup_enc: Option<String> = row.get(13)?;

            let startup_command = match startup_enc.filter(|s| !s.is_empty()) {
                Some(enc) => {
                    let aad = host_startup_aad(&id, &hostname, &username);
                    crypto::decrypt_string_with_aad(&key, &enc, &aad, allow_legacy)
                        .map(|z| z.to_string())
                        .unwrap_or_default()
                }
                None => legacy_startup,
            };

            Ok(Host {
                id,
                group_id: row.get(1)?,
                label: row.get(2)?,
                hostname,
                port: row.get::<_, i64>(4)? as u16,
                username,
                auth_type: row.get(6)?,
                has_password: row.get::<_, i64>(7)? != 0,
                key_id: row.get(8)?,
                tags,
                color: row.get(10)?,
                keepalive_secs: row.get::<_, i64>(11)? as u64,
                startup_command,
                last_connected_at: row.get(14)?,
                created_at: row.get(15)?,
            })
        })?;
        Ok(rows.collect::<Result<Vec<_>, _>>()?)
    }

    pub fn save_host(&self, input: HostInput) -> AppResult<Host> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        let key = *Self::require_key(&guard)?;
        let allow_legacy = guard.allow_legacy_no_aad;

        let id = input
            .id
            .clone()
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| Uuid::new_v4().to_string());
        let now = Utc::now().to_rfc3339();
        let tags_json = serde_json::to_string(&input.tags)?;
        let clean_label = input.label.trim().to_string();
        let clean_hostname = input.hostname.trim().to_string();
        let clean_username = input.username.trim().to_string();

        // Fetch existing row to preserve password (re-binding AAD if hostname/username changed)
        let existing_row: Option<(Option<String>, String, String, String, Option<String>)> = guard
            .conn
            .query_row(
                "SELECT password_enc, hostname, username, created_at, last_connected_at
                 FROM hosts WHERE id = ?1",
                params![id],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?)),
            )
            .optional()?;

        let new_pw_aad = host_password_aad(&id, &clean_hostname, &clean_username);
        let password_enc = match input.password.as_deref() {
            Some(pw) if !pw.is_empty() => {
                Some(crypto::encrypt_string_with_aad(&key, pw, &new_pw_aad)?)
            }
            Some("") => None,
            _ => match existing_row.as_ref().and_then(|r| r.0.as_deref()) {
                Some(prev_enc) if !prev_enc.is_empty() => {
                    let (_, prev_host, prev_user, _, _) = existing_row.as_ref().unwrap();
                    let old_aad = host_password_aad(&id, prev_host, prev_user);
                    if prev_host != &clean_hostname || prev_user != &clean_username || !prev_enc.starts_with("v2:") {
                        let plain = crypto::decrypt_string_with_aad(&key, prev_enc, &old_aad, allow_legacy)?;
                        Some(crypto::encrypt_string_with_aad(&key, &plain, &new_pw_aad)?)
                    } else {
                        Some(prev_enc.to_string())
                    }
                }
                _ => None,
            },
        };

        let startup_command_enc = if !input.startup_command.trim().is_empty() {
            let aad = host_startup_aad(&id, &clean_hostname, &clean_username);
            Some(crypto::encrypt_string_with_aad(
                &key,
                &input.startup_command,
                &aad,
            )?)
        } else {
            None
        };

        let created_at = existing_row
            .as_ref()
            .map(|r| r.3.clone())
            .unwrap_or(now);
        let existing_last = existing_row.and_then(|r| r.4);

        guard.conn.execute(
            "INSERT INTO hosts (
                id, group_id, label, hostname, port, username, auth_type,
                password_enc, key_id, tags_json, color, keepalive_secs,
                startup_command, startup_command_enc, last_connected_at, created_at
            ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, '', ?13, ?14, ?15)
            ON CONFLICT(id) DO UPDATE SET
                group_id = excluded.group_id,
                label = excluded.label,
                hostname = excluded.hostname,
                port = excluded.port,
                username = excluded.username,
                auth_type = excluded.auth_type,
                password_enc = excluded.password_enc,
                key_id = excluded.key_id,
                tags_json = excluded.tags_json,
                color = excluded.color,
                keepalive_secs = excluded.keepalive_secs,
                startup_command = '',
                startup_command_enc = excluded.startup_command_enc",
            params![
                id,
                input.group_id,
                clean_label,
                clean_hostname,
                input.port as i64,
                clean_username,
                input.auth_type,
                password_enc,
                input.key_id,
                tags_json,
                input.color,
                input.keepalive_secs as i64,
                startup_command_enc,
                existing_last,
                created_at,
            ],
        )?;

        Ok(Host {
            id,
            group_id: input.group_id,
            label: clean_label,
            hostname: clean_hostname,
            port: input.port,
            username: clean_username,
            auth_type: input.auth_type,
            has_password: password_enc.is_some(),
            key_id: input.key_id,
            tags: input.tags,
            color: input.color,
            keepalive_secs: input.keepalive_secs,
            startup_command: input.startup_command,
            last_connected_at: existing_last,
            created_at,
        })
    }

    pub fn delete_host(&self, id: &str) -> AppResult<()> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        Self::require_key(&guard)?;
        guard
            .conn
            .execute("DELETE FROM hosts WHERE id = ?1", params![id])?;
        Ok(())
    }

    pub fn mark_host_connected(&self, id: &str) -> AppResult<()> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        Self::require_key(&guard)?;
        guard.conn.execute(
            "UPDATE hosts SET last_connected_at = ?1 WHERE id = ?2",
            params![Utc::now().to_rfc3339(), id],
        )?;
        Ok(())
    }

    pub fn update_host_password(&self, id: &str, password: &str) -> AppResult<()> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        let key = *Self::require_key(&guard)?;
        let (hostname, username): (String, String) = guard.conn.query_row(
            "SELECT hostname, username FROM hosts WHERE id = ?1",
            params![id],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?;
        let aad = host_password_aad(id, &hostname, &username);
        let password_enc = crypto::encrypt_string_with_aad(&key, password, &aad)?;
        guard.conn.execute(
            "UPDATE hosts SET password_enc = ?1, auth_type = 'password' WHERE id = ?2",
            params![password_enc, id],
        )?;
        Ok(())
    }

    pub fn get_host_secrets(&self, host_id: &str) -> AppResult<HostSecretData> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        let key = *Self::require_key(&guard)?;
        let allow_legacy = guard.allow_legacy_no_aad;

        let (mut host, password_enc, startup_enc): (Host, Option<String>, Option<String>) =
            guard.conn.query_row(
                "SELECT id, group_id, label, hostname, port, username, auth_type,
                        password_enc, key_id, tags_json, color, keepalive_secs,
                        startup_command, startup_command_enc, last_connected_at, created_at
                 FROM hosts WHERE id = ?1",
                params![host_id],
                |row| {
                    let tags_str: String = row.get(9)?;
                    let tags: Vec<String> = serde_json::from_str(&tags_str).unwrap_or_default();
                    let pw_enc: Option<String> = row.get(7)?;
                    let st_enc: Option<String> = row.get(13)?;
                    let host = Host {
                        id: row.get(0)?,
                        group_id: row.get(1)?,
                        label: row.get(2)?,
                        hostname: row.get(3)?,
                        port: row.get::<_, i64>(4)? as u16,
                        username: row.get(5)?,
                        auth_type: row.get(6)?,
                        has_password: pw_enc.is_some(),
                        key_id: row.get(8)?,
                        tags,
                        color: row.get(10)?,
                        keepalive_secs: row.get::<_, i64>(11)? as u64,
                        startup_command: row.get(12)?,
                        last_connected_at: row.get(14)?,
                        created_at: row.get(15)?,
                    };
                    Ok((host, pw_enc, st_enc))
                },
            )?;

        if let Some(enc) = startup_enc.filter(|s| !s.is_empty()) {
            let aad = host_startup_aad(&host.id, &host.hostname, &host.username);
            host.startup_command =
                crypto::decrypt_string_with_aad(&key, &enc, &aad, allow_legacy)?.to_string();
        } else if !allow_legacy {
            // In v2 vaults, refuse unauthenticated plaintext startup commands
            host.startup_command.clear();
        }

        let password = match password_enc {
            Some(enc) if !enc.is_empty() => {
                let aad = host_password_aad(&host.id, &host.hostname, &host.username);
                Some(crypto::decrypt_string_with_aad(
                    &key,
                    &enc,
                    &aad,
                    allow_legacy,
                )?)
            }
            _ => None,
        };

        let mut private_key = None;
        let mut passphrase = None;
        let mut key_source_path = None;

        if let Some(ref kid) = host.key_id {
            let row: Option<(Option<String>, Option<String>, Option<String>)> = guard
                .conn
                .query_row(
                    "SELECT private_key_enc, passphrase_enc, source_path FROM ssh_keys WHERE id = ?1",
                    params![kid],
                    |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
                )
                .optional()?;

            if let Some((pk_enc, pp_enc, sp)) = row {
                if let Some(enc) = pk_enc.filter(|s| !s.is_empty()) {
                    let aad = ssh_key_private_aad(kid);
                    private_key = Some(crypto::decrypt_string_with_aad(
                        &key,
                        &enc,
                        &aad,
                        allow_legacy,
                    )?);
                }
                if let Some(enc) = pp_enc.filter(|s| !s.is_empty()) {
                    let aad = ssh_key_passphrase_aad(kid);
                    passphrase = Some(crypto::decrypt_string_with_aad(
                        &key,
                        &enc,
                        &aad,
                        allow_legacy,
                    )?);
                }
                key_source_path = sp;
            }
        }

        Ok(HostSecretData {
            host,
            password,
            private_key,
            passphrase,
            key_source_path,
        })
    }

    // --- SSH Keys ---
    pub fn list_ssh_keys(&self) -> AppResult<Vec<SshKey>> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        Self::require_key(&guard)?;
        let mut stmt = guard.conn.prepare(
            "SELECT id, name, key_type, public_key, source_path,
                    passphrase_enc IS NOT NULL AND passphrase_enc != '',
                    created_at
             FROM ssh_keys ORDER BY name COLLATE NOCASE ASC",
        )?;
        let rows = stmt.query_map([], |row| {
            Ok(SshKey {
                id: row.get(0)?,
                name: row.get(1)?,
                key_type: row.get(2)?,
                public_key: row.get(3)?,
                source_path: row.get(4)?,
                has_passphrase: row.get::<_, i64>(5)? != 0,
                created_at: row.get(6)?,
            })
        })?;
        Ok(rows.collect::<Result<Vec<_>, _>>()?)
    }

    pub fn save_ssh_key(&self, input: SshKeyInput) -> AppResult<SshKey> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        let key = *Self::require_key(&guard)?;

        let id = input
            .id
            .clone()
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| Uuid::new_v4().to_string());
        let now = Utc::now().to_rfc3339();

        // Read key text from source_path safely with size & regular-file checks
        let raw_key_text: Option<Zeroizing<String>> =
            match (input.private_key.as_deref(), input.source_path.as_deref()) {
                (Some(pk), _) if !pk.trim().is_empty() => Some(Zeroizing::new(pk.to_string())),
                (_, Some(path)) if !path.trim().is_empty() => {
                    let content = read_bounded_regular_file(Path::new(path), MAX_KEY_FILE_BYTES)?;
                    Some(Zeroizing::new(content))
                }
                _ => None,
            };

        let existing: Option<(Option<String>, Option<String>, String, String, String)> = guard
            .conn
            .query_row(
                "SELECT private_key_enc, passphrase_enc, key_type, public_key, created_at FROM ssh_keys WHERE id = ?1",
                params![id],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?)),
            )
            .optional()?;

        let (prev_pk, prev_pp, prev_type, prev_pub, created_at) = existing
            .unwrap_or((None, None, "openssh".to_string(), String::new(), now));

        let mut key_type = prev_type;
        let mut public_key = prev_pub;

        let private_key_enc = if let Some(ref pk_text) = raw_key_text {
            if let Ok(decoded) =
                russh::keys::decode_secret_key(pk_text.as_str(), input.passphrase.as_deref())
            {
                key_type = decoded.algorithm().to_string();
                public_key = decoded.public_key().to_openssh().unwrap_or_default();
            } else if pk_text.contains("PRIVATE KEY") {
                if pk_text.contains("ED25519") {
                    key_type = "ssh-ed25519".to_string();
                } else if pk_text.contains("RSA") {
                    key_type = "ssh-rsa".to_string();
                } else if pk_text.contains("ECDSA") {
                    key_type = "ecdsa".to_string();
                } else {
                    key_type = "openssh-key".to_string();
                }
            } else {
                return Err(AppError::Message(
                    "Selected file or pasted text is not a valid SSH private key".into(),
                ));
            }
            let aad = ssh_key_private_aad(&id);
            Some(crypto::encrypt_string_with_aad(&key, pk_text.as_str(), &aad)?)
        } else {
            prev_pk
        };

        let passphrase_enc = match input.passphrase.as_deref() {
            Some(pp) if !pp.is_empty() => {
                let aad = ssh_key_passphrase_aad(&id);
                Some(crypto::encrypt_string_with_aad(&key, pp, &aad)?)
            }
            Some("") => None,
            _ => prev_pp,
        };

        guard.conn.execute(
            "INSERT INTO ssh_keys (id, name, key_type, private_key_enc, passphrase_enc, public_key, source_path, created_at)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
             ON CONFLICT(id) DO UPDATE SET
               name = excluded.name,
               key_type = excluded.key_type,
               private_key_enc = excluded.private_key_enc,
               passphrase_enc = excluded.passphrase_enc,
               public_key = excluded.public_key,
               source_path = excluded.source_path",
            params![
                id,
                input.name.trim(),
                key_type,
                private_key_enc,
                passphrase_enc,
                public_key,
                input.source_path,
                created_at
            ],
        )?;

        Ok(SshKey {
            id,
            name: input.name.trim().to_string(),
            key_type,
            public_key,
            source_path: input.source_path,
            has_passphrase: passphrase_enc.is_some(),
            created_at,
        })
    }

    pub fn delete_ssh_key(&self, id: &str) -> AppResult<()> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        Self::require_key(&guard)?;
        guard
            .conn
            .execute("DELETE FROM ssh_keys WHERE id = ?1", params![id])?;
        Ok(())
    }

    // --- Known Hosts ---
    pub fn get_known_hosts_for_endpoint(&self, hostname_port: &str) -> AppResult<Vec<KnownHost>> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        Self::require_key(&guard)?;
        let mut stmt = guard.conn.prepare(
            "SELECT hostname_port, key_type, fingerprint, public_key_b64, trusted_at
             FROM known_hosts WHERE hostname_port = ?1",
        )?;
        let rows = stmt.query_map(params![hostname_port], |row| {
            Ok(KnownHost {
                hostname_port: row.get(0)?,
                key_type: row.get(1)?,
                fingerprint: row.get(2)?,
                public_key_b64: row.get(3)?,
                trusted_at: row.get(4)?,
            })
        })?;
        Ok(rows.collect::<Result<Vec<_>, _>>()?)
    }

    pub fn upsert_known_host(
        &self,
        hostname_port: &str,
        key_type: &str,
        fingerprint: &str,
        public_key_b64: &str,
    ) -> AppResult<()> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        Self::require_key(&guard)?;
        guard.conn.execute(
            "INSERT INTO known_hosts (hostname_port, key_type, fingerprint, public_key_b64, trusted_at)
             VALUES (?1, ?2, ?3, ?4, ?5)
             ON CONFLICT(hostname_port, key_type) DO UPDATE SET
               fingerprint = excluded.fingerprint,
               public_key_b64 = excluded.public_key_b64,
               trusted_at = excluded.trusted_at",
            params![
                hostname_port,
                key_type,
                fingerprint,
                public_key_b64,
                Utc::now().to_rfc3339()
            ],
        )?;
        Ok(())
    }

    pub fn list_known_hosts(&self) -> AppResult<Vec<KnownHost>> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        Self::require_key(&guard)?;
        let mut stmt = guard.conn.prepare(
            "SELECT hostname_port, key_type, fingerprint, public_key_b64, trusted_at
             FROM known_hosts ORDER BY hostname_port ASC, key_type ASC",
        )?;
        let rows = stmt.query_map([], |row| {
            Ok(KnownHost {
                hostname_port: row.get(0)?,
                key_type: row.get(1)?,
                fingerprint: row.get(2)?,
                public_key_b64: row.get(3)?,
                trusted_at: row.get(4)?,
            })
        })?;
        Ok(rows.collect::<Result<Vec<_>, _>>()?)
    }

    pub fn delete_known_host(&self, hostname_port: &str, key_type: Option<&str>) -> AppResult<()> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        Self::require_key(&guard)?;
        if let Some(kt) = key_type {
            guard.conn.execute(
                "DELETE FROM known_hosts WHERE hostname_port = ?1 AND key_type = ?2",
                params![hostname_port, kt],
            )?;
        } else {
            guard.conn.execute(
                "DELETE FROM known_hosts WHERE hostname_port = ?1",
                params![hostname_port],
            )?;
        }
        Ok(())
    }

    // --- Snippets ---
    pub fn list_snippets(&self) -> AppResult<Vec<Snippet>> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        Self::require_key(&guard)?;
        let mut stmt = guard.conn.prepare(
            "SELECT id, name, command, description, folder, tags_json, auto_execute, created_at
             FROM snippets ORDER BY name COLLATE NOCASE ASC",
        )?;
        let rows = stmt.query_map([], |row| {
            let tags_str: String = row.get(5)?;
            let tags: Vec<String> = serde_json::from_str(&tags_str).unwrap_or_default();
            Ok(Snippet {
                id: row.get(0)?,
                name: row.get(1)?,
                command: row.get(2)?,
                description: row.get(3)?,
                folder: row.get(4)?,
                tags,
                auto_execute: row.get::<_, i64>(6)? != 0,
                created_at: row.get(7)?,
            })
        })?;
        Ok(rows.collect::<Result<Vec<_>, _>>()?)
    }

    pub fn save_snippet(&self, input: SnippetInput) -> AppResult<Snippet> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        Self::require_key(&guard)?;
        let id = input
            .id
            .clone()
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| Uuid::new_v4().to_string());
        let now = Utc::now().to_rfc3339();
        let tags_json = serde_json::to_string(&input.tags)?;
        let clean_folder = input.folder.trim().to_string();

        let existing_created: Option<String> = guard
            .conn
            .query_row(
                "SELECT created_at FROM snippets WHERE id = ?1",
                params![id],
                |r| r.get(0),
            )
            .optional()?;
        let created_at = existing_created.unwrap_or(now);

        guard.conn.execute(
            "INSERT INTO snippets (id, name, command, description, folder, tags_json, auto_execute, created_at)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
             ON CONFLICT(id) DO UPDATE SET
               name = excluded.name,
               command = excluded.command,
               description = excluded.description,
               folder = excluded.folder,
               tags_json = excluded.tags_json,
               auto_execute = excluded.auto_execute",
            params![
                id,
                input.name.trim(),
                input.command,
                input.description.trim(),
                clean_folder,
                tags_json,
                if input.auto_execute { 1 } else { 0 },
                created_at
            ],
        )?;

        Ok(Snippet {
            id,
            name: input.name.trim().to_string(),
            command: input.command,
            description: input.description.trim().to_string(),
            folder: clean_folder,
            tags: input.tags,
            auto_execute: input.auto_execute,
            created_at,
        })
    }

    pub fn delete_snippet(&self, id: &str) -> AppResult<()> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        Self::require_key(&guard)?;
        guard
            .conn
            .execute("DELETE FROM snippets WHERE id = ?1", params![id])?;
        Ok(())
    }

    // --- Settings ---
    pub fn get_setting(&self, key: &str) -> AppResult<Option<String>> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        // Only UI appearance settings may be read while locked (to theme the lock screen)
        if key != PUBLIC_SETTINGS_KEY {
            Self::require_key(&guard)?;
        }
        let val = guard
            .conn
            .query_row(
                "SELECT value_json FROM settings WHERE key = ?1",
                params![key],
                |r| r.get(0),
            )
            .optional()?;
        Ok(val)
    }

    pub fn set_setting(&self, key: &str, value_json: &str) -> AppResult<()> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        Self::require_key(&guard)?;
        if key.is_empty() || key.len() > 64 || value_json.len() > MAX_SETTING_BYTES {
            return Err(AppError::Message("Invalid setting key or payload size".into()));
        }
        guard.conn.execute(
            "INSERT INTO settings (key, value_json) VALUES (?1, ?2)
             ON CONFLICT(key) DO UPDATE SET value_json = excluded.value_json",
            params![key, value_json],
        )?;
        Ok(())
    }

    pub fn list_all_settings(&self) -> AppResult<Vec<(String, String)>> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        Self::require_key(&guard)?;
        let mut stmt = guard
            .conn
            .prepare("SELECT key, value_json FROM settings ORDER BY key ASC")?;
        let rows = stmt.query_map([], |row| Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?)))?;
        Ok(rows.collect::<Result<Vec<_>, _>>()?)
    }

    pub fn list_ssh_keys_with_secrets(
        &self,
    ) -> AppResult<Vec<(SshKey, Option<Zeroizing<String>>, Option<Zeroizing<String>>)>> {
        let guard = self
            .inner
            .lock()
            .map_err(|_| AppError::Message("Vault lock poisoned".into()))?;
        let key = *Self::require_key(&guard)?;
        let allow_legacy = guard.allow_legacy_no_aad;

        let mut stmt = guard.conn.prepare(
            "SELECT id, name, key_type, public_key, source_path,
                    private_key_enc, passphrase_enc, created_at
             FROM ssh_keys ORDER BY name COLLATE NOCASE ASC",
        )?;
        let raw_rows: Vec<(
            String,
            String,
            String,
            String,
            Option<String>,
            Option<String>,
            Option<String>,
            String,
        )> = stmt
            .query_map([], |row| {
                Ok((
                    row.get(0)?,
                    row.get(1)?,
                    row.get(2)?,
                    row.get(3)?,
                    row.get(4)?,
                    row.get(5)?,
                    row.get(6)?,
                    row.get(7)?,
                ))
            })?
            .collect::<Result<Vec<_>, _>>()?;

        let mut out = Vec::with_capacity(raw_rows.len());
        for (id, name, key_type, public_key, source_path, pk_enc, pp_enc, created_at) in raw_rows {
            let private_key = match pk_enc.filter(|s| !s.is_empty()) {
                Some(enc) => Some(crypto::decrypt_string_with_aad(
                    &key,
                    &enc,
                    &ssh_key_private_aad(&id),
                    allow_legacy,
                )?),
                None => None,
            };
            let passphrase = match pp_enc.filter(|s| !s.is_empty()) {
                Some(enc) => Some(crypto::decrypt_string_with_aad(
                    &key,
                    &enc,
                    &ssh_key_passphrase_aad(&id),
                    allow_legacy,
                )?),
                None => None,
            };
            let has_passphrase = passphrase.is_some();
            out.push((
                SshKey {
                    id,
                    name,
                    key_type,
                    public_key,
                    source_path,
                    has_passphrase,
                    created_at,
                },
                private_key,
                passphrase,
            ));
        }
        Ok(out)
    }
}
