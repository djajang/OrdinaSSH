import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../services/backup_service.dart';
import '../services/crypto_service.dart';
import '../state/app_state.dart';
import '../theme/ordina_theme.dart';

Future<void> showExportImportSheet(BuildContext context, {int initialTab = 0}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _ExportImportSheet(initialTab: initialTab),
  );
}

class _ExportImportSheet extends StatefulWidget {
  const _ExportImportSheet({required this.initialTab});

  final int initialTab;

  @override
  State<_ExportImportSheet> createState() => _ExportImportSheetState();
}

class _ExportImportSheetState extends State<_ExportImportSheet> {
  late int _tab; // 0 = Export, 1 = Import
  String _exportFormat = 'ordina'; // 'ordina' | 'openssh'
  final _exportPassCtrl = TextEditingController();
  final _exportConfirmCtrl = TextEditingController();
  bool _includeCredentials = true;
  bool _includeSnippets = true;
  bool _includeSettings = true;

  PickedMobileBackupFile? _pickedFile;
  final _importPassCtrl = TextEditingController();
  ImportSummary? _importSummary;

  bool _obscure = true;
  bool _busy = false;
  String? _error;
  String? _success;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab;
  }

  @override
  void dispose() {
    _exportPassCtrl.dispose();
    _exportConfirmCtrl.dispose();
    _importPassCtrl.dispose();
    super.dispose();
  }

  Future<void> _doExport() async {
    setState(() {
      _busy = true;
      _error = null;
      _success = null;
    });
    try {
      final state = context.read<AppState>();
      if (_exportFormat == 'ordina') {
        final pw = _exportPassCtrl.text;
        if (pw.runes.length < OrdinaCrypto.minMasterPasswordLen) {
          throw ArgumentError(
            'Passphrase backup minimal ${OrdinaCrypto.minMasterPasswordLen} karakter.',
          );
        }
        if (pw != _exportConfirmCtrl.text) {
          throw ArgumentError('Konfirmasi passphrase tidak cocok.');
        }
        await state.exportEncryptedBackup(
          passphrase: pw,
          includeCredentials: _includeCredentials,
          includeSnippets: _includeSnippets,
          includeSettings: _includeSettings,
        );
        setState(() => _success = 'File backup .ordina berhasil dibuat dan siap dibagikan/disimpan.');
      } else {
        await state.exportOpensshConfig();
        setState(() => _success = 'File OpenSSH .sshconfig berhasil dibuat.');
      }
    } catch (e) {
      setState(() => _error = e.toString().replaceFirst('Invalid argument(s): ', '').replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickFile() async {
    setState(() {
      _error = null;
      _importSummary = null;
    });
    try {
      final picked = await BackupService.pickBackupFile();
      if (picked != null && mounted) {
        setState(() => _pickedFile = picked);
      }
    } catch (e) {
      setState(() => _error = e.toString());
    }
  }

  Future<void> _doImport() async {
    final file = _pickedFile;
    if (file == null) return;
    setState(() {
      _busy = true;
      _error = null;
      _importSummary = null;
    });
    try {
      final state = context.read<AppState>();
      final summary = await state.importBackupContent(
        content: file.content,
        format: file.format,
        passphrase: file.format == 'ordina' ? _importPassCtrl.text : null,
      );
      if (mounted) {
        setState(() => _importSummary = summary);
      }
    } catch (e) {
      setState(() => _error = e.toString().replaceFirst('Bad state: ', '').replaceFirst('Invalid argument(s): ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, bottomInset + 20),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Export & Import Koneksi',
              style: OrdinaTypography.display(22, color: cs.onSurface),
            ),
            const SizedBox(height: 4),
            Text(
              '100% kompatibel antara Ordina SSH Desktop & Mobile.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 14),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, label: Text('Export'), icon: Icon(Icons.upload_rounded, size: 18)),
                ButtonSegment(value: 1, label: Text('Import'), icon: Icon(Icons.download_rounded, size: 18)),
              ],
              selected: {_tab},
              onSelectionChanged: _busy
                  ? null
                  : (s) => setState(() {
                        _tab = s.first;
                        _error = null;
                        _success = null;
                      }),
            ),
            const SizedBox(height: 16),
            if (_tab == 0) _buildExportTab(context, cs) else _buildImportTab(context, cs),
          ],
        ),
      ),
    );
  }

  Widget _buildExportTab(BuildContext context, ColorScheme cs) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'ordina', label: Text('.ordina Terenkripsi')),
            ButtonSegment(value: 'openssh', label: Text('OpenSSH Config')),
          ],
          selected: {_exportFormat},
          onSelectionChanged: _busy ? null : (s) => setState(() => _exportFormat = s.first),
        ),
        const SizedBox(height: 14),
        if (_exportFormat == 'ordina') ...[
          TextField(
            controller: _exportPassCtrl,
            obscureText: _obscure,
            enabled: !_busy,
            decoration: InputDecoration(
              labelText: 'Passphrase Backup (min. 10 karakter)',
              suffixIcon: IconButton(
                onPressed: () => setState(() => _obscure = !_obscure),
                icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
              ),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _exportConfirmCtrl,
            obscureText: _obscure,
            enabled: !_busy,
            decoration: const InputDecoration(labelText: 'Konfirmasi Passphrase'),
          ),
          const SizedBox(height: 8),
          CheckboxListTile(
            value: _includeCredentials,
            onChanged: _busy ? null : (v) => setState(() => _includeCredentials = v ?? true),
            contentPadding: EdgeInsets.zero,
            title: const Text('Sertakan password & SSH private key'),
          ),
          CheckboxListTile(
            value: _includeSnippets,
            onChanged: _busy ? null : (v) => setState(() => _includeSnippets = v ?? true),
            contentPadding: EdgeInsets.zero,
            title: const Text('Sertakan snippets'),
          ),
          CheckboxListTile(
            value: _includeSettings,
            onChanged: _busy ? null : (v) => setState(() => _includeSettings = v ?? true),
            contentPadding: EdgeInsets.zero,
            title: const Text('Sertakan pengaturan tampilan'),
          ),
        ] else ...[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLow,
              borderRadius: BorderRadius.circular(OrdinaRadii.sm),
            ),
            child: Text(
              'Format OpenSSH (.sshconfig) hanya mengekspor hostname, port, username, dan keepalive. Password & private key tidak pernah dimasukkan demi keamanan.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: TextStyle(color: cs.error, fontSize: 13)),
        ],
        if (_success != null) ...[
          const SizedBox(height: 12),
          Text(_success!, style: TextStyle(color: cs.secondary, fontSize: 13)),
        ],
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _busy ? null : _doExport,
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: const StadiumBorder(),
          ),
          icon: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.ios_share_rounded),
          label: Text(_busy ? 'Mengenkripsi...' : 'Export & Bagikan File'),
        ),
      ],
    );
  }

  Widget _buildImportTab(BuildContext context, ColorScheme cs) {
    final file = _pickedFile;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          onPressed: _busy ? null : _pickFile,
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OrdinaRadii.sm)),
          ),
          icon: const Icon(Icons.folder_open_rounded),
          label: Text(file == null ? 'Pilih File .ordina atau .sshconfig' : file.filename),
        ),
        if (file != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLow,
              borderRadius: BorderRadius.circular(OrdinaRadii.sm),
            ),
            child: Row(
              children: [
                Icon(
                  file.format == 'ordina' ? Icons.enhanced_encryption_rounded : Icons.description_outlined,
                  color: cs.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    file.format == 'ordina'
                        ? 'Terdeteksi: Backup Terenkripsi Ordina (.ordina)'
                        : 'Terdeteksi: Konfigurasi OpenSSH (.sshconfig)',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
          if (file.format == 'ordina') ...[
            const SizedBox(height: 12),
            TextField(
              controller: _importPassCtrl,
              obscureText: _obscure,
              enabled: !_busy,
              decoration: InputDecoration(
                labelText: 'Passphrase Backup',
                suffixIcon: IconButton(
                  onPressed: () => setState(() => _obscure = !_obscure),
                  icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                ),
              ),
              onSubmitted: (_) => _doImport(),
            ),
          ],
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: TextStyle(color: cs.error, fontSize: 13)),
        ],
        if (_importSummary != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cs.secondary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(OrdinaRadii.sm),
              border: Border.all(color: cs.secondary.withValues(alpha: 0.4)),
            ),
            child: Text(
              'Import selesai:\n'
              '• ${_importSummary!.hostsAdded} host ditambahkan (${_importSummary!.hostsSkipped} duplikat dilewati)\n'
              '• ${_importSummary!.groupsAdded} folder, ${_importSummary!.keysAdded} SSH key, ${_importSummary!.snippetsAdded} snippet',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.45),
            ),
          ),
        ],
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: (_busy || file == null) ? null : _doImport,
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: const StadiumBorder(),
          ),
          icon: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.download_done_rounded),
          label: Text(_busy ? 'Mengimpor...' : 'Mulai Import ke Vault'),
        ),
      ],
    );
  }
}
