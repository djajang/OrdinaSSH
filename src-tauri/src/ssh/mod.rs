use std::collections::HashMap;
use std::path::Path;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use russh::client::{self, KeyboardInteractiveAuthResponse};
use russh::keys::{
    agent::{client::AgentClient, AgentIdentity},
    decode_secret_key, HashAlg, PrivateKeyWithHashAlg, PublicKeyOrCertificate,
};
use russh::{ChannelMsg, Disconnect};
use tauri::ipc::Channel;
use tauri::{AppHandle, Emitter};
use tokio::net::TcpStream;
use tokio::sync::{mpsc, oneshot};
use uuid::Uuid;
use zeroize::Zeroizing;

use crate::error::{AppError, AppResult};
use crate::models::{HostKeyPromptEvent, HostSecretData, TerminalStreamEvent};
use crate::vault::{read_bounded_regular_file, VaultManager};

const MAX_KEY_FILE_BYTES: u64 = 64 * 1024;
const SSH_CMD_QUEUE_CAPACITY: usize = 256;
const MAX_AGENT_IDENTITIES: usize = 6;

enum SshCommand {
    Write(Vec<u8>),
    Resize(u32, u32),
    Close,
}

#[derive(Clone, Default)]
pub struct SshManager {
    sessions: Arc<Mutex<HashMap<String, mpsc::Sender<SshCommand>>>>,
    pending_host_keys: Arc<Mutex<HashMap<String, oneshot::Sender<bool>>>>,
}

pub(crate) struct ClientHandler {
    hostname_port: String,
    app_handle: AppHandle,
    vault: VaultManager,
    pending_host_keys: Arc<Mutex<HashMap<String, oneshot::Sender<bool>>>>,
}

impl client::Handler for ClientHandler {
    type Error = russh::Error;

    async fn check_server_key(
        &mut self,
        server_public_key: &PublicKeyOrCertificate,
    ) -> Result<bool, Self::Error> {
        let pk = server_public_key.public_key();
        let fingerprint = pk.fingerprint(HashAlg::Sha256).to_string();
        let key_type = pk.algorithm().to_string();
        let pub_openssh = pk.to_openssh().unwrap_or_default();

        let known_list = self
            .vault
            .get_known_hosts_for_endpoint(&self.hostname_port)
            .unwrap_or_default();

        // Check for exact match on (key_type, fingerprint, and full public key if recorded)
        let matching_same_type = known_list.iter().find(|kh| kh.key_type == key_type);
        if let Some(kh) = matching_same_type {
            let pub_matches = kh.public_key_b64.is_empty() || kh.public_key_b64 == pub_openssh;
            if kh.fingerprint == fingerprint && pub_matches {
                return Ok(true);
            }
        }

        let previous_same_type = matching_same_type.map(|k| k.fingerprint.clone());

        let request_id = Uuid::new_v4().to_string();
        let (tx, rx) = oneshot::channel::<bool>();
        if let Ok(mut map) = self.pending_host_keys.lock() {
            map.insert(request_id.clone(), tx);
        }

        let event = HostKeyPromptEvent {
            request_id: request_id.clone(),
            hostname_port: self.hostname_port.clone(),
            key_type: key_type.clone(),
            fingerprint: fingerprint.clone(),
            mismatch: previous_same_type.is_some(),
            previous_fingerprint: previous_same_type,
        };
        let _ = self.app_handle.emit("host-key-prompt", event);

        let accepted = match tokio::time::timeout(Duration::from_secs(120), rx).await {
            Ok(Ok(true)) => true,
            _ => false,
        };

        if let Ok(mut map) = self.pending_host_keys.lock() {
            map.remove(&request_id);
        }

        if accepted {
            let _ = self.vault.upsert_known_host(
                &self.hostname_port,
                &key_type,
                &fingerprint,
                &pub_openssh,
            );
        }

        Ok(accepted)
    }
}

impl SshManager {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn respond_host_key(&self, request_id: &str, accept: bool) -> AppResult<()> {
        let tx = {
            let mut map = self
                .pending_host_keys
                .lock()
                .map_err(|_| AppError::Message("Host key lock poisoned".into()))?;
            map.remove(request_id)
        };
        if let Some(sender) = tx {
            let _ = sender.send(accept);
        }
        Ok(())
    }

    pub fn close_all(&self) {
        if let Ok(mut map) = self.sessions.lock() {
            for (_, tx) in map.drain() {
                let _ = tx.try_send(SshCommand::Close);
            }
        }
        if let Ok(mut pending) = self.pending_host_keys.lock() {
            for (_, tx) in pending.drain() {
                let _ = tx.send(false);
            }
        }
    }

