use std::collections::BTreeSet;
use std::path::Path;
use std::process::Command;

fn resolve_fc_list_path() -> Option<&'static str> {
    [
        "/usr/bin/fc-list",
        "/bin/fc-list",
        "/usr/local/bin/fc-list",
        "/opt/homebrew/bin/fc-list",
    ]
    .into_iter()
    .find(|p| Path::new(p).is_file())
}

#[cfg(target_os = "macos")]
fn collect_macos_fonts(fonts: &mut BTreeSet<String>) {
    for builtin in [
        "SF Mono",
        "Menlo",
        "Monaco",
        "Courier New",
        "Andale Mono",
        "Source Code Pro",
        "JetBrains Mono",
        "Fira Code",
    ] {
        fonts.insert(builtin.to_string());
    }

    let mut font_dirs = vec![
        std::path::PathBuf::from("/System/Library/Fonts"),
        std::path::PathBuf::from("/Library/Fonts"),
    ];
    if let Some(home) = dirs::home_dir() {
        font_dirs.push(home.join("Library/Fonts"));
    }

    for dir in font_dirs {
        if let Ok(entries) = std::fs::read_dir(dir) {
            for entry in entries.flatten() {
                let path = entry.path();
                let ext_ok = path
                    .extension()
                    .and_then(|e| e.to_str())
                    .is_some_and(|e| matches!(e.to_ascii_lowercase().as_str(), "ttf" | "otf" | "ttc"));
                if !ext_ok {
                    continue;
                }
                if let Some(stem) = path.file_stem().and_then(|s| s.to_str()) {
                    let family = stem
                        .split('-')
                        .next()
                        .unwrap_or(stem)
                        .replace('_', " ")
                        .trim()
                        .to_string();
                    let lower = family.to_lowercase();
                    if lower.contains("mono")
                        || lower.contains("nerd")
                        || lower.contains("code")
                        || lower.contains("hack")
                        || lower.contains("fira")
                        || lower.contains("jetbrains")
                        || lower.contains("meslo")
                        || lower.contains("menlo")
                        || lower.contains("monaco")
                    {
                        fonts.insert(family);
                    }
                }
            }
        }
    }
}

pub fn list_monospace_fonts() -> Vec<String> {
    let mut fonts = BTreeSet::new();

    #[cfg(target_os = "macos")]
    collect_macos_fonts(&mut fonts);

    if let Some(fc_list) = resolve_fc_list_path() {
        if let Ok(output) = Command::new(fc_list)
            .args([":spacing=100", "family"])
            .output()
        {
            if output.status.success() {
                let stdout = String::from_utf8_lossy(&output.stdout);
                for line in stdout.lines() {
                    for part in line.split(',') {
                        let trimmed = part.trim();
                        if !trimmed.is_empty() {
                            fonts.insert(trimmed.to_string());
                        }
                    }
                }
            }
        }

        // Also include Nerd Fonts that might not declare spacing=100
        if let Ok(output) = Command::new(fc_list).args([":", "family"]).output() {
            if output.status.success() {
                let stdout = String::from_utf8_lossy(&output.stdout);
                for line in stdout.lines() {
                    for part in line.split(',') {
                        let trimmed = part.trim();
                        let lower = trimmed.to_lowercase();
                        if lower.contains("mono")
                            || lower.contains("nerd")
                            || lower.contains("code")
                            || lower.contains("hack")
                            || lower.contains("fira")
                            || lower.contains("jetbrains")
                            || lower.contains("meslo")
                            || lower.contains("consolas")
                            || lower.contains("ubuntu mono")
                        {
                            fonts.insert(trimmed.to_string());
                        }
                    }
                }
            }
        }
    }

    if fonts.is_empty() {
        return vec![
            "JetBrains Mono".to_string(),
            "Hack".to_string(),
            "Fira Code".to_string(),
            "Ubuntu Mono".to_string(),
            "DejaVu Sans Mono".to_string(),
            "monospace".to_string(),
        ];
    }

    let mut result: Vec<String> = fonts.into_iter().collect();
    if !result.iter().any(|f| f == "monospace") {
        result.push("monospace".to_string());
    }
    result
}
