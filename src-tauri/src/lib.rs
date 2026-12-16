mod commands;
mod config_import;
mod error;
mod export_import;
mod fonts;
mod models;
mod pty;
mod ssh;
mod vault;

use commands::AppState;
use pty::LocalPtyManager;
use ssh::SshManager;
use vault::VaultManager;

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let vault = VaultManager::open().expect("failed to open ordina-ssh vault database");
    let state = AppState {
        vault,
        pty: LocalPtyManager::new(),
        ssh: SshManager::new(),
    };

    tauri::Builder::default()
        .manage(state)
        .invoke_handler(tauri::generate_handler![
            commands::vault_status,
            commands::vault_init,
            commands::vault_unlock,
            commands::vault_unlock_keyring,
            commands::vault_lock,
            commands::list_groups,
            commands::save_group,
            commands::delete_group,
            commands::list_hosts,
            commands::save_host,
            commands::delete_host,
            commands::list_ssh_keys,
            commands::save_ssh_key,
            commands::delete_ssh_key,
            commands::discover_local_ssh_keys,
            commands::list_known_hosts,
            commands::delete_known_host,
            commands::respond_host_key,
            commands::parse_ssh_config,
            commands::export_encrypted_backup,
            commands::pick_backup_file,
            commands::import_encrypted_backup,
            commands::preview_openssh_config,
            commands::export_openssh_config_file,
            commands::list_snippets,
            commands::save_snippet,
            commands::delete_snippet,
            commands::get_setting,
            commands::set_setting,
            commands::list_system_fonts,
            commands::open_external_url,
            commands::clipboard_write,
            commands::clipboard_read,
            commands::spawn_local_terminal,
            commands::connect_ssh_session,
            commands::terminal_write,
            commands::terminal_resize,
            commands::terminal_close,
        ])
        .run(tauri::generate_context!())
        .expect("error while running ordina-ssh application");
}