    pub(crate) async fn connect_authenticated_handle(
        &self,
        app_handle: AppHandle,
        vault: VaultManager,
        secrets: HostSecretData,
        override_password: Option<String>,
        save_password: bool,
    ) -> AppResult<client::Handle<ClientHandler>> {
        let host = secrets.host.clone();
        let hostname_port = format!("{}:{}", host.hostname, host.port);

        let config = client::Config {
            inactivity_timeout: None,
            keepalive_interval: if host.keepalive_secs > 0 {
                Some(Duration::from_secs(host.keepalive_secs))
            } else {
                None
            },
            keepalive_max: 3,
            ..<_>::default()
        };

        let handler = ClientHandler {
            hostname_port: hostname_port.clone(),
            app_handle,
            vault: vault.clone(),
            pending_host_keys: self.pending_host_keys.clone(),
        };

        // Separate TCP connect timeout (20s) from SSH handshake + interactive host-key prompt timeout (140s)
        let tcp_stream = tokio::time::timeout(
            Duration::from_secs(20),
            TcpStream::connect((host.hostname.as_str(), host.port)),
        )
        .await
        .map_err(|_| AppError::Message(format!("TCP connection timed out to {hostname_port}")))?
        .map_err(|e| AppError::Message(format!("TCP connection failed: {e}")))?;

        let mut handle = tokio::time::timeout(
            Duration::from_secs(140),
            client::connect_stream(Arc::new(config), tcp_stream, handler),
        )
        .await
        .map_err(|_| {
            AppError::Message(format!(
                "SSH handshake or host key verification timed out for {hostname_port}"
            ))
        })?
        .map_err(|e| AppError::Message(format!("SSH connection failed: {e}")))?;

        // Authenticate
        let entered_password: Option<Zeroizing<String>> = override_password
            .filter(|p| !p.is_empty())
            .map(Zeroizing::new);
        let password_opt = entered_password.clone().or(secrets.password.clone());

        let authenticated = if let Some(ref pw) = entered_password {
            let res = handle
                .authenticate_password(&host.username, pw.as_str())
                .await
                .map_err(|e| AppError::Message(format!("Password auth error: {e}")))?;

            if res.success() {
                true
            } else {
                Self::try_keyboard_interactive(&mut handle, &host.username, pw.as_str()).await?
            }
        } else {
            match host.auth_type.as_str() {
                "password" => {
                    let pw = password_opt.ok_or_else(|| {
                        AppError::Message("No password configured for this host".into())
                    })?;
                    let res = handle
                        .authenticate_password(&host.username, pw.as_str())
                        .await
                        .map_err(|e| AppError::Message(format!("Password auth error: {e}")))?;

                    if res.success() {
                        true
                    } else {
                        Self::try_keyboard_interactive(&mut handle, &host.username, pw.as_str())
                            .await?
                    }
                }
                "key" => {
                    let key_text: Zeroizing<String> =
                        match (secrets.private_key, secrets.key_source_path) {
                            (Some(pk), _) if !pk.trim().is_empty() => pk,
                            (_, Some(path)) if !path.trim().is_empty() => {
                                let content =
                                    read_bounded_regular_file(Path::new(&path), MAX_KEY_FILE_BYTES)?;
                                Zeroizing::new(content)
                            }
                            _ => {
                                return Err(AppError::Message(
                                    "No SSH private key assigned to this host".into(),
                                ))
                            }
                        };
                    let key_pair = decode_secret_key(
                        key_text.as_str(),
                        secrets.passphrase.as_deref().map(|s| s.as_str()),
                    )
                    .map_err(|e| {
                        AppError::Message(format!(
                            "Failed to decode private key (check passphrase): {e}"
                        ))
                    })?;
                    let rsa_hash = handle
                        .best_supported_rsa_hash()
                        .await
                        .ok()
                        .flatten()
                        .flatten();
                    let res = handle
                        .authenticate_publickey(
                            &host.username,
                            PrivateKeyWithHashAlg::new(Arc::new(key_pair), rsa_hash),
                        )
                        .await
                        .map_err(|e| AppError::Message(format!("Public key auth error: {e}")))?;
                    res.success()
                }
                "agent" => {
                    let mut agent = AgentClient::connect_env().await.map_err(|e| {
                        AppError::Message(format!(
                            "Could not connect to ssh-agent (is SSH_AUTH_SOCK set?): {e}"
                        ))
                    })?;
                    let identities = agent
                        .request_identities()
                        .await
                        .map_err(|e| AppError::Message(format!("Failed to list ssh-agent keys: {e}")))?;

                    if identities.is_empty() {
                        return Err(AppError::Message(
                            "ssh-agent has no loaded keys (run `ssh-add`)".into(),
                        ));
                    }

                    let rsa_hash = handle
                        .best_supported_rsa_hash()
                        .await
                        .ok()
                        .flatten()
                        .flatten();

                    let mut authed = false;
                    // Cap offered agent identities to limit key enumeration and avoid MaxAuthTries lockouts
                    for identity in identities.into_iter().take(MAX_AGENT_IDENTITIES) {
                        if let AgentIdentity::PublicKey { key, .. } = identity {
                            let hash = if key.algorithm().is_rsa() {
                                rsa_hash
                            } else {
                                None
                            };
                            if let Ok(res) = handle
                                .authenticate_publickey_with(&host.username, key, hash, &mut agent)
                                .await
                            {
                                if res.success() {
                                    authed = true;
                                    break;
                                }
                            }
                        }
                    }
                    authed
                }
                other => {
                    return Err(AppError::Message(format!(
                        "Unsupported auth_type '{other}'"
                    )));
                }
            }
        };

        if !authenticated {
            let _ = handle
                .disconnect(Disconnect::ByApplication, "Auth failed", "en")
                .await;
            return Err(AppError::Message(
                "Authentication failed — verify username, password, or SSH key".into(),
            ));
        }

        // Persist password in encrypted vault after successful authentication
        if save_password {
            if let Some(ref pw) = entered_password {
                let _ = vault.update_host_password(&host.id, pw.as_str());
            }
        }

        let _ = vault.mark_host_connected(&host.id);
        Ok(handle)
    }

