import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xterm/xterm.dart';

/// Design tokens matching `ordina-app` (`keseharian_design_system.md`) and `ordina-ssh` desktop.
class OrdinaColors {
  OrdinaColors._();

  static const Color primary = Color(0xFF3525CD);
  static const Color onPrimary = Color(0xFFFFFFFF);
  static const Color primaryContainer = Color(0xFF4F46E5);
  static const Color onPrimaryContainer = Color(0xFFDAD7FF);
  static const Color primaryTint = Color(0xFFF2EFFF);

  static const Color secondary = Color(0xFF006A61);
  static const Color onSecondary = Color(0xFFFFFFFF);
  static const Color secondaryContainer = Color(0xFF86F2E4);
  static const Color onSecondaryContainer = Color(0xFF006F66);
  static const Color secondaryTint = Color(0xFFF2FFFC);

  static const Color tertiary = Color(0xFF703A00);
  static const Color tertiaryContainer = Color(0xFF934E00);
  static const Color onTertiaryContainer = Color(0xFFFFD2B1);

  static const Color error = Color(0xFFBA1A1A);
  static const Color errorDark = Color(0xFFFFB4AB);

  // Light surfaces
  static const Color surface = Color(0xFFF8F9FF);
  static const Color card = Color(0xFFFFFFFF);
  static const Color containerLow = Color(0xFFEFF4FF);
  static const Color container = Color(0xFFE5EEFF);
  static const Color onSurface = Color(0xFF0B1C30);
  static const Color onSurfaceVariant = Color(0xFF464555);
  static const Color outline = Color(0xFF777587);
  static const Color outlineVariant = Color(0xFFC7C4D8);

  // Dark surfaces
  static const Color darkPrimary = Color(0xFF8E87FF);
  static const Color darkSecondary = Color(0xFF53D6C7);
  static const Color darkTertiary = Color(0xFFFFB784);
  static const Color darkSurface = Color(0xFF0D1624);
  static const Color darkCard = Color(0xFF152235);
  static const Color darkContainerLow = Color(0xFF1D2D44);
  static const Color darkContainer = Color(0xFF233650);
  static const Color darkOnSurface = Color(0xFFEAF1FF);
  static const Color darkOnSurfaceVariant = Color(0xFFA9B7CE);
  static const Color darkOutline = Color(0xFF7D8DA6);
  static const Color darkOutlineVariant = Color(0xFF31445E);

  static const List<String> hostPaletteHex = [
    '#4F46E5',
    '#8E87FF',
    '#53D6C7',
    '#006A61',
    '#FFB784',
    '#F43F5E',
    '#38BDF8',
    '#A855F7',
  ];

  static Color fromHex(String hex, {Color fallback = primaryContainer}) {
    final cleaned = hex.replaceFirst('#', '').trim();
    if (cleaned.length == 6) {
      final val = int.tryParse('FF$cleaned', radix: 16);
      if (val != null) return Color(val);
    } else if (cleaned.length == 8) {
      final val = int.tryParse(cleaned, radix: 16);
      if (val != null) return Color(val);
    }
    return fallback;
  }
}

class OrdinaRadii {
  OrdinaRadii._();

  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 20;
  static const double xl = 24;
  static const double full = 9999;
}

class OrdinaTypography {
  OrdinaTypography._();

  static TextStyle display(double size, {Color? color, FontWeight weight = FontWeight.w700}) {
    if (!OrdinaTheme.useGoogleFonts) {
      return TextStyle(
        fontSize: size,
        fontWeight: weight,
        letterSpacing: -0.25,
        color: color,
      );
    }
    return GoogleFonts.afacad(
      fontSize: size,
      fontWeight: weight,
      letterSpacing: -0.25,
      color: color,
    );
  }

  static TextStyle mono(double size, {Color? color, FontWeight weight = FontWeight.w500}) {
    if (!OrdinaTheme.useGoogleFonts) {
      return TextStyle(
        fontFamily: 'monospace',
        fontSize: size,
        fontWeight: weight,
        color: color,
        fontFeatures: const [FontFeature.tabularFigures()],
      );
    }
    return GoogleFonts.splineSansMono(
      fontSize: size,
      fontWeight: weight,
      color: color,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }
}

class OrdinaTheme {
  OrdinaTheme._();

  /// Set to false in offline widget tests where Google Fonts assets are not bundled.
  static bool useGoogleFonts = true;

