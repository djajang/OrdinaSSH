use std::fmt;

use serde::{Deserialize, Serialize};
use zeroize::Zeroizing;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Group {
    pub id: String,
    pub name: String,
    pub parent_id: Option<String>,
    pub color: String,
    pub sort_order: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct GroupInput {
    pub id: Option<String>,
    pub name: String,
    pub parent_id: Option<String>,
    pub color: String,
    pub sort_order: Option<i64>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Host {
    pub id: String,
    pub group_id: Option<String>,
    pub label: String,
    pub hostname: String,
    pub port: u16,
    pub username: String,
    pub auth_type: String,
    pub has_password: bool,
    pub key_id: Option<String>,
    pub tags: Vec<String>,
    pub color: String,
    pub keepalive_secs: u64,
    pub startup_command: String,
    pub last_connected_at: Option<String>,
    pub created_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct HostInput {
    pub id: Option<String>,
    pub group_id: Option<String>,
    pub label: String,
    pub hostname: String,
    pub port: u16,
    pub username: String,
    pub auth_type: String,
    pub password: Option<String>,
    pub key_id: Option<String>,
    pub tags: Vec<String>,
    pub color: String,
    pub keepalive_secs: u64,
    pub startup_command: String,
}

#[derive(Clone)]
pub struct HostSecretData {
    pub host: Host,
    pub password: Option<Zeroizing<String>>,
    pub private_key: Option<Zeroizing<String>>,
    pub passphrase: Option<Zeroizing<String>>,
    pub key_source_path: Option<String>,
}

impl fmt::Debug for HostSecretData {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("HostSecretData")
            .field("host_id", &self.host.id)
            .field("hostname", &self.host.hostname)
            .field("has_password", &self.password.is_some())
            .field("has_private_key", &self.private_key.is_some())
            .field("has_passphrase", &self.passphrase.is_some())
            .field("key_source_path", &self.key_source_path)
            .finish()
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SshKey {
    pub id: String,
    pub name: String,
    pub key_type: String,
    pub public_key: String,
    pub source_path: Option<String>,
    pub has_passphrase: bool,
    pub created_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SshKeyInput {
    pub id: Option<String>,
    pub name: String,
    pub private_key: Option<String>,
    pub passphrase: Option<String>,
    pub source_path: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Snippet {
    pub id: String,
    pub name: String,
    pub command: String,
    pub description: String,
    #[serde(default)]
    pub folder: String,
    pub tags: Vec<String>,
    pub auto_execute: bool,
    pub created_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SnippetInput {
    pub id: Option<String>,
    pub name: String,
    pub command: String,
    pub description: String,
    #[serde(default)]
    pub folder: String,
    pub tags: Vec<String>,
    pub auto_execute: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct KnownHost {
    pub hostname_port: String,
    pub key_type: String,
    pub fingerprint: String,
    #[serde(skip_serializing, default)]
    pub public_key_b64: String,
    pub trusted_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ImportedSshHost {
    pub alias: String,
    pub hostname: String,
    pub port: u16,
    pub username: String,
    pub identity_file: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct VaultStatus {
    pub initialized: bool,
    pub unlocked: bool,
    pub uses_keyring: bool,
    pub has_master_password: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct HostKeyPromptEvent {
    pub request_id: String,
    pub hostname_port: String,
    pub key_type: String,
    pub fingerprint: String,
    pub mismatch: bool,
    pub previous_fingerprint: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(tag = "event", rename_all = "camelCase")]
pub enum TerminalStreamEvent {
    Data {
        data: Vec<u8>,
    },
    Status {
        status: String,
        message: Option<String>,
    },
    Closed {
        reason: Option<String>,
    },
}
