# Ordina SSH

Lightweight, local-first Linux desktop SSH manager inspired by Termius — built with **Tauri v2**, **Rust (`russh` + `portable-pty`)**, **Svelte 5**, **Tailwind CSS**, and **xterm.js**.

## Features

- **Multi-Tab & Recursive Split Panes**: Open multiple SSH and local shell sessions, split horizontally or vertically with draggable dividers, double-click tabs to rename, and middle-click to close.
- **Pure Rust SSH Engine (`russh`)**: Supports Password (including PAM keyboard-interactive fallback), SSH Private Keys (+ passphrase), and `ssh-agent` (`SSH_AUTH_SOCK`), plus interactive SSH host key fingerprint verification (`known_hosts`).
- **Local Terminal Tab**: Launch your Kubuntu system shell (`$SHELL`) in any tab or split pane.
- **Encrypted Local Vault**: Credentials and private keys are encrypted at rest with **AES-256-GCM** + **Argon2id**, with optional auto-unlock via **KDE KWallet** (Linux Secret Service).
- **Host Manager & `~/.ssh/config` Importer**: Organize hosts by folders/groups, accent colors, and tags, or import directly from `~/.ssh/config` and `~/.ssh/`.
- **Snippets**: Save reusable commands and execute or paste them into the active terminal via the **Quick Snippets Drawer**.
- **Terminal Customization**: Auto-detects installed monospace & Nerd Fonts (`fc-list`), font size/line-height/letter-spacing, cursor styles, and 8 built-in color themes with live preview.

## Keyboard Shortcuts

| Shortcut | Action |
|---|---|
| `Ctrl+Shift+B` | Toggle persistent host sidebar (preserves `Ctrl+B` for `tmux`) |
| `Ctrl+K` | Quick Connect / Command Palette (hosts, local shell, snippets) |
| `Ctrl+Shift+S` | Toggle Snippets Drawer |
| `Ctrl+Shift+D` | Split active pane right (horizontal) |
| `Ctrl+Shift+E` | Split active pane down (vertical) |
| `Ctrl+Shift+F` | Search inside active terminal |
| `Ctrl+Shift+C` / `Ctrl+Shift+V` | Copy / Paste in terminal |
| `Ctrl+Tab` / `Ctrl+Shift+Tab` | Cycle between Vault and open tabs |

## Development & Build (Kubuntu / Ubuntu)

```bash
# Run in development mode
npm run tauri dev

# Type-check frontend
npm run check

# Run Rust tests
cargo test --manifest-path src-tauri/Cargo.toml

# Build production Linux packages (.deb & AppImage)
npm run tauri build
```

> **Note (Wayland / Nvidia):** If WebKitGTK shows blank rendering on Nvidia + Wayland, launch with:
> ```bash
> WEBKIT_DISABLE_DMABUF_RENDERER=1 npm run tauri dev
> ```
