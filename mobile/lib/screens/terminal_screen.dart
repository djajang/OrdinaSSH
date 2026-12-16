import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:xterm/xterm.dart';

import '../services/ssh_session_manager.dart';
import '../state/app_state.dart';
import '../theme/ordina_theme.dart';

class TerminalScreen extends StatefulWidget {
  const TerminalScreen({super.key});

  @override
  State<TerminalScreen> createState() => _TerminalScreenState();
}

class _TerminalScreenState extends State<TerminalScreen> {
  final _inlinePassCtrl = TextEditingController();
  bool _saveInlinePass = true;
  bool _obscureInlinePass = true;

  @override
  void dispose() {
    _inlinePassCtrl.dispose();
    super.dispose();
  }

  void _showSnippetsQuickPicker(BuildContext context, AppState state, SshTabSession session) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Jalankan Snippet', style: OrdinaTypography.display(20, color: cs.onSurface)),
              const SizedBox(height: 10),
              if (state.snippets.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('Belum ada snippet tersimpan.', textAlign: TextAlign.center),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: state.snippets.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final snip = state.snippets[idx];
                      return Card(
                        child: ListTile(
                          title: Text(snip.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(
                            snip.command,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: OrdinaTypography.mono(12, color: cs.onSurfaceVariant),
                          ),
                          trailing: Icon(
                            snip.autoExecute ? Icons.play_arrow_rounded : Icons.content_paste_go_rounded,
                            color: cs.primary,
                          ),
                          onTap: () {
                            Navigator.pop(ctx);
                            session.runSnippet(snip);
                          },
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _copySelection(SshTabSession session, AppState state) async {
    final sel = session.controller.selection;
    if (sel == null) {
      state.showToast('Pilih teks di terminal terlebih dahulu');
      return;
    }
    final text = session.terminal.buffer.getText(sel);
    if (text.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: text));
      session.controller.clearSelection();
      state.showToast('Teks terminal disalin ke clipboard');
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;
    final sessions = state.sessions;
    final active = state.activeSession;

    if (sessions.isEmpty || active == null) {
      return Scaffold(
        appBar: AppBar(
          title: Text('Terminal', style: OrdinaTypography.display(22, color: cs.onSurface)),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.terminal_rounded, size: 56, color: cs.primary.withValues(alpha: 0.6)),
                const SizedBox(height: 12),
                Text('Belum ada sesi terminal aktif', style: OrdinaTypography.display(20, color: cs.onSurface)),
                const SizedBox(height: 6),
                Text(
                  'Pilih salah satu server di tab Hosts untuk membuka koneksi SSH multi-tab.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: () => state.setSelectedNavIndex(0),
                  icon: const Icon(Icons.dns_rounded),
                  label: const Text('Buka Daftar Hosts'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final termTheme = OrdinaTerminalThemes.byId(state.settings.themeId);

    return Scaffold(
      backgroundColor: termTheme.background,
      body: SafeArea(
        child: ListenableBuilder(
          listenable: active,
          builder: (context, _) {
            return Column(
              children: [
                // Multi-tab bar
                _SessionTabBar(
                  sessions: sessions,
                  activeIndex: state.activeSessionIndex,
                  onSelect: state.selectSession,
                  onReorder: state.reorderSessions,
                  onClose: state.closeSession,
                  onReconnect: () => active.reconnectNow(),
                  onCopySelection: () => _copySelection(active, state),
                ),
                // Reconnecting / Disconnected / Error Banner
                if (active.status == SshSessionStatus.reconnecting ||
                    active.status == SshSessionStatus.disconnected ||
                    active.status == SshSessionStatus.error)
                  _StatusBanner(session: active),
                // Terminal surface
                Expanded(
                  child: TerminalView(
                    active.terminal,
                    key: ValueKey(active.id),
                    controller: active.controller,
                    theme: termTheme,
                    autofocus: active.status == SshSessionStatus.connected,
                    keyboardAppearance: state.settings.uiTheme == 'light'
                        ? Brightness.light
                        : Brightness.dark,
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    textStyle: TerminalStyle(
                      fontSize: state.settings.fontSize,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
                // Inline password prompt when needed
                if (active.status == SshSessionStatus.needsPassword)
                  _InlinePasswordBar(
                    controller: _inlinePassCtrl,
                    savePassword: _saveInlinePass,
                    obscure: _obscureInlinePass,
                    errorText: active.lastError,
                    onToggleSave: (v) => setState(() => _saveInlinePass = v),
                    onToggleObscure: () => setState(() => _obscureInlinePass = !_obscureInlinePass),
                    onSubmit: () {
                      final pw = _inlinePassCtrl.text;
                      if (pw.isEmpty) return;
                      _inlinePassCtrl.clear();
                      active.connect(
                        overridePassword: pw,
                        savePasswordOnSuccess: _saveInlinePass,
                      );
                    },
                  ),
                // Mobile Extra Key Bar above soft keyboard
                _ExtraKeyBar(
                  session: active,
                  onSnippetsTap: () => _showSnippetsQuickPicker(context, state, active),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SessionTabBar extends StatelessWidget {
  const _SessionTabBar({
    required this.sessions,
    required this.activeIndex,
    required this.onSelect,
    required this.onReorder,
    required this.onClose,
    required this.onReconnect,
    required this.onCopySelection,
  });

  final List<SshTabSession> sessions;
  final int activeIndex;
  final ValueChanged<int> onSelect;
  final void Function(int oldIndex, int newIndex) onReorder;
  final ValueChanged<int> onClose;
  final VoidCallback onReconnect;
  final VoidCallback onCopySelection;

  Color _dotColor(SshSessionStatus status) {
    switch (status) {
      case SshSessionStatus.connected:
        return OrdinaColors.darkSecondary;
      case SshSessionStatus.connecting:
      case SshSessionStatus.reconnecting:
        return OrdinaColors.darkTertiary;
      case SshSessionStatus.needsPassword:
      case SshSessionStatus.error:
      case SshSessionStatus.disconnected:
        return OrdinaColors.errorDark;
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      height: 46,
      color: cs.surfaceContainerLowest,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Expanded(
            child: ReorderableListView.builder(
              scrollDirection: Axis.horizontal,
              buildDefaultDragHandles: true,
              onReorderItem: onReorder,
              proxyDecorator: (child, index, animation) => Material(
                color: Colors.transparent,
                child: child,
              ),
              itemCount: sessions.length,
              itemBuilder: (context, idx) {
                final s = sessions[idx];
                final isActive = idx == activeIndex;
                return Padding(
                  key: ValueKey(s.id),
                  padding: const EdgeInsets.only(right: 6),
                  child: ListenableBuilder(
                    listenable: s,
                    builder: (_, _) => Center(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(OrdinaRadii.full),
                        onTap: () => onSelect(idx),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                          decoration: BoxDecoration(
                            color: isActive
                                ? cs.primary.withValues(alpha: 0.18)
                                : cs.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(OrdinaRadii.full),
                            border: Border.all(
                              color: isActive ? cs.primary : cs.outlineVariant.withValues(alpha: 0.4),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: _dotColor(s.status),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 7),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 120),
                                child: Text(
                                  s.host.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
                                    color: cs.onSurface,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              GestureDetector(
                                onTap: () => onClose(idx),
                                child: Icon(Icons.close_rounded, size: 15, color: cs.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          IconButton(
            tooltip: 'Salin pilihan',
            icon: const Icon(Icons.copy_rounded, size: 19),
            onPressed: onCopySelection,
          ),
          IconButton(
            tooltip: 'Reconnect sesi ini',
            icon: const Icon(Icons.refresh_rounded, size: 20),
            onPressed: onReconnect,
          ),
        ],
      ),
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({required this.session});

  final SshTabSession session;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isReconnecting = session.status == SshSessionStatus.reconnecting;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      color: isReconnecting
          ? OrdinaColors.tertiaryContainer.withValues(alpha: 0.85)
          : cs.errorContainer.withValues(alpha: 0.9),
      child: Row(
        children: [
          Icon(
            isReconnecting ? Icons.sync_rounded : Icons.wifi_off_rounded,
            size: 17,
            color: Colors.white,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              session.statusMessage,
              style: const TextStyle(color: Colors.white, fontSize: 12.5),
            ),
          ),
          if (isReconnecting)
            TextButton(
              onPressed: session.cancelAutoReconnect,
              child: const Text('Batal', style: TextStyle(color: Colors.white)),
            ),
          FilledButton.tonal(
            onPressed: session.reconnectNow,
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('Reconnect', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }
}

class _InlinePasswordBar extends StatelessWidget {
  const _InlinePasswordBar({
    required this.controller,
    required this.savePassword,
    required this.obscure,
    required this.errorText,
    required this.onToggleSave,
    required this.onToggleObscure,
    required this.onSubmit,
  });

  final TextEditingController controller;
  final bool savePassword;
  final bool obscure;
  final String? errorText;
  final ValueChanged<bool> onToggleSave;
  final VoidCallback onToggleObscure;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      color: cs.surfaceContainerLowest,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (errorText != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(errorText!, style: TextStyle(color: cs.error, fontSize: 12)),
            ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  obscureText: obscure,
                  autofocus: true,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: 'Masukkan password SSH...',
                    suffixIcon: IconButton(
                      onPressed: onToggleObscure,
                      icon: Icon(obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 18),
                    ),
                  ),
                  onSubmitted: (_) => onSubmit(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: onSubmit,
                child: const Text('Login'),
              ),
            ],
          ),
          Row(
            children: [
              Checkbox(
                value: savePassword,
                onChanged: (v) => onToggleSave(v ?? true),
                visualDensity: VisualDensity.compact,
              ),
              Text(
                'Simpan password ke vault agar tidak perlu isi ulang',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ExtraKeyBar extends StatelessWidget {
  const _ExtraKeyBar({
    required this.session,
    required this.onSnippetsTap,
  });

  final SshTabSession session;
  final VoidCallback onSnippetsTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      height: 44,
      decoration: BoxDecoration(
        color: cs.surfaceContainerLowest,
        border: Border(top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.4))),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        children: [
          _KeyBtn(label: 'ESC', onTap: () => session.sendTerminalKey(TerminalKey.escape)),
          _KeyBtn(label: 'TAB', onTap: () => session.sendTerminalKey(TerminalKey.tab)),
          _KeyBtn(
            label: 'CTRL',
            active: session.ctrlActive,
            onTap: session.toggleCtrl,
          ),
          _KeyBtn(
            label: 'ALT',
            active: session.altActive,
            onTap: session.toggleAlt,
          ),
          _KeyBtn(label: '↑', onTap: () => session.sendTerminalKey(TerminalKey.arrowUp)),
          _KeyBtn(label: '↓', onTap: () => session.sendTerminalKey(TerminalKey.arrowDown)),
          _KeyBtn(label: '←', onTap: () => session.sendTerminalKey(TerminalKey.arrowLeft)),
          _KeyBtn(label: '→', onTap: () => session.sendTerminalKey(TerminalKey.arrowRight)),
          _KeyBtn(label: 'C-c', onTap: () => session.sendRaw('\x03')),
          _KeyBtn(label: '/', onTap: () => session.sendRaw('/')),
          _KeyBtn(label: '-', onTap: () => session.sendRaw('-')),
          _KeyBtn(label: '|', onTap: () => session.sendRaw('|')),
          _KeyBtn(label: '~', onTap: () => session.sendRaw('~')),
          _KeyBtn(
            label: 'Paste',
            icon: Icons.content_paste_rounded,
            onTap: session.pasteFromClipboard,
          ),
          _KeyBtn(
            label: 'Snippets',
            icon: Icons.code_rounded,
            onTap: onSnippetsTap,
          ),
        ],
      ),
    );
  }
}

class _KeyBtn extends StatelessWidget {
  const _KeyBtn({
    required this.label,
    required this.onTap,
    this.active = false,
    this.icon,
  });

  final String label;
  final VoidCallback onTap;
  final bool active;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Material(
        color: active ? cs.primary : cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(OrdinaRadii.xs),
        child: InkWell(
          borderRadius: BorderRadius.circular(OrdinaRadii.xs),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minWidth: 38),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.center,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 14, color: active ? cs.onPrimary : cs.onSurface),
                  const SizedBox(width: 4),
                ],
                Text(
                  label,
                  style: OrdinaTypography.mono(
                    12,
                    weight: FontWeight.w600,
                    color: active ? cs.onPrimary : cs.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
