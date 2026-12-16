use std::fs::{self, File};
use std::io::Read;
use std::path::PathBuf;

use crate::error::AppResult;
use crate::models::ImportedSshHost;
use crate::vault::read_bounded_regular_file;

const MAX_SSH_CONFIG_BYTES: u64 = 1024 * 1024;
const MAX_KEY_HEADER_BYTES: u64 = 512;

fn expand_tilde(path: &str) -> String {
    if let Some(rest) = path.strip_prefix("~/") {
        if let Some(home) = dirs::home_dir() {
            return home.join(rest).to_string_lossy().to_string();
        }
    }
    path.to_string()
}

pub fn parse_ssh_config() -> AppResult<Vec<ImportedSshHost>> {
    let Some(home) = dirs::home_dir() else {
        return Ok(vec![]);
    };
    let config_path = home.join(".ssh").join("config");
    if !config_path.exists() {
        return Ok(vec![]);
    }

    let content = read_bounded_regular_file(&config_path, MAX_SSH_CONFIG_BYTES)?;
    Ok(parse_ssh_config_str(&content))
}

pub fn parse_ssh_config_str(content: &str) -> Vec<ImportedSshHost> {
    let default_user = std::env::var("USER").unwrap_or_else(|_| "root".to_string());

    let mut hosts: Vec<ImportedSshHost> = Vec::new();
    let mut current_aliases: Vec<String> = Vec::new();
    let mut hostname: Option<String> = None;
    let mut port: u16 = 22;
    let mut username: Option<String> = None;
    let mut identity_file: Option<String> = None;

    let flush = |aliases: &mut Vec<String>,
                 hostname: &mut Option<String>,
                 port: &mut u16,
                 username: &mut Option<String>,
                 identity_file: &mut Option<String>,
                 out: &mut Vec<ImportedSshHost>| {
        for alias in aliases.drain(..) {
            if alias.contains('*') || alias.contains('?') || alias.starts_with('!') {
                continue;
            }
            let target_host = hostname.clone().unwrap_or_else(|| alias.clone());
            out.push(ImportedSshHost {
                alias,
                hostname: target_host,
                port: *port,
                username: username.clone().unwrap_or_else(|| default_user.clone()),
                identity_file: identity_file.clone(),
            });
        }
        *hostname = None;
        *port = 22;
        *username = None;
        *identity_file = None;
    };

    for raw_line in content.lines() {
        let line = raw_line.split('#').next().unwrap_or("").trim();
        if line.is_empty() {
            continue;
        }
        let mut parts = line.splitn(2, |c: char| c.is_whitespace() || c == '=');
        let key = parts.next().unwrap_or("").trim().to_lowercase();
        let val = parts
            .next()
            .unwrap_or("")
            .trim()
            .trim_start_matches('=')
            .trim()
            .trim_matches('"');

        if key == "host" {
            flush(
                &mut current_aliases,
                &mut hostname,
                &mut port,
                &mut username,
                &mut identity_file,
                &mut hosts,
            );
            current_aliases = val
                .split_whitespace()
                .map(|s| s.to_string())
                .collect();
        } else if !current_aliases.is_empty() {
            match key.as_str() {
                "hostname" => hostname = Some(val.to_string()),
                "port" => {
                    if let Ok(p) = val.parse::<u16>() {
                        port = p;
                    }
                }
                "user" => username = Some(val.to_string()),
                "identityfile" => {
                    if identity_file.is_none() {
                        identity_file = Some(expand_tilde(val));
                    }
                }
                _ => {}
            }
        }
    }

    flush(
        &mut current_aliases,
        &mut hostname,
        &mut port,
        &mut username,
        &mut identity_file,
        &mut hosts,
    );

    hosts
}

pub fn list_local_ssh_key_paths() -> Vec<String> {
    let Some(home) = dirs::home_dir() else {
        return vec![];
    };
    let ssh_dir: PathBuf = home.join(".ssh");
    let Ok(entries) = fs::read_dir(&ssh_dir) else {
        return vec![];
    };

    let mut result = Vec::new();
    for entry in entries.flatten() {
        let path = entry.path();
        if !path.is_file() {
            continue;
        }
        let Some(name) = path.file_name().and_then(|s| s.to_str()) else {
            continue;
        };
        if name.ends_with(".pub")
            || name == "config"
            || name == "known_hosts"
            || name == "known_hosts.old"
            || name == "authorized_keys"
            || name.starts_with('.')
        {
            continue;
        }
        if let Ok(meta) = fs::metadata(&path) {
            if !meta.is_file() || meta.len() > 64 * 1024 {
                continue;
            }
        } else {
            continue;
        }
        if let Ok(file) = File::open(&path) {
            let mut head_bytes = Vec::with_capacity(MAX_KEY_HEADER_BYTES as usize);
            if file.take(MAX_KEY_HEADER_BYTES).read_to_end(&mut head_bytes).is_ok() {
                let head = String::from_utf8_lossy(&head_bytes);
                if head.contains("PRIVATE KEY") {
                    result.push(path.to_string_lossy().to_string());
                }
            }
        }
    }
    result.sort();
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_hosts_and_skips_wildcards() {
        let cfg = r#"
# Global defaults
Host *
    ServerAliveInterval 60

Host prod-api
    HostName 10.0.1.50
    User deploy
    Port 2222
    IdentityFile ~/.ssh/id_ed25519

Host staging
    HostName 10.0.2.10
    User ubuntu
"#;
        let parsed = parse_ssh_config_str(cfg);
        assert_eq!(parsed.len(), 2);
        assert_eq!(parsed[0].alias, "prod-api");
        assert_eq!(parsed[0].hostname, "10.0.1.50");
        assert_eq!(parsed[0].port, 2222);
        assert_eq!(parsed[0].username, "deploy");
        assert!(parsed[0].identity_file.as_deref().unwrap().ends_with(".ssh/id_ed25519"));
        assert_eq!(parsed[1].alias, "staging");
        assert_eq!(parsed[1].port, 22);
    }
}
