import 'package:flutter/material.dart';

class EditorTheme {
  static const Color playerStage = Color(0xFF000000);
  static const Color bgVoid = Color(0xFF080709); // background
  static const Color bgTrackAlt = Color(0xFF0C0A0F); // trackAlt
  static const Color bgDark = Color(0xFF100D13); // surface
  static const Color bgTrack = Color(0xFF100D13); // surface
  static const Color bgPanel = Color(0xFF18141C); // panel
  static const Color bgElevated = Color(0xFF18141C); // panel
  static const Color border = Color(0xFF2B2430);
  static const Color borderStrong = Color(0xFF3D3345);
  static const Color textPrimary = Color(0xFFE8E5EB); // text
  static const Color textSecondary = Color(0xFF99929F); // muted
  static const Color textMuted = Color(0xFF99929F); // muted
  static const Color accent = Color(0xFF9846D6);
  static const Color accentHover = Color(0xFFA85CE0);
  static const Color onAccent = Color(0xFFFFFFFF);
  static const Color selection = Color(0xFFB86BF0);
  static const Color accentBlue = accent; // alias compatível
  static const Color accentGreen = Color(0xFF55B990); // waveform / áudio ativo
  static const Color accentAmber = Color(0xFFE5A93C); // warning
  static const Color videoClip = Color(0xFF344D63);
  static const Color audioClip = Color(0xFF164638);
  static const Color waveform = Color(0xFF55B990);
  static const Color imageClip = Color(0xFF5C3D2E);
  static const Color playhead = Color(0xFFEF5350);

  /// Cores de Label padrão compatíveis com Adobe Premiere Pro.
  static const Map<String, Color> premiereLabels = {
    'Iris': Color(0xFF7B8CDE),
    'Caribbean': Color(0xFF39C5BB),
    'Lavender': Color(0xFFB39DDB),
    'Cerulean': Color(0xFF29B6F6),
    'Forest': Color(0xFF2E7D32),
    'Rose': Color(0xFFF06292),
    'Mango': Color(0xFFFFB74D),
    'Purple': Color(0xFF8E24AA),
    'Blue': Color(0xFF1E88E5),
    'Teal': Color(0xFF00897B),
    'Magenta': Color(0xFFD81B60),
    'Tan': Color(0xFFD7CCC8),
    'Green': Color(0xFF43A047),
    'Brown': Color(0xFF8D6E63),
    'Yellow': Color(0xFFFDD835),
    'Violet': Color(0xFF7E57C2),
  };

  static ThemeData build() {
    final shape4 = RoundedRectangleBorder(borderRadius: BorderRadius.circular(4));
    return ThemeData.dark(useMaterial3: true).copyWith(
      scaffoldBackgroundColor: bgVoid,
      colorScheme: const ColorScheme.dark(
        primary: accent,
        secondary: selection,
        surface: bgDark,
        onPrimary: onAccent,
        onSurface: textPrimary,
      ),
      dividerColor: border,
      dividerTheme: const DividerThemeData(
        color: border,
        thickness: 1,
        space: 1,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: bgPanel,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: const BorderSide(color: border),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: bgElevated,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(6),
          side: const BorderSide(color: border),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: bgVoid,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: border),
        ),
        textStyle: const TextStyle(fontSize: 11, color: textPrimary),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          elevation: const WidgetStatePropertyAll(0),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          ),
          minimumSize: const WidgetStatePropertyAll(Size(0, 30)),
          shape: WidgetStatePropertyAll(shape4),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
          ),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) return bgPanel;
            if (states.contains(WidgetState.pressed)) return bgVoid;
            if (states.contains(WidgetState.hovered)) return accentHover;
            return accent;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) return textMuted;
            if (states.contains(WidgetState.pressed)) return selection;
            return onAccent;
          }),
          side: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return const BorderSide(color: onAccent, width: 2);
            }
            if (states.contains(WidgetState.pressed)) {
              return const BorderSide(color: selection, width: 1);
            }
            return BorderSide.none;
          }),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          ),
          minimumSize: const WidgetStatePropertyAll(Size(0, 30)),
          shape: WidgetStatePropertyAll(shape4),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
          ),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) return bgPanel;
            return bgPanel;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) return textMuted;
            return textPrimary;
          }),
          side: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused) ||
                states.contains(WidgetState.pressed)) {
              return const BorderSide(color: selection, width: 1.5);
            }
            if (states.contains(WidgetState.hovered)) {
              return const BorderSide(color: textMuted, width: 1);
            }
            return const BorderSide(color: borderStrong, width: 1);
          }),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: textSecondary,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          minimumSize: const Size(0, 28),
          shape: shape4,
          textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
        ),
      ),
      sliderTheme: const SliderThemeData(
        trackHeight: 2,
        thumbShape: RoundSliderThumbShape(enabledThumbRadius: 5),
        overlayShape: RoundSliderOverlayShape(overlayRadius: 10),
        activeTrackColor: accent,
        inactiveTrackColor: borderStrong,
        thumbColor: textPrimary,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return onAccent;
          return textSecondary;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return accent;
          return borderStrong;
        }),
      ),
      scrollbarTheme: const ScrollbarThemeData(
        thickness: WidgetStatePropertyAll(6),
        radius: Radius.circular(3),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: bgVoid,
        isDense: true,
        hintStyle: const TextStyle(fontSize: 11, color: textMuted),
        labelStyle: const TextStyle(fontSize: 12, color: textSecondary),
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(4),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(4),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(4),
          borderSide: const BorderSide(color: selection, width: 2),
        ),
      ),
    );
  }
}
