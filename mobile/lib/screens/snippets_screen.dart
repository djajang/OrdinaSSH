import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/ordina_theme.dart';

class SnippetsScreen extends StatefulWidget {
  const SnippetsScreen({super.key});

  @override
  State<SnippetsScreen> createState() => _SnippetsScreenState();
}

class _SnippetsScreenState extends State<SnippetsScreen> {
  String _query = '';

  Future<void> _showSnippetSheet(BuildContext context, {SshSnippet? existing}) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _SnippetFormSheet(existing: existing),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;
    final q = _query.trim().toLowerCase();
    final filtered = state.snippets.where((s) {
      if (q.isEmpty) return true;
      return s.name.toLowerCase().contains(q) ||
          s.command.toLowerCase().contains(q) ||
          s.description.toLowerCase().contains(q);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: Text('Snippets', style: OrdinaTypography.display(22, color: cs.onSurface)),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              onChanged: (v) => setState(() => _query = v),
              decoration: const InputDecoration(
                hintText: 'Cari snippet perintah...',
                prefixIcon: Icon(Icons.search_rounded),
              ),
            ),
          ),
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Text(
                      'Tidak ada snippet ditemukan.',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, idx) {
                      final snip = filtered[idx];
                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      snip.name,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium
                                          ?.copyWith(fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Jalankan di terminal aktif',
                                    icon: Icon(
                                      snip.autoExecute
                                          ? Icons.play_circle_fill_rounded
                                          : Icons.content_paste_go_rounded,
                                      color: cs.primary,
                                    ),
                                    onPressed: () => state.runSnippetInActiveTerminal(snip),
                                  ),
                                  PopupMenuButton<String>(
                                    onSelected: (v) {
                                      if (v == 'edit') _showSnippetSheet(context, existing: snip);
                                      if (v == 'delete') state.deleteSnippet(snip.id);
                                    },
                                    itemBuilder: (_) => const [
                                      PopupMenuItem(value: 'edit', child: Text('Edit')),
                                      PopupMenuItem(value: 'delete', child: Text('Hapus')),
                                    ],
                                  ),
                                ],
                              ),
                              if (snip.description.isNotEmpty) ...[
                                Text(
                                  snip.description,
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(color: cs.onSurfaceVariant),
                                ),
                                const SizedBox(height: 8),
                              ],
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: cs.surfaceContainerLow,
                                  borderRadius: BorderRadius.circular(OrdinaRadii.xs),
                                ),
                                child: Text(
                                  snip.command,
                                  style: OrdinaTypography.mono(12, color: cs.onSurface),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showSnippetSheet(context),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Snippet Baru'),
      ),
    );
  }
}

class _SnippetFormSheet extends StatefulWidget {
  const _SnippetFormSheet({this.existing});

  final SshSnippet? existing;

  @override
  State<_SnippetFormSheet> createState() => _SnippetFormSheetState();
}

class _SnippetFormSheetState extends State<_SnippetFormSheet> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _cmdCtrl;
  late final TextEditingController _descCtrl;
  late bool _autoExec;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.existing?.name ?? '');
    _cmdCtrl = TextEditingController(text: widget.existing?.command ?? '');
    _descCtrl = TextEditingController(text: widget.existing?.description ?? '');
    _autoExec = widget.existing?.autoExecute ?? true;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _cmdCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_nameCtrl.text.trim().isEmpty || _cmdCtrl.text.trim().isEmpty) return;
    await context.read<AppState>().saveSnippet(
          id: widget.existing?.id,
          name: _nameCtrl.text.trim(),
          command: _cmdCtrl.text,
          description: _descCtrl.text.trim(),
          autoExecute: _autoExec,
        );
    if (mounted) Navigator.pop(context);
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
              widget.existing == null ? 'Tambah Snippet' : 'Edit Snippet',
              style: OrdinaTypography.display(22, color: cs.onSurface),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: 'Nama Snippet *'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _cmdCtrl,
              maxLines: 3,
              style: OrdinaTypography.mono(13),
              decoration: const InputDecoration(
                labelText: 'Perintah Shell *',
                hintText: 'contoh: docker ps -a',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _descCtrl,
              decoration: const InputDecoration(labelText: 'Deskripsi (opsional)'),
            ),
            const SizedBox(height: 6),
            SwitchListTile(
              value: _autoExec,
              onChanged: (v) => setState(() => _autoExec = v),
              contentPadding: EdgeInsets.zero,
              title: const Text('Langsung eksekusi (tekan Enter otomatis)'),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: _save,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: const StadiumBorder(),
              ),
              icon: const Icon(Icons.save_rounded),
              label: const Text('Simpan Snippet'),
            ),
          ],
        ),
      ),
    );
  }
}
