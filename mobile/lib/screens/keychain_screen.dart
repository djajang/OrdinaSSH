import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../theme/ordina_theme.dart';

class KeychainScreen extends StatelessWidget {
  const KeychainScreen({super.key});

  Future<void> _showAddKeySheet(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => const _AddKeySheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text('Keychain', style: OrdinaTypography.display(22, color: cs.onSurface)),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'SSH Keys'),
              Tab(text: 'Known Hosts'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            // Tab 1: SSH Keys
            state.sshKeys.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.vpn_key_outlined, size: 48, color: cs.primary.withValues(alpha: 0.6)),
                          const SizedBox(height: 10),
                          Text('Belum ada SSH Key', style: OrdinaTypography.display(20, color: cs.onSurface)),
                          const SizedBox(height: 6),
                          Text(
                            'Import file private key (id_ed25519 / id_rsa / .pem) atau tempel langsung secara aman di vault.',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                    itemCount: state.sshKeys.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, idx) {
                      final k = state.sshKeys[idx];
                      return Card(
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: cs.primary.withValues(alpha: 0.14),
                            child: Icon(Icons.key_rounded, color: cs.primary),
                          ),
                          title: Text(k.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(
                            '${k.keyType}${k.hasPassphrase ? ' • Passphrase' : ''}',
                            style: OrdinaTypography.mono(12, color: cs.onSurfaceVariant),
                          ),
                          trailing: IconButton(
                            icon: Icon(Icons.delete_outline_rounded, color: cs.error),
                            onPressed: () => state.deleteSshKey(k.id),
                          ),
                        ),
                      );
                    },
                  ),
            // Tab 2: Known Hosts
            state.knownHosts.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Text(
                        'Belum ada host fingerprint yang dipercaya.\nFingerprint akan tercatat otomatis saat pertama kali terhubung ke server.',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    itemCount: state.knownHosts.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, idx) {
                      final kh = state.knownHosts[idx];
                      return Card(
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: cs.secondary.withValues(alpha: 0.14),
                            child: Icon(Icons.verified_user_outlined, color: cs.secondary),
                          ),
                          title: Text(kh.hostnamePort, style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(
                            '${kh.keyType}\n${kh.fingerprint}',
                            style: OrdinaTypography.mono(11.5, color: cs.onSurfaceVariant),
                          ),
                          isThreeLine: true,
                          trailing: IconButton(
                            icon: Icon(Icons.delete_outline_rounded, color: cs.error),
                            onPressed: () => state.deleteKnownHost(kh.hostnamePort, kh.keyType),
                          ),
                        ),
                      );
                    },
                  ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _showAddKeySheet(context),
          icon: const Icon(Icons.add_rounded),
          label: const Text('Import Key'),
        ),
      ),
    );
  }
}

class _AddKeySheet extends StatefulWidget {
  const _AddKeySheet();

  @override
  State<_AddKeySheet> createState() => _AddKeySheetState();
}

class _AddKeySheetState extends State<_AddKeySheet> {
  final _nameCtrl = TextEditingController();
  final _pemCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  String? _sourcePath;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _pemCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickKeyFile() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.any, withData: true);
    if (result == null || result.files.isEmpty) return;
    final f = result.files.first;
    final String content;
    if (f.bytes != null) {
      content = utf8.decode(f.bytes!);
    } else if (f.path != null) {
      content = await File(f.path!).readAsString();
    } else {
      return;
    }
    setState(() {
      if (_nameCtrl.text.trim().isEmpty) {
        _nameCtrl.text = f.name;
      }
      _pemCtrl.text = content.trim();
      _sourcePath = f.path;
      _error = null;
    });
  }

  Future<void> _save() async {
    if (_nameCtrl.text.trim().isEmpty || _pemCtrl.text.trim().isEmpty) {
      setState(() => _error = 'Nama key dan isi private key wajib diisi.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await context.read<AppState>().saveSshKey(
            name: _nameCtrl.text.trim(),
            privateKey: _pemCtrl.text.trim(),
            passphrase: _passCtrl.text.isEmpty ? null : _passCtrl.text,
            sourcePath: _sourcePath,
          );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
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
            Text('Import SSH Private Key', style: OrdinaTypography.display(22, color: cs.onSurface)),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _saving ? null : _pickKeyFile,
              icon: const Icon(Icons.upload_file_rounded),
              label: const Text('Pilih File Private Key (.pem / id_ed25519)'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Nama Key *',
                hintText: 'contoh: Prod Server Key',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _pemCtrl,
              maxLines: 5,
              style: OrdinaTypography.mono(12),
              decoration: const InputDecoration(
                labelText: 'Private Key (PEM / OpenSSH) *',
                hintText: '-----BEGIN OPENSSH PRIVATE KEY-----',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _passCtrl,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Passphrase (opsional)',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: TextStyle(color: cs.error, fontSize: 13)),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: const StadiumBorder(),
              ),
              icon: const Icon(Icons.save_rounded),
              label: const Text('Simpan ke Vault Terenkripsi'),
            ),
          ],
        ),
      ),
    );
  }
}
