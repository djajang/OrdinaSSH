import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/ordina_theme.dart';

Future<void> showHostFormSheet(BuildContext context, {SshHost? existing, String? initialGroupId}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _HostFormSheet(existing: existing, initialGroupId: initialGroupId),
  );
}

class _HostFormSheet extends StatefulWidget {
  const _HostFormSheet({this.existing, this.initialGroupId});

  final SshHost? existing;
  final String? initialGroupId;

  @override
  State<_HostFormSheet> createState() => _HostFormSheetState();
}

class _HostFormSheetState extends State<_HostFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _labelCtrl;
  late final TextEditingController _hostCtrl;
  late final TextEditingController _portCtrl;
  late final TextEditingController _userCtrl;
  late final TextEditingController _passCtrl;
  late final TextEditingController _keepaliveCtrl;
  late final TextEditingController _startupCtrl;
  late final TextEditingController _tagsCtrl;

  String? _groupId;
  String _authType = 'password';
  String? _keyId;
  String _color = OrdinaColors.hostPaletteHex.first;
  bool _obscurePass = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _labelCtrl = TextEditingController(text: e?.label ?? '');
    _hostCtrl = TextEditingController(text: e?.hostname ?? '');
    _portCtrl = TextEditingController(text: '${e?.port ?? 22}');
    _userCtrl = TextEditingController(text: e?.username ?? 'root');
    _passCtrl = TextEditingController();
    _keepaliveCtrl = TextEditingController(text: '${e?.keepaliveSecs ?? 30}');
    _startupCtrl = TextEditingController(text: e?.startupCommand ?? '');
    _tagsCtrl = TextEditingController(text: e?.tags.join(', ') ?? '');
    _groupId = e?.groupId ?? widget.initialGroupId;
    _authType = (e?.authType == 'key') ? 'key' : 'password';
    _keyId = e?.keyId;
    _color = e?.color ?? OrdinaColors.hostPaletteHex.first;
  }

  @override
  void dispose() {
    _labelCtrl.dispose();
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _keepaliveCtrl.dispose();
    _startupCtrl.dispose();
    _tagsCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final state = context.read<AppState>();
      final tags = _tagsCtrl.text
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();

      // If editing and password field is left blank, pass null so existing password is kept.
      final String? passwordValue = _authType == 'password'
          ? (_passCtrl.text.isNotEmpty ? _passCtrl.text : null)
          : null;

      await state.saveHost(
        id: widget.existing?.id,
        groupId: _groupId,
        label: _labelCtrl.text.trim(),
        hostname: _hostCtrl.text.trim(),
        port: int.tryParse(_portCtrl.text.trim()) ?? 22,
        username: _userCtrl.text.trim(),
        authType: _authType,
        password: passwordValue,
        keyId: _authType == 'key' ? _keyId : null,
        tags: tags,
        color: _color,
        keepaliveSecs: int.tryParse(_keepaliveCtrl.text.trim()) ?? 30,
        startupCommand: _startupCtrl.text.trim(),
      );
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, bottomInset + 20),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.existing == null ? 'Tambah Host SSH' : 'Edit Host SSH',
                style: OrdinaTypography.display(22, color: cs.onSurface),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _labelCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nama / Label Server',
                  hintText: 'contoh: Production API SG',
                ),
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextFormField(
                      controller: _hostCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Hostname / IP *',
                        hintText: '192.168.1.10',
                      ),
                      validator: (v) => (v == null || v.trim().isEmpty) ? 'Wajib diisi' : null,
                      textInputAction: TextInputAction.next,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: _portCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Port'),
                      validator: (v) {
                        final p = int.tryParse(v ?? '');
                        if (p == null || p < 1 || p > 65535) return '1-65535';
                        return null;
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _userCtrl,
                      decoration: const InputDecoration(labelText: 'Username *'),
                      validator: (v) => (v == null || v.trim().isEmpty) ? 'Wajib diisi' : null,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<String?>(
                      initialValue: state.groups.any((g) => g.id == _groupId) ? _groupId : null,
                      decoration: const InputDecoration(labelText: 'Folder'),
                      items: [
                        const DropdownMenuItem<String?>(value: null, child: Text('Tanpa Folder')),
                        ...state.groups.map(
                          (g) => DropdownMenuItem<String?>(value: g.id, child: Text(g.name)),
                        ),
                      ],
                      onChanged: (v) => setState(() => _groupId = v),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                    value: 'password',
                    label: Text('Password'),
                    icon: Icon(Icons.password_rounded, size: 18),
                  ),
                  ButtonSegment(
                    value: 'key',
                    label: Text('SSH Key'),
                    icon: Icon(Icons.vpn_key_outlined, size: 18),
                  ),
                ],
                selected: {_authType},
                onSelectionChanged: (s) => setState(() => _authType = s.first),
              ),
              const SizedBox(height: 12),
              if (_authType == 'password')
                TextFormField(
                  controller: _passCtrl,
                  obscureText: _obscurePass,
                  decoration: InputDecoration(
                    labelText: widget.existing?.hasPassword == true
                        ? 'Password (kosongkan jika tidak diubah)'
                        : 'Password (opsional, bisa diisi saat konek)',
                    suffixIcon: IconButton(
                      onPressed: () => setState(() => _obscurePass = !_obscurePass),
                      icon: Icon(
                        _obscurePass ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                )
              else
                DropdownButtonFormField<String?>(
                  initialValue: state.sshKeys.any((k) => k.id == _keyId) ? _keyId : null,
                  decoration: const InputDecoration(labelText: 'Pilih SSH Key dari Keychain'),
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('-- Pilih SSH Key --')),
                    ...state.sshKeys.map(
                      (k) => DropdownMenuItem<String?>(
                        value: k.id,
                        child: Text('${k.name} (${k.keyType})'),
                      ),
                    ),
                  ],
                  onChanged: (v) => setState(() => _keyId = v),
                ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _keepaliveCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Keepalive (detik)',
                        hintText: '30',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: TextFormField(
                      controller: _tagsCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Tags (pisah koma)',
                        hintText: 'prod, web',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _startupCtrl,
                decoration: const InputDecoration(
                  labelText: 'Startup Command (opsional)',
                  hintText: 'contoh: cd /var/www && tmux attach || tmux',
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Warna Aksen',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: OrdinaColors.hostPaletteHex.map((hex) {
                  final selected = _color.toUpperCase() == hex.toUpperCase();
                  final color = OrdinaColors.fromHex(hex);
                  return GestureDetector(
                    onTap: () => setState(() => _color = hex),
                    child: Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                        border: selected
                            ? Border.all(color: cs.onSurface, width: 2.5)
                            : null,
                      ),
                      child: selected
                          ? const Icon(Icons.check_rounded, size: 16, color: Colors.white)
                          : null,
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: _saving ? null : _submit,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: const StadiumBorder(),
                ),
                icon: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save_rounded),
                label: Text(widget.existing == null ? 'Simpan Host' : 'Perbarui Host'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