  static ThemeData light() {
    const scheme = ColorScheme(
      brightness: Brightness.light,
      primary: OrdinaColors.primary,
      onPrimary: OrdinaColors.onPrimary,
      primaryContainer: OrdinaColors.primaryContainer,
      onPrimaryContainer: OrdinaColors.onPrimaryContainer,
      secondary: OrdinaColors.secondary,
      onSecondary: OrdinaColors.onSecondary,
      secondaryContainer: OrdinaColors.secondaryContainer,
      onSecondaryContainer: OrdinaColors.onSecondaryContainer,
      tertiary: OrdinaColors.tertiary,
      onTertiary: Colors.white,
      tertiaryContainer: OrdinaColors.tertiaryContainer,
      onTertiaryContainer: OrdinaColors.onTertiaryContainer,
      error: OrdinaColors.error,
      onError: Colors.white,
      errorContainer: Color(0xFFFFDAD6),
      onErrorContainer: Color(0xFF93000A),
      surface: OrdinaColors.surface,
      onSurface: OrdinaColors.onSurface,
      surfaceContainerLowest: OrdinaColors.card,
      surfaceContainerLow: OrdinaColors.containerLow,
      surfaceContainer: OrdinaColors.container,
      onSurfaceVariant: OrdinaColors.onSurfaceVariant,
      outline: OrdinaColors.outline,
      outlineVariant: OrdinaColors.outlineVariant,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: OrdinaColors.surface,
      fontFamily: useGoogleFonts ? GoogleFonts.instrumentSans().fontFamily : null,
      appBarTheme: const AppBarTheme(
        backgroundColor: OrdinaColors.card,
        foregroundColor: OrdinaColors.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      cardTheme: CardThemeData(
        color: OrdinaColors.card,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(OrdinaRadii.md),
          side: BorderSide(color: OrdinaColors.outlineVariant.withValues(alpha: 0.55)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: OrdinaColors.containerLow,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(OrdinaRadii.sm),
          borderSide: BorderSide(color: OrdinaColors.outlineVariant.withValues(alpha: 0.6)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(OrdinaRadii.sm),
          borderSide: BorderSide(color: OrdinaColors.outlineVariant.withValues(alpha: 0.6)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(OrdinaRadii.sm),
          borderSide: const BorderSide(color: OrdinaColors.primary, width: 1.5),
        ),
      ),
    );
  }

  static ThemeData dark() {
    const scheme = ColorScheme(
      brightness: Brightness.dark,
      primary: OrdinaColors.darkPrimary,
      onPrimary: Color(0xFF0E094F),
      primaryContainer: OrdinaColors.primaryContainer,
      onPrimaryContainer: OrdinaColors.onPrimaryContainer,
      secondary: OrdinaColors.darkSecondary,
      onSecondary: Color(0xFF003732),
      secondaryContainer: Color(0xFF005049),
      onSecondaryContainer: OrdinaColors.secondaryContainer,
      tertiary: OrdinaColors.darkTertiary,
      onTertiary: Color(0xFF472200),
      tertiaryContainer: OrdinaColors.tertiaryContainer,
      onTertiaryContainer: OrdinaColors.onTertiaryContainer,
      error: OrdinaColors.errorDark,
      onError: Color(0xFF690005),
      errorContainer: Color(0xFF93000A),
      onErrorContainer: Color(0xFFFFDAD6),
      surface: OrdinaColors.darkSurface,
      onSurface: OrdinaColors.darkOnSurface,
      surfaceContainerLowest: OrdinaColors.darkCard,
      surfaceContainerLow: OrdinaColors.darkContainerLow,
      surfaceContainer: OrdinaColors.darkContainer,
      onSurfaceVariant: OrdinaColors.darkOnSurfaceVariant,
      outline: OrdinaColors.darkOutline,
      outlineVariant: OrdinaColors.darkOutlineVariant,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: OrdinaColors.darkSurface,
      fontFamily: useGoogleFonts ? GoogleFonts.instrumentSans().fontFamily : null,
      appBarTheme: const AppBarTheme(
        backgroundColor: OrdinaColors.darkCard,
        foregroundColor: OrdinaColors.darkOnSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      cardTheme: CardThemeData(
        color: OrdinaColors.darkCard,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(OrdinaRadii.md),
          side: BorderSide(color: OrdinaColors.darkOutlineVariant.withValues(alpha: 0.65)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: OrdinaColors.darkContainerLow,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(OrdinaRadii.sm),
          borderSide: const BorderSide(color: OrdinaColors.darkOutlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(OrdinaRadii.sm),
          borderSide: const BorderSide(color: OrdinaColors.darkOutlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(OrdinaRadii.sm),
          borderSide: const BorderSide(color: OrdinaColors.darkPrimary, width: 1.5),
        ),
      ),
    );
  }
}

class TerminalThemePreset {
  const TerminalThemePreset({
    required this.id,
    required this.name,
    required this.theme,
  });

  final String id;
  final String name;
  final TerminalTheme theme;
}

class OrdinaTerminalThemes {
  OrdinaTerminalThemes._();

  static const List<TerminalThemePreset> presets = [
    TerminalThemePreset(
      id: 'ordina-dark',
      name: 'Ordina Dark',
      theme: TerminalTheme(
        cursor: Color(0xFF8E87FF),
        selection: Color(0x802A405E),
        foreground: Color(0xFFEAF1FF),
        background: Color(0xFF0D1624),
        black: Color(0xFF152235),
        red: Color(0xFFFF8A80),
        green: Color(0xFF53D6C7),
        yellow: Color(0xFFFFB784),
        blue: Color(0xFF8E87FF),
        magenta: Color(0xFFC3C0FF),
        cyan: Color(0xFF86F2E4),
        white: Color(0xFFD5E2F7),
        brightBlack: Color(0xFF647896),
        brightRed: Color(0xFFFFB4AB),
        brightGreen: Color(0xFF86F2E4),
        brightYellow: Color(0xFFFFD2B1),
        brightBlue: Color(0xFFB5B0FF),
        brightMagenta: Color(0xFFDAD7FF),
        brightCyan: Color(0xFFB0FBF1),
        brightWhite: Color(0xFFFFFFFF),
        searchHitBackground: Color(0xFF4F46E5),
        searchHitBackgroundCurrent: Color(0xFF53D6C7),
        searchHitForeground: Color(0xFF0D1624),
      ),
    ),
    TerminalThemePreset(
      id: 'ordina-light',
      name: 'Ordina Light',
      theme: TerminalTheme(
        cursor: Color(0xFF3525CD),
        selection: Color(0x80D3E4FE),
        foreground: Color(0xFF0B1C30),
        background: Color(0xFFF8F9FF),
        black: Color(0xFF0B1C30),
        red: Color(0xFFBA1A1A),
        green: Color(0xFF006A61),
        yellow: Color(0xFF934E00),
        blue: Color(0xFF3525CD),
        magenta: Color(0xFF6D28D9),
        cyan: Color(0xFF0F766E),
        white: Color(0xFF464555),
        brightBlack: Color(0xFF777587),
        brightRed: Color(0xFFDC2626),
        brightGreen: Color(0xFF0D9488),
        brightYellow: Color(0xFFB45309),
        brightBlue: Color(0xFF4F46E5),
        brightMagenta: Color(0xFF7C3AED),
        brightCyan: Color(0xFF0891B2),
        brightWhite: Color(0xFF1E293B),
        searchHitBackground: Color(0xFFDAD7FF),
        searchHitBackgroundCurrent: Color(0xFF86F2E4),
        searchHitForeground: Color(0xFF0B1C30),
      ),
    ),
    TerminalThemePreset(
      id: 'catppuccin-mocha',
      name: 'Catppuccin Mocha',
      theme: TerminalTheme(
        cursor: Color(0xFFF5E0DC),
        selection: Color(0x80585B70),
        foreground: Color(0xFFCDD6F4),
        background: Color(0xFF1E1E2E),
        black: Color(0xFF45475A),
        red: Color(0xFFF38BA8),
        green: Color(0xFFA6E3A1),
        yellow: Color(0xFFF9E2AF),
        blue: Color(0xFF89B4FA),
        magenta: Color(0xFFF5C2E7),
        cyan: Color(0xFF94E2D5),
        white: Color(0xFFBAC2DE),
        brightBlack: Color(0xFF585B70),
        brightRed: Color(0xFFF38BA8),
        brightGreen: Color(0xFFA6E3A1),
        brightYellow: Color(0xFFF9E2AF),
        brightBlue: Color(0xFF89B4FA),
        brightMagenta: Color(0xFFF5C2E7),
        brightCyan: Color(0xFF94E2D5),
        brightWhite: Color(0xFFA6ADC8),
        searchHitBackground: Color(0xFF89B4FA),
        searchHitBackgroundCurrent: Color(0xFFA6E3A1),
        searchHitForeground: Color(0xFF1E1E2E),
      ),
    ),
    TerminalThemePreset(
      id: 'tokyo-night',
      name: 'Tokyo Night',
      theme: TerminalTheme(
        cursor: Color(0xFFC0CAF5),
        selection: Color(0x8033467C),
        foreground: Color(0xFFC0CAF5),
        background: Color(0xFF1A1B26),
        black: Color(0xFF15161E),
        red: Color(0xFFF7768E),
        green: Color(0xFF9ECE6A),
        yellow: Color(0xFFE0AF68),
        blue: Color(0xFF7AA2F7),
        magenta: Color(0xFFBB9AF7),
        cyan: Color(0xFF7DCFFF),
        white: Color(0xFFA9B1D6),
        brightBlack: Color(0xFF414868),
        brightRed: Color(0xFFF7768E),
        brightGreen: Color(0xFF9ECE6A),
        brightYellow: Color(0xFFE0AF68),
        brightBlue: Color(0xFF7AA2F7),
        brightMagenta: Color(0xFFBB9AF7),
        brightCyan: Color(0xFF7DCFFF),
        brightWhite: Color(0xFFC0CAF5),
        searchHitBackground: Color(0xFF7AA2F7),
        searchHitBackgroundCurrent: Color(0xFF9ECE6A),
        searchHitForeground: Color(0xFF1A1B26),
      ),
    ),
    TerminalThemePreset(
      id: 'dracula',
      name: 'Dracula',
      theme: TerminalTheme(
        cursor: Color(0xFFF8F8F2),
        selection: Color(0x8044475A),
        foreground: Color(0xFFF8F8F2),
        background: Color(0xFF282A36),
        black: Color(0xFF21222C),
        red: Color(0xFFFF5555),
        green: Color(0xFF50FA7B),
        yellow: Color(0xFFF1FA8C),
        blue: Color(0xFFBD93F9),
        magenta: Color(0xFFFF79C6),
        cyan: Color(0xFF8BE9FD),
        white: Color(0xFFF8F8F2),
        brightBlack: Color(0xFF6272A4),
        brightRed: Color(0xFFFF6E6E),
        brightGreen: Color(0xFF69FF94),
        brightYellow: Color(0xFFFFFFA5),
        brightBlue: Color(0xFFD6ACFF),
        brightMagenta: Color(0xFFFF92DF),
        brightCyan: Color(0xFFA4FFFF),
        brightWhite: Color(0xFFFFFFFF),
        searchHitBackground: Color(0xFFBD93F9),
        searchHitBackgroundCurrent: Color(0xFF50FA7B),
        searchHitForeground: Color(0xFF282A36),
      ),
    ),
    TerminalThemePreset(
      id: 'nord',
      name: 'Nord',
      theme: TerminalTheme(
        cursor: Color(0xFF88C0D0),
        selection: Color(0x80434C5E),
        foreground: Color(0xFFD8DEE9),
        background: Color(0xFF2E3440),
        black: Color(0xFF3B4252),
        red: Color(0xFFBF616A),
        green: Color(0xFFA3BE8C),
        yellow: Color(0xFFEBCB8B),
        blue: Color(0xFF81A1C1),
        magenta: Color(0xFFB48EAD),
        cyan: Color(0xFF88C0D0),
        white: Color(0xFFE5E9F0),
        brightBlack: Color(0xFF4C566A),
        brightRed: Color(0xFFBF616A),
        brightGreen: Color(0xFFA3BE8C),
        brightYellow: Color(0xFFEBCB8B),
        brightBlue: Color(0xFF81A1C1),
        brightMagenta: Color(0xFFB48EAD),
        brightCyan: Color(0xFF8FBCBB),
        brightWhite: Color(0xFFECEFF4),
        searchHitBackground: Color(0xFF88C0D0),
        searchHitBackgroundCurrent: Color(0xFFA3BE8C),
        searchHitForeground: Color(0xFF2E3440),
      ),
    ),
  ];

  static TerminalTheme byId(String id) {
    return presets
        .firstWhere((p) => p.id == id, orElse: () => presets.first)
        .theme;
  }
}
