// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:xterm/xterm.dart' show TerminalTheme;

import '../data/connection.dart';
import '../data/preferences.dart';

const monoFont = 'JetBrains Mono';
const displayFont = 'Sora';

/// Colour roles used across the app. Status colours keep one meaning each.
class ZColors extends ThemeExtension<ZColors> {
  const ZColors({
    required this.canvas,
    required this.surface,
    required this.raised,
    required this.line,
    required this.text,
    required this.muted,
    required this.accent,
    required this.onAccent,
    required this.good,
    required this.warn,
    required this.bad,
    required this.dark,
  });

  final Color canvas, surface, raised, line, text, muted, accent, onAccent;
  final Color good, warn, bad;
  final bool dark;

  // Glazed tile: lapis grounds, turquoise for action, gold kept for the mark.
  static const _dark = ZColors(
    canvas: Color(0xff0f1430),
    surface: Color(0xff151b3d),
    raised: Color(0xff202953),
    line: Color(0xff2a3464),
    text: Color(0xffe9edfb),
    muted: Color(0xff9ca7d0),
    accent: Color(0xff55d5de),
    onAccent: Color(0xff05272c),
    good: Color(0xff7fdc9c),
    warn: Color(0xfff4c462),
    bad: Color(0xffff9189),
    dark: true,
  );
  static const _light = ZColors(
    canvas: Color(0xfff6f7fc),
    surface: Color(0xffffffff),
    raised: Color(0xffe8ecf8),
    line: Color(0xffd5dbee),
    text: Color(0xff131a3a),
    muted: Color(0xff545f88),
    accent: Color(0xff2a41b8),
    onAccent: Color(0xffffffff),
    good: Color(0xff1b7746),
    warn: Color(0xff875800),
    bad: Color(0xffb5312e),
    dark: false,
  );

  /// The lapis bar across the top. It looks the same in both themes.
  static const frame = ZColors(
    canvas: Color(0xff17256f),
    surface: Color(0xff1f3189),
    raised: Color(0xff2e44a8),
    line: Color(0xff4258bd),
    text: Color(0xfff1f4ff),
    muted: Color(0xffbcc7f4),
    accent: Color(0xff5fe0e6),
    onAccent: Color(0xff06262b),
    good: Color(0xff8fe6a9),
    warn: Color(0xfff6cb70),
    bad: Color(0xffffa59e),
    dark: true,
  );

  static ZColors of(Brightness brightness, Accent accent) {
    final dark = brightness == Brightness.dark;
    final base = dark ? _dark : _light;
    final (color, on) = switch (accent) {
      Accent.glaze => (base.accent, base.onAccent),
      Accent.blue =>
        dark
            ? (const Color(0xff8fb4ff), const Color(0xff0b1c4a))
            : (const Color(0xff0a63ad), Colors.white),
      Accent.gold =>
        dark
            ? (const Color(0xfff0bd5c), const Color(0xff2e2004))
            : (const Color(0xff865500), Colors.white),
      Accent.violet =>
        dark
            ? (const Color(0xffc3adf7), const Color(0xff24144c))
            : (const Color(0xff6b3fb0), Colors.white),
    };
    return ZColors(
      canvas: base.canvas,
      surface: base.surface,
      raised: base.raised,
      line: base.line,
      text: base.text,
      muted: base.muted,
      accent: color,
      onAccent: on,
      good: base.good,
      warn: base.warn,
      bad: base.bad,
      dark: dark,
    );
  }

  Color label(ServerLabel value) => switch (value) {
    ServerLabel.none => muted,
    ServerLabel.red => bad,
    ServerLabel.amber => warn,
    ServerLabel.green => good,
    ServerLabel.blue =>
      dark ? const Color(0xff8fb4ff) : const Color(0xff0a63ad),
    ServerLabel.violet =>
      dark ? const Color(0xffc3adf7) : const Color(0xff6b3fb0),
  };

  /// Utilisation colour: calm until it needs attention.
  Color load(double fraction) => fraction >= .9
      ? bad
      : fraction >= .75
      ? warn
      : accent;

  TerminalTheme get terminal => TerminalTheme(
    cursor: accent,
    selection: accent.withValues(alpha: .28),
    foreground: text,
    background: canvas,
    black: dark ? const Color(0xff2a3464) : const Color(0xff131a3a),
    red: bad,
    green: good,
    yellow: warn,
    blue: label(ServerLabel.blue),
    magenta: label(ServerLabel.violet),
    cyan: dark ? const Color(0xff55d5de) : const Color(0xff0b6f7a),
    white: dark ? const Color(0xffcdd5ef) : const Color(0xff545f88),
    brightBlack: muted,
    brightRed: dark ? const Color(0xffffa79f) : const Color(0xff8f261c),
    brightGreen: dark ? const Color(0xff9ce3b5) : const Color(0xff145c31),
    brightYellow: dark ? const Color(0xfff3cf86) : const Color(0xff6b4500),
    brightBlue: dark ? const Color(0xffb0d0fb) : const Color(0xff134788),
    brightMagenta: dark ? const Color(0xffd4c7fa) : const Color(0xff4a308e),
    brightCyan: dark ? const Color(0xffa3e0e4) : const Color(0xff0b555c),
    brightWhite: dark ? const Color(0xffffffff) : const Color(0xff131a3a),
    searchHitBackground: warn.withValues(alpha: .35),
    searchHitBackgroundCurrent: warn,
    searchHitForeground: canvas,
  );

