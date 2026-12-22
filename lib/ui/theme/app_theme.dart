import '../l10n/material.dart';

/// Custom editorial fintech color palette for SMRT Ledger:
/// Light ("Warm Bahi Khata — Alabaster Paper & Deep Forest Teal")
/// Dark  ("Obsidian Ledger — Deep Slate & Crisp Emerald/Coral")
@immutable
class SmrtColors extends ThemeExtension<SmrtColors> {
  final Color canvas;
  final Color surface;
  final Color surfaceElevated;
  final Color surfaceSubtle;
  final Color border;
  final Color borderStrong;
  final Color brand;
  final Color brandOn;
  final Color brandSoft;
  final Color brass;
  final Color brassSoft;
  final Color credit; // Receivable / You Got / Emerald
  final Color creditSoft;
  final Color debit; // Payable / You Gave / Vermilion
  final Color debitSoft;
  final Color warning;
  final Color warningSoft;
  final Color inkPrimary;
  final Color inkSecondary;
  final Color inkMuted;

  const SmrtColors({
    required this.canvas,
    required this.surface,
    required this.surfaceElevated,
    required this.surfaceSubtle,
    required this.border,
    required this.borderStrong,
    required this.brand,
    required this.brandOn,
    required this.brandSoft,
    required this.brass,
    required this.brassSoft,
    required this.credit,
    required this.creditSoft,
    required this.debit,
    required this.debitSoft,
    required this.warning,
    required this.warningSoft,
    required this.inkPrimary,
    required this.inkSecondary,
    required this.inkMuted,
  });

  static const SmrtColors light = SmrtColors(
    canvas: Color(0xFFF6F5F1),
    surface: Color(0xFFFFFFFF),
    surfaceElevated: Color(0xFFFCFBF8),
    surfaceSubtle: Color(0xFFEFECE4),
    border: Color(0xFFE5E2D9),
    borderStrong: Color(0xFFD0CCC0),
    brand: Color(0xFF0F3D3E),
    brandOn: Color(0xFFFFFFFF),
    brandSoft: Color(0xFFE3EFEF),
    brass: Color(0xFF8F5E1E),
    brassSoft: Color(0xFFFBF3E4),
    credit: Color(0xFF0D7A5F),
    creditSoft: Color(0xFFE5F5F0),
    debit: Color(0xFFBF3532),
    debitSoft: Color(0xFFFDECEC),
    warning: Color(0xFFB45309),
    warningSoft: Color(0xFFFEF3C7),
    inkPrimary: Color(0xFF141B1A),
    inkSecondary: Color(0xFF525E5B),
    inkMuted: Color(0xFF66716E),
  );

  static const SmrtColors dark = SmrtColors(
    canvas: Color(0xFF0D1111),
    surface: Color(0xFF141A1A),
    surfaceElevated: Color(0xFF1B2323),
    surfaceSubtle: Color(0xFF1E2727),
    border: Color(0xFF253030),
    borderStrong: Color(0xFF334242),
    brand: Color(0xFF2BB696),
    brandOn: Color(0xFF071B17),
    brandSoft: Color(0xFF132D27),
    brass: Color(0xFFD9A354),
    brassSoft: Color(0xFF2B2214),
    credit: Color(0xFF34D399),
    creditSoft: Color(0xFF0E2A22),
    debit: Color(0xFFF87171),
    debitSoft: Color(0xFF2E1618),
    warning: Color(0xFFFBBF24),
    warningSoft: Color(0xFF2B2210),
    inkPrimary: Color(0xFFF1F4F3),
    inkSecondary: Color(0xFF9EABA8),
    inkMuted: Color(0xFF8B9996),
  );

  /// For people who need more contrast: black or white text, and lines that can be seen.
  SmrtColors get withHighContrast {
    final isDark = canvas.computeLuminance() < 0.5;
    return copyWith(
      canvas: isDark ? Colors.black : Colors.white,
      surface: isDark ? Colors.black : Colors.white,
      surfaceElevated: isDark ? Colors.black : Colors.white,
      border: isDark ? const Color(0xFF9EABA8) : const Color(0xFF525E5B),
      borderStrong: isDark ? Colors.white : Colors.black,
      brand: isDark ? const Color(0xFF6FE8CC) : const Color(0xFF062627),
      brass: isDark ? const Color(0xFFFFD08A) : const Color(0xFF5C3A08),
      credit: isDark ? const Color(0xFF6FF0C0) : const Color(0xFF05503D),
      debit: isDark ? const Color(0xFFFFA8A8) : const Color(0xFF8E1512),
      warning: isDark ? const Color(0xFFFFD95A) : const Color(0xFF7A3403),
      inkPrimary: isDark ? Colors.white : Colors.black,
      inkSecondary: isDark ? const Color(0xFFE3EAE8) : const Color(0xFF242C2A),
      inkMuted: isDark ? const Color(0xFFD0DAD7) : const Color(0xFF3A4441),
    );
  }

