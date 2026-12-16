use std::collections::HashMap;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

use portable_pty::{native_pty_system, CommandBuilder, MasterPty, PtySize};
use tauri::ipc::Channel;
use uuid::Uuid;

use crate::error::{AppError, AppResult};
use crate::models::TerminalStreamEvent;

struct PtySession {
    writer: Box<dyn Write + Send>,
    master: Box<dyn MasterPty + Send>,
    child: Box<dyn portable_pty::Child + Send + Sync>,
}

#[derive(Clone, Default)]
pub struct LocalPtyManager {
    sessions: Arc<Mutex<HashMap<String, PtySession>>>,
}

fn resolve_safe_shell() -> String {
    if let Ok(shell) = std::env::var("SHELL") {
        let p = Path::new(&shell);
        if p.is_absolute() && p.is_file() {
            return shell;
        }
    }
    for candidate in ["/bin/zsh", "/bin/bash", "/usr/bin/zsh", "/usr/bin/bash", "/bin/sh"] {
        if Path::new(candidate).is_file() {
            return candidate.to_string();
        }
    }
    "/bin/sh".to_string()
}

impl LocalPtyManager {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn close_all(&self) {
        if let Ok(mut guard) = self.sessions.lock() {
            for (_, mut session) in guard.drain() {
                let _ = session.child.kill();
            }
        }
    }

    pub fn spawn(
        &self,
        cols: u16,
        rows: u16,
        cwd: Option<String>,
        on_event: Channel<TerminalStreamEvent>,
    ) -> AppResult<String> {
        let pty_system = native_pty_system();
        let pair = pty_system
            .openpty(PtySize {
                rows: rows.max(4),
                cols: cols.max(10),
                pixel_width: 0,
                pixel_height: 0,
            })
            .map_err(|e| AppError::Message(format!("Failed to open local PTY: {e}")))?;

        let shell = resolve_safe_shell();
        let mut cmd = CommandBuilder::new(&shell);
        #[cfg(target_os = "macos")]
        cmd.arg("-l");
        cmd.env("TERM", "xterm-256color");
        cmd.env("COLORTERM", "truecolor");

        if let Some(dir) = cwd {
            let p = PathBuf::from(&dir);
            if !p.is_dir() {
                return Err(AppError::Message(format!(
                    "Invalid working directory '{dir}'"
                )));
            }
            cmd.cwd(p);
        } else if let Some(home) = dirs::home_dir() {
            cmd.cwd(home);
        }

        let child = pair
            .slave
            .spawn_command(cmd)
            .map_err(|e| AppError::Message(format!("Failed to spawn shell '{shell}': {e}")))?;

        drop(pair.slave);

        let mut reader = pair
            .master
            .try_clone_reader()
            .map_err(|e| AppError::Message(format!("Failed to clone PTY reader: {e}")))?;
        let writer = pair
            .master
            .take_writer()
            .map_err(|e| AppError::Message(format!("Failed to get PTY writer: {e}")))?;

        let session_id = format!("local-{}", Uuid::new_v4());
        {
            let mut guard = self
                .sessions
                .lock()
                .map_err(|_| AppError::Message("PTY lock poisoned".into()))?;
            guard.insert(
                session_id.clone(),
                PtySession {
                    writer,
                    master: pair.master,
                    child,
                },
            );
        }

        let _ = on_event.send(TerminalStreamEvent::Status {
            status: "connected".into(),
            message: Some(shell),
        });

        let sessions_ref = self.sessions.clone();
        let sid = session_id.clone();
        std::thread::spawn(move || {
            let mut buf = [0u8; 8192];
            loop {
                match reader.read(&mut buf) {
                    Ok(0) => break,
                    Ok(n) => {
                        if on_event
                            .send(TerminalStreamEvent::Data {
                                data: buf[..n].to_vec(),
                            })
                            .is_err()
                        {
                            break;
                        }
                    }
                    Err(_) => break,
                }
            }
            let _ = on_event.send(TerminalStreamEvent::Closed {
                reason: Some("Shell exited".into()),
            });
            if let Ok(mut guard) = sessions_ref.lock() {
                if let Some(mut s) = guard.remove(&sid) {
                    let _ = s.child.kill();
                }
            }
        });

        Ok(session_id)
    }

    pub fn write(&self, session_id: &str, data: &[u8]) -> AppResult<()> {
        let mut guard = self
            .sessions
            .lock()
            .map_err(|_| AppError::Message("PTY lock poisoned".into()))?;
        let session = guard
            .get_mut(session_id)
            .ok_or_else(|| AppError::Message("Local terminal session not found".into()))?;
        session.writer.write_all(data)?;
        session.writer.flush()?;
        Ok(())
    }

    pub fn resize(&self, session_id: &str, cols: u16, rows: u16) -> AppResult<()> {
        let guard = self
            .sessions
            .lock()
            .map_err(|_| AppError::Message("PTY lock poisoned".into()))?;
        if let Some(session) = guard.get(session_id) {
            session
                .master
                .resize(PtySize {
                    rows: rows.max(4),
                    cols: cols.max(10),
                    pixel_width: 0,
                    pixel_height: 0,
                })
                .map_err(|e| AppError::Message(format!("Failed to resize PTY: {e}")))?;
        }
        Ok(())
    }

    pub fn close(&self, session_id: &str) -> AppResult<()> {
        let mut guard = self
            .sessions
            .lock()
            .map_err(|_| AppError::Message("PTY lock poisoned".into()))?;
        if let Some(mut session) = guard.remove(session_id) {
            let _ = session.child.kill();
        }
        Ok(())
    }
}
