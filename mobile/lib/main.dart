import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'screens/main_shell_screen.dart';
import 'screens/vault_lock_screen.dart';
import 'state/app_state.dart';
import 'theme/ordina_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const OrdinaSshMobileApp());
}

class OrdinaSshMobileApp extends StatefulWidget {
  const OrdinaSshMobileApp({super.key, this.stateOverride});

  final AppState? stateOverride;

  @override
  State<OrdinaSshMobileApp> createState() => _OrdinaSshMobileAppState();
}

class _OrdinaSshMobileAppState extends State<OrdinaSshMobileApp> {
  late final AppState _state;
  late final bool _ownsState;

  @override
  void initState() {
    super.initState();
    if (widget.stateOverride != null) {
      _state = widget.stateOverride!;
      _ownsState = false;
    } else {
      _state = AppState();
      _ownsState = true;
      _state.bootstrap();
    }
  }

  @override
  void dispose() {
    if (_ownsState) {
      _state.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<AppState>.value(
      value: _state,
      child: Consumer<AppState>(
        builder: (context, state, _) {
          return MaterialApp(
            title: 'Ordina SSH',
            debugShowCheckedModeBanner: false,
            theme: OrdinaTheme.light(),
            darkTheme: OrdinaTheme.dark(),
            themeMode: state.settings.uiTheme == 'light' ? ThemeMode.light : ThemeMode.dark,
            home: state.loading
                ? const _SplashView()
                : (state.vaultStatus.unlocked
                    ? const MainShellScreen()
                    : const VaultLockScreen()),
          );
        },
      ),
    );
  }
}

class _SplashView extends StatelessWidget {
  const _SplashView();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(OrdinaRadii.lg),
              child: Image.asset(
                'assets/images/ordina_ssh_logo.png',
                width: 64,
                height: 64,
              ),
            ),
            const SizedBox(height: 16),
            Text('Ordina SSH', style: OrdinaTypography.display(24, color: cs.onSurface)),
            const SizedBox(height: 16),
            const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
          ],
        ),
      ),
    );
  }
}
