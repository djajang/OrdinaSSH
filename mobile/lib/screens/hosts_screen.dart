import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/ordina_theme.dart';
import 'export_import_sheet.dart';
import 'host_form_sheet.dart';

class HostsScreen extends StatefulWidget {
  const HostsScreen({super.key});

  @override
  State<HostsScreen> createState() => _HostsScreenState();
}

class _HostsScreenState extends State<HostsScreen> {
  final _searchCtrl = TextEditingController();
  String _query = '';
  String? _selectedGroupId; // null = Semua

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _showAddFolderDialog(BuildContext context) async {
    final nameCtrl = TextEditingController();
    var selectedColor = OrdinaColors.hostPaletteHex.first;
    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Buat Folder Baru'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Nama Folder',
                  hintText: 'contoh: Production',
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                children: OrdinaColors.hostPaletteHex.map((hex) {
                  final sel = selectedColor == hex;
                  return GestureDetector(
                    onTap: () => setLocal(() => selectedColor = hex),
                    child: Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: OrdinaColors.fromHex(hex),
                        shape: BoxShape.circle,
                        border: sel ? Border.all(color: Colors.white, width: 2) : null,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Simpan'),
            ),
          ],
        ),
      ),
    );
    if (created == true && nameCtrl.text.trim().isNotEmpty && context.mounted) {
      await context.read<AppState>().saveGroup(
            name: nameCtrl.text.trim(),
            color: selectedColor,
          );
    }
    nameCtrl.dispose();
  }

  Future<void> _confirmDeleteHost(BuildContext context, SshHost host) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Host?'),
        content: Text('Host "${host.label}" (${host.addressLabel}) akan dihapus dari vault.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (ok == true && context.mounted) {
      await context.read<AppState>().deleteHost(host.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;
    final groupMap = {for (final g in state.groups) g.id: g};

    final q = _query.trim().toLowerCase();
    final filtered = state.hosts.where((h) {
      if (_selectedGroupId != null && h.groupId != _selectedGroupId) return false;
      if (q.isEmpty) return true;
      return h.label.toLowerCase().contains(q) ||
          h.hostname.toLowerCase().contains(q) ||
          h.username.toLowerCase().contains(q) ||
          h.tags.any((t) => t.toLowerCase().contains(q));
    }).toList();

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.asset(
                'assets/images/ordina_ssh_logo.png',
                width: 28,
                height: 28,
              ),
            ),
            const SizedBox(width: 10),
            Text('Ordina SSH', style: OrdinaTypography.display(22, color: cs.onSurface)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Export / Import',
            onPressed: () => showExportImportSheet(context),
            icon: const Icon(Icons.import_export_rounded),
          ),
          IconButton(
            tooltip: 'Tambah Folder',
            onPressed: () => _showAddFolderDialog(context),
            icon: const Icon(Icons.create_new_folder_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                hintText: 'Cari server, IP, user, atau tag...',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _query = '');
                        },
                        icon: const Icon(Icons.close_rounded),
                      )
                    : null,
              ),
            ),
          ),
          if (state.groups.isNotEmpty)
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text('Semua (${state.hosts.length})'),
                      selected: _selectedGroupId == null,
                      onSelected: (_) => setState(() => _selectedGroupId = null),
                    ),
                  ),
                  ...state.groups.map((g) {
                    final count = state.hosts.where((h) => h.groupId == g.id).length;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        avatar: CircleAvatar(
                          backgroundColor: OrdinaColors.fromHex(g.color),
                          radius: 5,
                        ),
                        label: Text('${g.name} ($count)'),
                        selected: _selectedGroupId == g.id,
                        onSelected: (_) => setState(
                          () => _selectedGroupId = _selectedGroupId == g.id ? null : g.id,
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ),
          const SizedBox(height: 4),
          Expanded(
            child: filtered.isEmpty
                ? _EmptyHostsView(
                    hasAnyHosts: state.hosts.isNotEmpty,
                    onAddHost: () => showHostFormSheet(context, initialGroupId: _selectedGroupId),
                    onImport: () => showExportImportSheet(context, initialTab: 1),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final host = filtered[index];
                      final group = host.groupId != null ? groupMap[host.groupId] : null;
                      return _HostCard(
                        host: host,
                        groupName: group?.name,
                        onConnect: () => state.connectHost(host),
                        onDuplicate: () => state.duplicateHost(host),
                        onEdit: () => showHostFormSheet(context, existing: host),
                        onDelete: () => _confirmDeleteHost(context, host),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => showHostFormSheet(context, initialGroupId: _selectedGroupId),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Host Baru'),
      ),
    );
  }
}

class _HostCard extends StatelessWidget {
  const _HostCard({
    required this.host,
    required this.groupName,
    required this.onConnect,
    required this.onDuplicate,
    required this.onEdit,
    required this.onDelete,
  });

  final SshHost host;
  final String? groupName;
  final VoidCallback onConnect;
  final VoidCallback onDuplicate;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final accent = OrdinaColors.fromHex(host.color);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onConnect,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(OrdinaRadii.sm),
                  border: Border.all(color: accent.withValues(alpha: 0.45)),
                ),
                child: Icon(Icons.dns_rounded, color: accent, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            host.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 6),
                        _AuthChip(authType: host.authType, hasPassword: host.hasPassword),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      host.addressLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: OrdinaTypography.mono(12.5, color: cs.onSurfaceVariant),
                    ),
                    if (groupName != null || host.tags.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (groupName != null)
                            _SmallBadge(text: groupName!, color: cs.primary),
                          ...host.tags.take(3).map(
                                (t) => _SmallBadge(text: '#$t', color: cs.secondary),
                              ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              PopupMenuButton<String>(
                onSelected: (v) {
                  if (v == 'connect') onConnect();
                  if (v == 'duplicate') onDuplicate();
                  if (v == 'edit') onEdit();
                  if (v == 'delete') onDelete();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'connect', child: Text('Hubungkan SSH')),
                  PopupMenuItem(value: 'duplicate', child: Text('Duplikat Host')),
                  PopupMenuItem(value: 'edit', child: Text('Edit Host')),
                  PopupMenuItem(value: 'delete', child: Text('Hapus Host')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AuthChip extends StatelessWidget {
  const _AuthChip({required this.authType, required this.hasPassword});

  final String authType;
  final bool hasPassword;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isKey = authType == 'key';
    final label = isKey ? 'Key' : (hasPassword ? 'Saved' : 'Pass');
    final color = isKey ? cs.secondary : cs.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(OrdinaRadii.full),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: color),
      ),
    );
  }
}

class _SmallBadge extends StatelessWidget {
  const _SmallBadge({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w500),
      ),
    );
  }
}

class _EmptyHostsView extends StatelessWidget {
  const _EmptyHostsView({
    required this.hasAnyHosts,
    required this.onAddHost,
    required this.onImport,
  });

  final bool hasAnyHosts;
  final VoidCallback onAddHost;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.terminal_rounded, size: 54, color: cs.primary.withValues(alpha: 0.65)),
            const SizedBox(height: 12),
            Text(
              hasAnyHosts ? 'Tidak ada host yang cocok' : 'Belum ada server SSH',
              style: OrdinaTypography.display(20, color: cs.onSurface),
            ),
            const SizedBox(height: 6),
            Text(
              hasAnyHosts
                  ? 'Coba ubah kata kunci pencarian atau filter folder.'
                  : 'Tambahkan server baru atau import file backup .ordina dari Ordina SSH Desktop.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
            if (!hasAnyHosts) ...[
              const SizedBox(height: 18),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: onAddHost,
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('Tambah Host'),
                  ),
                  OutlinedButton.icon(
                    onPressed: onImport,
                    icon: const Icon(Icons.download_rounded),
                    label: const Text('Import .ordina'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