  @override
  SmrtColors copyWith({
    Color? canvas,
    Color? surface,
    Color? surfaceElevated,
    Color? surfaceSubtle,
    Color? border,
    Color? borderStrong,
    Color? brand,
    Color? brandOn,
    Color? brandSoft,
    Color? brass,
    Color? brassSoft,
    Color? credit,
    Color? creditSoft,
    Color? debit,
    Color? debitSoft,
    Color? warning,
    Color? warningSoft,
    Color? inkPrimary,
    Color? inkSecondary,
    Color? inkMuted,
  }) {
    return SmrtColors(
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      surfaceSubtle: surfaceSubtle ?? this.surfaceSubtle,
      border: border ?? this.border,
      borderStrong: borderStrong ?? this.borderStrong,
      brand: brand ?? this.brand,
      brandOn: brandOn ?? this.brandOn,
      brandSoft: brandSoft ?? this.brandSoft,
      brass: brass ?? this.brass,
      brassSoft: brassSoft ?? this.brassSoft,
      credit: credit ?? this.credit,
      creditSoft: creditSoft ?? this.creditSoft,
      debit: debit ?? this.debit,
      debitSoft: debitSoft ?? this.debitSoft,
      warning: warning ?? this.warning,
      warningSoft: warningSoft ?? this.warningSoft,
      inkPrimary: inkPrimary ?? this.inkPrimary,
      inkSecondary: inkSecondary ?? this.inkSecondary,
      inkMuted: inkMuted ?? this.inkMuted,
    );
  }