    pub async fn connect(
        &self,
        app_handle: AppHandle,
        vault: VaultManager,
        secrets: HostSecretData,
        override_password: Option<String>,
        save_password: bool,
        cols: u16,
        rows: u16,
        on_event: Channel<TerminalStreamEvent>,
    ) -> AppResult<String> {
        let host = secrets.host.clone();
        let session_id = format!("ssh-{}", Uuid::new_v4());
        let hostname_port = format!("{}:{}", host.hostname, host.port);

        let _ = on_event.send(TerminalStreamEvent::Status {
            status: "connecting".into(),
            message: Some(format!("Connecting to {}@{}...", host.username, hostname_port)),
        });

        let handle = self
            .connect_authenticated_handle(
                app_handle,
                vault,
                secrets,
                override_password,
                save_password,
            )
            .await?;

        let mut channel = handle
            .channel_open_session()
            .await
            .map_err(|e| AppError::Message(format!("Failed to open SSH session channel: {e}")))?;

        channel
            .request_pty(
                false,
                "xterm-256color",
                cols.max(10) as u32,
                rows.max(4) as u32,
                0,
                0,
                &[],
            )
            .await
            .map_err(|e| AppError::Message(format!("Failed to request remote PTY: {e}")))?;

        channel
            .request_shell(true)
            .await
            .map_err(|e| AppError::Message(format!("Failed to start remote shell: {e}")))?;

        if !host.startup_command.trim().is_empty() {
            let cmd_line = format!("{}\n", host.startup_command.trim());
            let _ = channel.data(cmd_line.as_bytes()).await;
        }

        let (cmd_tx, mut cmd_rx) = mpsc::channel::<SshCommand>(SSH_CMD_QUEUE_CAPACITY);
        {
            let mut map = self
                .sessions
                .lock()
                .map_err(|_| AppError::Message("SSH session lock poisoned".into()))?;
            map.insert(session_id.clone(), cmd_tx);
        }

        let _ = on_event.send(TerminalStreamEvent::Status {
            status: "connected".into(),
            message: Some(format!("Connected to {}", hostname_port)),
        });

        let sessions_ref = self.sessions.clone();
        let sid = session_id.clone();

        tokio::spawn(async move {
            let mut close_reason = "Connection closed".to_string();
            loop {
                tokio::select! {
                    maybe_cmd = cmd_rx.recv() => {
                        match maybe_cmd {
                            Some(SshCommand::Write(bytes)) => {
                                if channel.data(bytes.as_slice()).await.is_err() {
                                    close_reason = "Failed sending data to remote".into();
                                    break;
                                }
                            }
                            Some(SshCommand::Resize(c, r)) => {
                                let _ = channel.window_change(c.max(10), r.max(4), 0, 0).await;
                            }
                            Some(SshCommand::Close) | None => {
                                let _ = channel.eof().await;
                                let _ = channel.close().await;
                                let _ = handle.disconnect(Disconnect::ByApplication, "Closed by user", "en").await;
                                close_reason = "Disconnected by user".into();
                                break;
                            }
                        }
                    }
                    maybe_msg = channel.wait() => {
                        match maybe_msg {
                            Some(ChannelMsg::Data { data }) => {
                                if on_event.send(TerminalStreamEvent::Data { data: data.to_vec() }).is_err() {
                                    break;
                                }
                            }
                            Some(ChannelMsg::ExtendedData { data, .. }) => {
                                if on_event.send(TerminalStreamEvent::Data { data: data.to_vec() }).is_err() {
                                    break;
                                }
                            }
                            Some(ChannelMsg::ExitStatus { exit_status }) => {
                                close_reason = format!("Remote shell exited (code {exit_status})");
                            }
                            Some(ChannelMsg::Eof) | Some(ChannelMsg::Close) | None => {
                                break;
                            }
                            _ => {}
                        }
                    }
                }
            }

            let _ = on_event.send(TerminalStreamEvent::Closed {
                reason: Some(close_reason),
            });
            if let Ok(mut map) = sessions_ref.lock() {
                map.remove(&sid);
            }
        });

        Ok(session_id)
    }

