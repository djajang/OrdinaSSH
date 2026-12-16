import { api } from "../api/tauri";
import type { TerminalSettings } from "../types";

export const DEFAULT_TERMINAL_SETTINGS: TerminalSettings = {
  uiTheme: "light",
  fontFamily: "Source Code Pro",
  fontSize: 14,
  lineHeight: 1.25,
  letterSpacing: 0,
  cursorStyle: "bar",
  cursorBlink: true,
  themeId: "ordina-light",
  scrollback: 5000,
  copyOnSelect: false,
  rightClickPaste: false,
  useWebgl: true,
  stitchThemeMigrated: true,
};

const SETTINGS_KEY = "terminal_settings_v1";

function applyUiTheme(mode: "dark" | "light") {
  if (typeof document !== "undefined") {
    document.documentElement.dataset.theme = mode;
  }
}

class SettingsStore {
  terminal = $state<TerminalSettings>({ ...DEFAULT_TERMINAL_SETTINGS });
  systemFonts = $state<string[]>([]);
  loaded = $state(false);

  async load() {
    applyUiTheme(this.terminal.uiTheme);
    try {
      const [saved, fonts] = await Promise.all([
        api.getSetting(SETTINGS_KEY),
        api.listSystemFonts(),
      ]);
      this.systemFonts = fonts;
      if (saved) {
        const parsed = JSON.parse(saved) as Partial<TerminalSettings>;
        const merged: TerminalSettings = {
          ...DEFAULT_TERMINAL_SETTINGS,
          ...parsed,
        };
        if (!parsed.stitchThemeMigrated) {
          merged.uiTheme = "light";
          if (!parsed.themeId || parsed.themeId === "ordina-dark") {
            merged.themeId = "ordina-light";
          }
          merged.stitchThemeMigrated = true;
          api.setSetting(SETTINGS_KEY, JSON.stringify(merged)).catch(() => {});
        }
        this.terminal = merged;
      } else if (fonts.length > 0) {
        const preferred = [
          "Source Code Pro",
          "JetBrainsMono Nerd Font",
          "JetBrains Mono",
          "MesloLGS NF",
          "FiraCode Nerd Font",
          "Fira Code",
          "Hack Nerd Font",
          "Hack",
          "Ubuntu Sans Mono",
          "Ubuntu Mono",
          "DejaVu Sans Mono",
        ];
        const match = preferred.find((p) =>
          fonts.some((f) => f.toLowerCase() === p.toLowerCase()),
        );
        if (match) {
          this.terminal.fontFamily = match;
        }
      }
      applyUiTheme(this.terminal.uiTheme);
    } catch (err) {
      console.error("Failed loading settings:", err);
    } finally {
      this.loaded = true;
    }
  }

  async update(patch: Partial<TerminalSettings>) {
    this.terminal = { ...this.terminal, ...patch };
    if (patch.uiTheme) {
      applyUiTheme(patch.uiTheme);
    }
    try {
      await api.setSetting(SETTINGS_KEY, JSON.stringify(this.terminal));
    } catch (err) {
      console.error("Failed saving settings:", err);
    }
  }

  async toggleUiTheme() {
    const next = this.terminal.uiTheme === "dark" ? "light" : "dark";
    const patch: Partial<TerminalSettings> = { uiTheme: next };
    // Auto-sync Ordina Dark <-> Ordina Light terminal theme if user is on an Ordina theme
    if (this.terminal.themeId === "ordina-dark" && next === "light") {
      patch.themeId = "ordina-light";
    } else if (this.terminal.themeId === "ordina-light" && next === "dark") {
      patch.themeId = "ordina-dark";
    }
    await this.update(patch);
  }

  async reset() {
    await this.update({ ...DEFAULT_TERMINAL_SETTINGS });
  }
}

export const settingsStore = new SettingsStore();
