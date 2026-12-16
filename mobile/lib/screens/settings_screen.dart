import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../theme/ordina_theme.dart';
import 'export_import_sheet.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final settings = state.settings;
    final cs = Theme.of(context).colorScheme;
    final previewTheme = OrdinaTerminalThemes.byId(settings.themeId);

    return Scaffold(
      appBar: AppBar(
        title: Text('Pengaturan', style: OrdinaTypography.display(22, color: cs.onSurface)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          // Tampilan Aplikasi
          _SectionTitle(title: 'Tampilan Ordina'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Mode Aplikasi', style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 10),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(
                        value: 'dark',
                        label: Text('Ordina Dark'),
                        icon: Icon(Icons.dark_mode_outlined, size: 18),
                      ),
                      ButtonSegment(
                        value: 'light',
                        label: Text('Ordina Light'),
                        icon: Icon(Icons.light_mode_outlined, size: 18),
                      ),
                    ],
                    selected: {settings.uiTheme},
                    onSelectionChanged: (s) {
                      final mode = s.first;
                      var nextTermTheme = settings.themeId;
                      if (mode == 'light' && settings.themeId == 'ordina-dark') {
                        nextTermTheme = 'ordina-light';
                      } else if (mode == 'dark' && settings.themeId == 'ordina-light') {
                        nextTermTheme = 'ordina-dark';
                      }
                      state.updateSettings(
                        settings.copyWith(uiTheme: mode, themeId: nextTermTheme),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Backup & Sinkronisasi Manual
          _SectionTitle(title: 'Export & Import Backup'),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor: cs.primary.withValues(alpha: 0.14),
                    child: Icon(Icons.enhanced_encryption_rounded, color: cs.primary),
                  ),
                  title: const Text('Export Koneksi (.ordina / .sshconfig)'),
                  subtitle: const Text('Terenkripsi Argon2id + AES-256-GCM, kompatibel Desktop'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showExportImportSheet(context, initialTab: 0),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor: cs.secondary.withValues(alpha: 0.14),
                    child: Icon(Icons.download_rounded, color: cs.secondary),
                  ),
                  title: const Text('Import Backup dari Ordina Desktop / SSH Config'),
                  subtitle: const Text('Merge otomatis tanpa duplikat host'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showExportImportSheet(context, initialTab: 1),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Terminal Appearance + Live Preview
          _SectionTitle(title: 'Terminal'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: previewTheme.background,
                      borderRadius: BorderRadius.circular(OrdinaRadii.sm),
                      border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.5)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'deploy@prod-sg:~\$ uptime',
                          style: OrdinaTypography.mono(
                            settings.fontSize,
                            color: previewTheme.green,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          ' 14:22:08 up 42 days, 3 users, load: 0.14, 0.18',
                          style: OrdinaTypography.mono(
                            settings.fontSize,
                            color: previewTheme.foreground,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '● docker-api  Up 12 days  0.0.0.0:443->8443/tcp',
                          style: OrdinaTypography.mono(
                            settings.fontSize,
                            color: previewTheme.blue,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Ukuran Font Terminal'),
                      Text(
                        '${settings.fontSize.toStringAsFixed(1)} pt',
                        style: OrdinaTypography.mono(13, color: cs.primary),
                      ),
                    ],
                  ),
                  Slider(
                    value: settings.fontSize,
                    min: 9.0,
                    max: 22.0,
                    divisions: 26,
                    onChanged: (v) => state.updateSettings(settings.copyWith(fontSize: v)),
                  ),
                  const SizedBox(height: 8),
                  Text('Tema Warna Terminal', style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: OrdinaTerminalThemes.presets.map((preset) {
                      final selected = preset.id == settings.themeId;
                      return ChoiceChip(
                        avatar: CircleAvatar(
                          backgroundColor: preset.theme.background,
                          child: Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: preset.theme.blue,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                        label: Text(preset.name),
                        selected: selected,
                        onSelected: (_) =>
                            state.updateSettings(settings.copyWith(themeId: preset.id)),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Keamanan Vault
          _SectionTitle(title: 'Keamanan Vault'),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  value: settings.biometricUnlock,
                  onChanged: state.biometricsAvailable
                      ? (v) => state.updateSettings(settings.copyWith(biometricUnlock: v))
                      : null,
                  title: const Text('Kunci dengan Biometrik'),
                  subtitle: Text(
                    state.biometricsAvailable
                        ? 'Wajibkan Sidik Jari / Face ID saat membuka aplikasi'
                        : 'Biometrik tidak tersedia di perangkat ini',
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(Icons.lock_outline_rounded, color: cs.error),
                  title: Text('Kunci Vault Sekarang', style: TextStyle(color: cs.error, fontWeight: FontWeight.w600)),
                  subtitle: const Text('Menutup semua sesi SSH aktif dan menghapus kunci dari RAM'),
                  onTap: state.lockVault,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          fontSize: 11.5,
          letterSpacing: 0.9,
          fontWeight: FontWeight.w700,
          color: cs.onSurfaceVariant,
        ),
      ),
    );
  }
}
