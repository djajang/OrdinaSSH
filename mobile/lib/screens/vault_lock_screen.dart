import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../services/crypto_service.dart';
import '../state/app_state.dart';
import '../theme/ordina_theme.dart';

class VaultLockScreen extends StatefulWidget {
  const VaultLockScreen({super.key});

  @override
  State<VaultLockScreen> createState() => _VaultLockScreenState();
}

class _VaultLockScreenState extends State<VaultLockScreen> {
  final _passCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  bool _obscure = true;
  bool _setupWithPassword = false;
  bool _saveToSecureStorage = true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _passCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleSetup(AppState state) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_setupWithPassword) {
        final pw = _passCtrl.text;
        if (pw.runes.length < OrdinaCrypto.minMasterPasswordLen) {
          throw ArgumentError(
            'Master password minimal ${OrdinaCrypto.minMasterPasswordLen} karakter.',
          );
        }
        if (pw != _confirmCtrl.text) {
          throw ArgumentError('Konfirmasi password tidak cocok.');
        }
        await state.initializeVault(
          masterPassword: pw,
          saveToSecureStorage: _saveToSecureStorage,
        );
      } else {
        await state.initializeVault(
          masterPassword: null,
          saveToSecureStorage: true,
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Bad state: ', '').replaceFirst('Invalid argument(s): ', ''));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleUnlockPassword(AppState state) async {
    if (_passCtrl.text.isEmpty) {
      setState(() => _error = 'Masukkan master password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await state.unlockWithPassword(
        _passCtrl.text,
        rememberInSecureStorage: _saveToSecureStorage,
      );
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Bad state: ', ''));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleUnlockBiometric(AppState state) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await state.unlockWithSecureStorage(
        requireBiometric: state.biometricsAvailable,
      );
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Bad state: ', ''));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final initialized = state.vaultStatus.initialized;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 76,
                      height: 76,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(OrdinaRadii.lg),
                        boxShadow: [
                          BoxShadow(
                            color: OrdinaColors.primaryContainer.withValues(alpha: 0.25),
                            blurRadius: 24,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Image.asset(
                        'assets/images/ordina_ssh_logo.png',
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Ordina SSH',
                    textAlign: TextAlign.center,
                    style: OrdinaTypography.display(28, color: cs.onSurface),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    initialized
                        ? 'Vault terenkripsi AES-256-GCM sedang terkunci.'
                        : 'Amankan kredensial SSH Anda dengan enkripsi lokal AES-256-GCM.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 24),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: initialized
                          ? _buildUnlockCard(context, state, cs)
                          : _buildSetupCard(context, state, cs),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSetupCard(BuildContext context, AppState state, ColorScheme cs) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(
              value: false,
              label: Text('Auto Keystore'),
              icon: Icon(Icons.fingerprint_rounded, size: 18),
            ),
            ButtonSegment(
              value: true,
              label: Text('Master Password'),
              icon: Icon(Icons.lock_outline_rounded, size: 18),
            ),
          ],
          selected: {_setupWithPassword},
          onSelectionChanged: _busy
              ? null
              : (s) => setState(() {
                    _setupWithPassword = s.first;
                    _error = null;
                  }),
        ),
        const SizedBox(height: 16),
        if (!_setupWithPassword) ...[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLow,
              borderRadius: BorderRadius.circular(OrdinaRadii.sm),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.verified_user_outlined, color: cs.secondary, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Kunci enkripsi acak 256-bit disimpan aman di Android Keystore / iOS Keychain perangkat. Anda bisa mengaktifkan kunci Biometrik kapan saja di Pengaturan.',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant, height: 1.4),
                  ),
                ),
              ],
            ),
          ),
        ] else ...[
          TextField(
            controller: _passCtrl,
            obscureText: _obscure,
            enabled: !_busy,
            decoration: InputDecoration(
              labelText: 'Master Password (min. 10 karakter)',
              prefixIcon: const Icon(Icons.key_rounded),
              suffixIcon: IconButton(
                onPressed: () => setState(() => _obscure = !_obscure),
                icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _confirmCtrl,
            obscureText: _obscure,
            enabled: !_busy,
            decoration: const InputDecoration(
              labelText: 'Konfirmasi Master Password',
              prefixIcon: Icon(Icons.lock_reset_rounded),
            ),
            onSubmitted: (_) => _handleSetup(state),
          ),
          const SizedBox(height: 8),
          CheckboxListTile(
            value: _saveToSecureStorage,
            onChanged: _busy ? null : (v) => setState(() => _saveToSecureStorage = v ?? true),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Simpan kunci di Secure Storage perangkat'),
            subtitle: const Text('Memungkinkan buka kunci otomatis atau via biometrik'),
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          _ErrorBanner(message: _error!),
        ],
        const SizedBox(height: 18),
        FilledButton.icon(
          onPressed: _busy ? null : () => _handleSetup(state),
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
              : const Icon(Icons.shield_outlined),
          label: Text(_busy ? 'Menyiapkan Vault...' : 'Buat Vault Terenkripsi'),
        ),
      ],
    );
  }

  Widget _buildUnlockCard(BuildContext context, AppState state, ColorScheme cs) {
    final canUseStorage = state.vaultStatus.usesSecureStorage;
    final hasPassword = state.vaultStatus.hasMasterPassword;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (canUseStorage) ...[
          FilledButton.icon(
            onPressed: _busy ? null : () => _handleUnlockBiometric(state),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: const StadiumBorder(),
            ),
            icon: Icon(
              state.biometricsAvailable ? Icons.fingerprint_rounded : Icons.lock_open_rounded,
            ),
            label: Text(
              state.biometricsAvailable
                  ? 'Buka dengan Biometrik / Keystore'
                  : 'Buka dengan Secure Storage',
            ),
          ),
          if (hasPassword) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(child: Divider(color: cs.outlineVariant)),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    'atau gunakan password',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
                Expanded(child: Divider(color: cs.outlineVariant)),
              ],
            ),
            const SizedBox(height: 16),
          ],
        ],
        if (hasPassword) ...[
          TextField(
            controller: _passCtrl,
            obscureText: _obscure,
            enabled: !_busy,
            decoration: InputDecoration(
              labelText: 'Master Password',
              prefixIcon: const Icon(Icons.lock_outline_rounded),
              suffixIcon: IconButton(
                onPressed: () => setState(() => _obscure = !_obscure),
                icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined),
              ),
            ),
            onSubmitted: (_) => _handleUnlockPassword(state),
          ),
          const SizedBox(height: 14),
          FilledButton.tonalIcon(
            onPressed: _busy ? null : () => _handleUnlockPassword(state),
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
                : const Icon(Icons.login_rounded),
            label: Text(_busy ? 'Membuka Vault...' : 'Buka Vault'),
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          _ErrorBanner(message: _error!),
        ],
      ],
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: cs.errorContainer.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(OrdinaRadii.sm),
        border: Border.all(color: cs.error.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, size: 18, color: cs.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.error),
            ),
          ),
        ],
      ),
    );
  }
}