    async fn try_keyboard_interactive(
        handle: &mut client::Handle<ClientHandler>,
        username: &str,
        password: &str,
    ) -> AppResult<bool> {
        let mut resp = handle
            .authenticate_keyboard_interactive_start(username, None)
            .await
            .map_err(|e| AppError::Message(format!("Keyboard-interactive auth error: {e}")))?;

        let mut sent_password_once = false;

        for _ in 0..3 {
            match resp {
                KeyboardInteractiveAuthResponse::Success => return Ok(true),
                KeyboardInteractiveAuthResponse::Failure { .. } => return Ok(false),
                KeyboardInteractiveAuthResponse::InfoRequest { prompts, .. } => {
                    if prompts.is_empty() {
                        // Server sent an informational banner without prompts
                        resp = handle
                            .authenticate_keyboard_interactive_respond(vec![])
                            .await
                            .map_err(|e| {
                                AppError::Message(format!(
                                    "Keyboard-interactive respond error: {e}"
                                ))
                            })?;
                        continue;
                    }

                    // Only answer automatically ONCE if the server asks a single hidden password prompt
                    if sent_password_once || prompts.len() != 1 {
                        return Ok(false);
                    }
                    let p = &prompts[0];
                    let text_lower = p.prompt.to_lowercase();
                    let is_password_prompt = !p.echo
                        && (text_lower.contains("password") || text_lower.contains("passphrase"))
                        && !text_lower.contains("otp")
                        && !text_lower.contains("token")
                        && !text_lower.contains("verification")
                        && !text_lower.contains("code");

                    if !is_password_prompt {
                        return Ok(false);
                    }

                    sent_password_once = true;
                    resp = handle
                        .authenticate_keyboard_interactive_respond(vec![password.to_string()])
                        .await
                        .map_err(|e| {
                            AppError::Message(format!("Keyboard-interactive respond error: {e}"))
                        })?;
                }
            }
        }
        Ok(false)
    }

    pub fn write(&self, session_id: &str, data: Vec<u8>) -> AppResult<()> {
        let map = self
            .sessions
            .lock()
            .map_err(|_| AppError::Message("SSH lock poisoned".into()))?;
        let tx = map
            .get(session_id)
            .ok_or_else(|| AppError::Message("SSH session not found".into()))?;
        tx.try_send(SshCommand::Write(data))
            .map_err(|_| AppError::Message("SSH session channel closed or full".into()))?;
        Ok(())
    }

    pub fn resize(&self, session_id: &str, cols: u16, rows: u16) -> AppResult<()> {
        let map = self
            .sessions
            .lock()
            .map_err(|_| AppError::Message("SSH lock poisoned".into()))?;
        if let Some(tx) = map.get(session_id) {
            let _ = tx.try_send(SshCommand::Resize(cols as u32, rows as u32));
        }
        Ok(())
    }

    pub fn close(&self, session_id: &str) -> AppResult<()> {
        let tx = {
            let mut map = self
                .sessions
                .lock()
                .map_err(|_| AppError::Message("SSH lock poisoned".into()))?;
            map.remove(session_id)
        };
        if let Some(tx) = tx {
            let _ = tx.try_send(SshCommand::Close);
        }
        Ok(())
    }
}