  @override
  SmrtColors lerp(ThemeExtension<SmrtColors>? other, double t) {
    if (other is! SmrtColors) return this;
    return SmrtColors(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      surfaceSubtle: Color.lerp(surfaceSubtle, other.surfaceSubtle, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      brand: Color.lerp(brand, other.brand, t)!,
      brandOn: Color.lerp(brandOn, other.brandOn, t)!,
      brandSoft: Color.lerp(brandSoft, other.brandSoft, t)!,
      brass: Color.lerp(brass, other.brass, t)!,
      brassSoft: Color.lerp(brassSoft, other.brassSoft, t)!,
      credit: Color.lerp(credit, other.credit, t)!,
      creditSoft: Color.lerp(creditSoft, other.creditSoft, t)!,
      debit: Color.lerp(debit, other.debit, t)!,
      debitSoft: Color.lerp(debitSoft, other.debitSoft, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningSoft: Color.lerp(warningSoft, other.warningSoft, t)!,
      inkPrimary: Color.lerp(inkPrimary, other.inkPrimary, t)!,
      inkSecondary: Color.lerp(inkSecondary, other.inkSecondary, t)!,
      inkMuted: Color.lerp(inkMuted, other.inkMuted, t)!,
    );
  }
}

extension SmrtThemeContext on BuildContext {
  SmrtColors get colors =>
      Theme.of(this).extension<SmrtColors>() ?? SmrtColors.light;
  bool get isDesktop => MediaQuery.sizeOf(this).width >= 1080;
  bool get isTablet =>
      MediaQuery.sizeOf(this).width >= 720 &&
      MediaQuery.sizeOf(this).width < 1080;
  bool get isMobile => MediaQuery.sizeOf(this).width < 720;
}

class SmrtTheme {
  static const List<String> _fallbackFonts = ['NotoSans', 'sans-serif'];

  static TextStyle mono({
    double size = 12,
    FontWeight weight = FontWeight.w500,
    Color? color,
  }) {
    return TextStyle(
      fontFamily: 'JetBrainsMono',
      fontFamilyFallback: _fallbackFonts,
      fontSize: size,
      fontWeight: weight,
      color: color,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }

  static TextStyle numeric({
    double size = 16,
    FontWeight weight = FontWeight.w700,
    Color? color,
    double? letterSpacing,
  }) {
    return TextStyle(
      fontFamily: 'PlusJakartaSans',
      fontFamilyFallback: _fallbackFonts,
      fontSize: size,
      fontWeight: weight,
      color: color,
      letterSpacing: letterSpacing ?? -0.3,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }

  static ThemeData build(Brightness brightness, {bool highContrast = false}) {
    final plain = brightness == Brightness.dark ? SmrtColors.dark : SmrtColors.light;
    final c = highContrast ? plain.withHighContrast : plain;

    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: c.brand,
      onPrimary: c.brandOn,
      secondary: c.brass,
      onSecondary: Colors.white,
      error: c.debit,
      onError: Colors.white,
      surface: c.surface,
      onSurface: c.inkPrimary,
      outline: c.border,
      outlineVariant: c.borderStrong,
      surfaceContainerHighest: c.surfaceSubtle,
    );

    final baseText = TextTheme(
      displaySmall: TextStyle(
        fontFamily: 'PlusJakartaSans',
        fontFamilyFallback: _fallbackFonts,
        fontSize: 28,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.7,
        color: c.inkPrimary,
      ),
      headlineMedium: TextStyle(
        fontFamily: 'PlusJakartaSans',
        fontFamilyFallback: _fallbackFonts,
        fontSize: 22,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
        color: c.inkPrimary,
      ),
      headlineSmall: TextStyle(
        fontFamily: 'PlusJakartaSans',
        fontFamilyFallback: _fallbackFonts,
        fontSize: 18,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
        color: c.inkPrimary,
      ),
      titleMedium: TextStyle(
        fontFamily: 'PlusJakartaSans',
        fontFamilyFallback: _fallbackFonts,
        fontSize: 15,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.1,
        color: c.inkPrimary,
      ),
      titleSmall: TextStyle(
        fontFamily: 'PlusJakartaSans',
        fontFamilyFallback: _fallbackFonts,
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: c.inkSecondary,
      ),
      bodyLarge: TextStyle(
        fontFamily: 'PlusJakartaSans',
        fontFamilyFallback: _fallbackFonts,
        fontSize: 14.5,
        fontWeight: FontWeight.w500,
        letterSpacing: 0,
        color: c.inkPrimary,
      ),
      bodyMedium: TextStyle(
        fontFamily: 'PlusJakartaSans',
        fontFamilyFallback: _fallbackFonts,
        fontSize: 13.5,
        fontWeight: FontWeight.w400,
        color: c.inkPrimary,
      ),
      bodySmall: TextStyle(
        fontFamily: 'PlusJakartaSans',
        fontFamilyFallback: _fallbackFonts,
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: c.inkSecondary,
      ),
      labelLarge: TextStyle(
        fontFamily: 'PlusJakartaSans',
        fontFamilyFallback: _fallbackFonts,
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
        color: c.inkPrimary,
      ),
      labelSmall: TextStyle(
        fontFamily: 'PlusJakartaSans',
        fontFamilyFallback: _fallbackFonts,
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.4,
        color: c.inkMuted,
      ),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: c.canvas,
      fontFamily: 'PlusJakartaSans',
      fontFamilyFallback: _fallbackFonts,
      textTheme: baseText,
      extensions: [c],
      dividerTheme: DividerThemeData(color: c.border, thickness: 1, space: 1),
      appBarTheme: AppBarTheme(
        backgroundColor: c.canvas,
        foregroundColor: c.inkPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: baseText.headlineSmall,
      ),
      cardTheme: CardThemeData(
        color: c.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: c.border, width: 1),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.surfaceElevated,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(11),
          borderSide: BorderSide(color: c.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(11),
          borderSide: BorderSide(color: c.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(11),
          borderSide: BorderSide(color: c.brand, width: 1.6),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(11),
          borderSide: BorderSide(color: c.debit, width: 1.3),
        ),
        labelStyle: TextStyle(color: c.inkSecondary, fontSize: 13.5),
        hintStyle: TextStyle(color: c.inkMuted, fontSize: 13.5),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: c.brand,
          foregroundColor: c.brandOn,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
          ),
          textStyle: const TextStyle(
            fontFamily: 'PlusJakartaSans',
            fontFamilyFallback: _fallbackFonts,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: c.inkPrimary,
          side: BorderSide(color: c.borderStrong),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
          ),
          textStyle: const TextStyle(
            fontFamily: 'PlusJakartaSans',
            fontFamilyFallback: _fallbackFonts,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          foregroundColor: c.inkSecondary,
          selectedForegroundColor: c.brand,
          selectedBackgroundColor: c.brandSoft,
          side: BorderSide(color: c.borderStrong),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          textStyle: const TextStyle(
            fontFamily: 'PlusJakartaSans',
            fontFamilyFallback: _fallbackFonts,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        showCheckmark: false,
        selectedColor: c.brandSoft,
        labelStyle: baseText.bodySmall?.copyWith(
          fontWeight: FontWeight.w600,
          color: WidgetStateColor.resolveWith(
            (s) => s.contains(WidgetState.selected) ? c.brand : c.inkSecondary,
          ),
        ),
        // ChoiceChip uses this one while it is selected.
        secondaryLabelStyle: baseText.bodySmall?.copyWith(
          fontWeight: FontWeight.w700,
          color: c.brand,
        ),
      ),
      listTileTheme: ListTileThemeData(
        titleTextStyle: baseText.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
        subtitleTextStyle: baseText.bodySmall,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: brightness == Brightness.dark
            ? const Color(0xFF233030)
            : const Color(0xFF141B1A),
        contentTextStyle: const TextStyle(
          fontFamily: 'PlusJakartaSans',
          fontFamilyFallback: _fallbackFonts,
          color: Colors.white,
          fontSize: 13.5,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }
}