  @override
  ZColors copyWith() => this;
  @override
  ZColors lerp(ZColors? other, double t) =>
      t < .5 || other == null ? this : other;
}

extension ZTheme on BuildContext {
  ZColors get z => Theme.of(this).extension<ZColors>()!;
}

ThemeData buildTheme(Brightness brightness, Accent accent) =>
    _themeFor(ZColors.of(brightness, accent));

/// For widgets that sit on the lapis bar.
final frameTheme = _themeFor(ZColors.frame);

ThemeData _themeFor(ZColors z) {
  final brightness = z.dark ? Brightness.dark : Brightness.light;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: z.accent,
        brightness: brightness,
      ).copyWith(
        primary: z.accent,
        onPrimary: z.onAccent,
        surface: z.surface,
        onSurface: z.text,
        onSurfaceVariant: z.muted,
        surfaceContainerLowest: z.canvas,
        surfaceContainerLow: z.surface,
        surfaceContainer: z.surface,
        surfaceContainerHigh: z.surface,
        surfaceContainerHighest: z.raised,
        outline: z.line,
        outlineVariant: z.line,
        error: z.bad,
        secondaryContainer: z.accent.withValues(alpha: .16),
        onSecondaryContainer: z.text,
        surfaceTint: Colors.transparent,
      );
  final radius = BorderRadius.circular(5);
  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: color, width: width),
      );
  const label = TextStyle(
    fontFamily: 'Inter',
    fontSize: 13,
    fontWeight: FontWeight.w500,
  );
  final shape = RoundedRectangleBorder(borderRadius: radius);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    extensions: [z],
    fontFamily: 'Inter',
    scaffoldBackgroundColor: z.canvas,
    dividerColor: z.line,
    dividerTheme: DividerThemeData(color: z.line, space: 1, thickness: 1),
    visualDensity: VisualDensity.compact,
    splashFactory: NoSplash.splashFactory,
    textTheme: TextTheme(
      titleLarge: TextStyle(
        fontFamily: displayFont,
        fontSize: 19,
        fontWeight: FontWeight.w600,
        color: z.text,
        letterSpacing: -.3,
      ),
      titleMedium: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: z.text,
      ),
      bodyLarge: TextStyle(fontSize: 13, color: z.text),
      bodyMedium: TextStyle(fontSize: 13, height: 1.45, color: z.text),
      bodySmall: TextStyle(fontSize: 12, height: 1.4, color: z.muted),
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: z.canvas,
      contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 11),
      border: border(z.line),
      enabledBorder: border(z.line),
      focusedBorder: border(z.accent, 1.5),
      errorBorder: border(z.bad),
      focusedErrorBorder: border(z.bad, 1.5),
      hintStyle: TextStyle(fontSize: 13, color: z.muted),
      labelStyle: TextStyle(fontSize: 13, color: z.muted),
      helperMaxLines: 3,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        textStyle: label,
        shape: shape,
        minimumSize: const Size(0, 32),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 16),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        textStyle: label,
        shape: shape,
        foregroundColor: z.text,
        side: BorderSide(color: z.line),
        minimumSize: const Size(0, 32),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 14),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        textStyle: label,
        shape: shape,
        minimumSize: const Size(0, 32),
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        shape: shape,
        iconSize: 17,
        minimumSize: const Size(30, 30),
        fixedSize: const Size(30, 30),
        padding: EdgeInsets.zero,
        foregroundColor: z.muted,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        textStyle: label,
        shape: shape,
        side: BorderSide(color: z.line),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 450),
      decoration: BoxDecoration(
        color: z.dark ? const Color(0xff33407a) : const Color(0xff131a3a),
        borderRadius: BorderRadius.circular(6),
      ),
      textStyle: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 12,
        color: Color(0xfff1f4ff),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: z.surface,
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: BorderSide(color: z.line),
      ),
      textStyle: TextStyle(fontFamily: 'Inter', fontSize: 13, color: z.text),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontFamily: 'Inter',
          fontSize: 13,
          color: states.contains(WidgetState.disabled) ? z.muted : z.text,
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: z.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: z.line),
      ),
      titleTextStyle: TextStyle(
        fontFamily: displayFont,
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: z.text,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      width: 520,
      backgroundColor: z.raised,
      contentTextStyle: TextStyle(
        fontFamily: 'Inter',
        fontSize: 13,
        color: z.text,
      ),
      closeIconColor: z.muted,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: BorderSide(color: z.line),
      ),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thickness: const WidgetStatePropertyAll(7),
      radius: const Radius.circular(4),
      thumbColor: WidgetStatePropertyAll(z.muted.withValues(alpha: .35)),
    ),
  );
}
