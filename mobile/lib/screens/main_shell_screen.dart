import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/ordina_theme.dart';
import 'hosts_screen.dart';
import 'keychain_screen.dart';
import 'settings_screen.dart';
import 'snippets_screen.dart';
import 'terminal_screen.dart';

class MainShellScreen extends StatefulWidget {
  const MainShellScreen({super.key});

  @override
  State<MainShellScreen> createState() => _MainShellScreenState();
}

class _MainShellScreenState extends State<MainShellScreen> {
  HostKeyPrompt? _shownPrompt;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();

    // Show toast SnackBar if pending
    final toast = state.toastMessage;
    if (toast != null) {
      state.clearToast();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(toast), behavior: SnackBarBehavior.floating));
      });
    }

    // Show Host Key Verification dialog if a session is awaiting approval
    final pendingPrompt = state.currentHostKeyPrompt?.prompt;
    if (pendingPrompt != null && !identical(pendingPrompt, _shownPrompt)) {
      _shownPrompt = pendingPrompt;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        final appState = this.context.read<AppState>();
        final approved = await _showHostKeyDialog(this.context, pendingPrompt);
        _shownPrompt = null;
        if (mounted) {
          appState.resolveHostKeyPrompt(approved ?? false);
        }
      });
    }

    final activeCount = state.sessions.length;

    return Scaffold(
      body: IndexedStack(
        index: state.selectedNavIndex,
        children: const [
          HostsScreen(),
          TerminalScreen(),
          KeychainScreen(),
          SnippetsScreen(),
          SettingsScreen(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: state.selectedNavIndex,
        onDestinationSelected: state.setSelectedNavIndex,
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.dns_outlined),
            selectedIcon: Icon(Icons.dns_rounded),
            label: 'Hosts',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: activeCount > 0,
              label: Text('$activeCount'),
              child: const Icon(Icons.terminal_outlined),
            ),
            selectedIcon: Badge(
              isLabelVisible: activeCount > 0,
              label: Text('$activeCount'),
              child: const Icon(Icons.terminal_rounded),
            ),
            label: 'Terminal',
          ),
          const NavigationDestination(
            icon: Icon(Icons.vpn_key_outlined),
            selectedIcon: Icon(Icons.vpn_key_rounded),
            label: 'Keychain',
          ),
          const NavigationDestination(
            icon: Icon(Icons.code_outlined),
            selectedIcon: Icon(Icons.code_rounded),
            label: 'Snippets',
          ),
          const NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings_rounded),
            label: 'Pengaturan',
          ),
        ],
      ),
    );
  }

  Future<bool?> _showHostKeyDialog(BuildContext context, HostKeyPrompt prompt) {
    final cs = Theme.of(context).colorScheme;
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        icon: Icon(
          prompt.mismatch ? Icons.gpp_bad_rounded : Icons.verified_user_outlined,
          size: 34,
          color: prompt.mismatch ? cs.error : cs.primary,
        ),
        title: Text(
          prompt.mismatch ? 'PERINGATAN: Host Key Berubah!' : 'Verifikasi Host Key Baru',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              prompt.mismatch
                  ? 'Fingerprint server ${prompt.hostnamePort} berbeda dari yang tersimpan sebelumnya! Ini bisa menandakan reinstall server atau serangan MITM.'
                  : 'Apakah Anda mempercayai fingerprint server ${prompt.hostnamePort} (${prompt.keyType})?',
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: cs.surfaceContainerLow,
                borderRadius: BorderRadius.circular(OrdinaRadii.xs),
              ),
              child: SelectableText(
                prompt.fingerprint,
                style: OrdinaTypography.mono(11.5, color: cs.onSurface),
              ),
            ),
            if (prompt.previousFingerprint != null) ...[
              const SizedBox(height: 8),
              Text(
                'Sebelumnya: ${prompt.previousFingerprint}',
                style: OrdinaTypography.mono(10.5, color: cs.error),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Tolak'),
          ),
          FilledButton(
            style: prompt.mismatch
                ? FilledButton.styleFrom(backgroundColor: cs.error)
                : null,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(prompt.mismatch ? 'Tetap Percaya & Perbarui' : 'Percaya & Simpan'),
          ),
        ],
      ),
    );
  }
}
