import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'constants.dart';

class AppTheme {
  static ThemeData lightTheme = ThemeData(
    brightness: Brightness.light,
    primaryColor: kPrimaryColor,
    scaffoldBackgroundColor: kBackgroundColor,
    dialogBackgroundColor: Colors.white,
    cardColor: Colors.white,
    colorScheme: ColorScheme.fromSeed(
      seedColor: kPrimaryColor,
      primary: kPrimaryColor,
      surface: kSurfaceColor,
      background: kBackgroundColor,
      onPrimary: Colors.white,
      onSurface: kTextPrimaryColor,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kCardRadius),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
    ),
    textTheme: GoogleFonts.latoTextTheme().copyWith(
      headlineMedium: GoogleFonts.lato(
        fontWeight: FontWeight.bold,
        color: kTextPrimaryColor,
      ),
      bodyLarge: GoogleFonts.lato(color: kTextPrimaryColor),
      bodyMedium: GoogleFonts.lato(color: kTextSecondaryColor),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      iconTheme: IconThemeData(color: kTextPrimaryColor),
      titleTextStyle: TextStyle(
        color: kTextPrimaryColor,
        fontSize: 20,
        fontWeight: FontWeight.bold,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: kPrimaryColor,
        foregroundColor: Colors.white,
        minimumSize: const Size(double.infinity, 50),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kButtonRadius),
        ),
        elevation: 0,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: kSurfaceColor,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: kDefaultPadding,
        vertical: 16,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(kDefaultRadius),
        borderSide: BorderSide(color: kPrimaryColor.withOpacity(0.1)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(kDefaultRadius),
        borderSide: BorderSide(color: kPrimaryColor.withOpacity(0.1)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(kDefaultRadius),
        borderSide: const BorderSide(color: kPrimaryColor),
      ),
      hintStyle: const TextStyle(color: kTextSecondaryColor),
    ),
  );

  static ThemeData darkTheme = ThemeData(
    brightness: Brightness.dark,
    primaryColor: kPrimaryColor, // #00C8FF
    scaffoldBackgroundColor: kDarkBackgroundColor, // #05070A
    cardColor: kDarkSurfaceColor, // #111827
    dialogBackgroundColor: kDarkSurfaceColor,
    dividerTheme: const DividerThemeData(color: kDarkDividerColor), // rgba(255,255,255,0.06)
    iconTheme: const IconThemeData(color: Color(0xFFFFFFFF)),
    primaryIconTheme: const IconThemeData(color: kPrimaryColor),
    cardTheme: CardThemeData(
      color: kDarkSurfaceColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kCardRadius),
        side: const BorderSide(color: kDarkDividerColor, width: 1), // Subtle card border
      ),
      elevation: 0,
    ),
    colorScheme: const ColorScheme.dark(
      primary: kPrimaryColor,
      surface: kDarkSurfaceColor,
      background: kDarkBackgroundColor,
      onPrimary: Colors.white,
      onSurface: Colors.white,
      onBackground: Colors.white,
      secondary: kPrimaryColor,
      error: kErrorColor,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: kDarkSurfaceColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kCardRadius),
        side: const BorderSide(color: kDarkDividerColor, width: 1), // Subtle dialog border
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: kDarkSurfaceColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
        side: BorderSide(color: kDarkDividerColor, width: 1), // Subtle bottom sheet border
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: MaterialStateProperty.resolveWith<Color?>((states) {
        if (states.contains(MaterialState.selected)) {
          return const Color(0xFF00C8FF);
        }
        return const Color(0xFF8B949E);
      }),
      trackColor: MaterialStateProperty.resolveWith<Color?>((states) {
        if (states.contains(MaterialState.selected)) {
          return const Color(0xFF00C8FF).withOpacity(0.35);
        }
        return const Color(0xFF161B22);
      }),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        iconColor: MaterialStateProperty.resolveWith<Color?>((states) {
          if (states.contains(MaterialState.hovered)) {
            return const Color(0xFF00C8FF); // Hover: Aqua
          }
          return Colors.white; // Default: White
        }),
      ),
    ),
    textTheme: GoogleFonts.latoTextTheme(ThemeData.dark().textTheme).copyWith(
      headlineLarge: GoogleFonts.lato(
        fontWeight: FontWeight.bold,
        color: kDarkTextPrimary,
      ),
      headlineMedium: GoogleFonts.lato(
        fontWeight: FontWeight.bold,
        color: kDarkTextPrimary,
      ),
      titleLarge: GoogleFonts.lato(
        fontWeight: FontWeight.w600,
        color: kDarkTextPrimary,
      ),
      titleMedium: GoogleFonts.lato(
        fontWeight: FontWeight.w500,
        color: kDarkTextPrimary,
      ),
      bodyLarge: GoogleFonts.lato(color: kDarkTextPrimary),
      bodyMedium: GoogleFonts.lato(color: kDarkTextSecondary),
      bodySmall: GoogleFonts.lato(color: kDarkTextMuted),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      iconTheme: IconThemeData(color: Colors.white),
      actionsIconTheme: IconThemeData(color: Colors.white),
      titleTextStyle: TextStyle(
        color: Colors.white,
        fontSize: 20,
        fontWeight: FontWeight.bold,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: kDarkSurfaceColor,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: kDefaultPadding,
        vertical: 16,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(kDefaultRadius),
        borderSide: const BorderSide(color: kDarkDividerColor, width: 1),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(kDefaultRadius),
        borderSide: const BorderSide(color: kDarkDividerColor, width: 1),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(kDefaultRadius),
        borderSide: const BorderSide(color: kPrimaryColor, width: 1.5),
      ),
      hintStyle: const TextStyle(color: kDarkTextMuted),
    ),
  );

  // ── Context-aware color helpers for dark mode ──

  static Color bubbleReceived(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? kDarkBubbleReceived
        : kSecondaryColor.withOpacity(0.5);
  }

  static Color bubbleSent(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? kDarkBubbleSent
        : kPrimaryColor;
  }

  static Color textPrimary(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? kDarkTextPrimary
        : kTextPrimaryColor;
  }

  static Color textSecondary(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? kDarkTextSecondary
        : kTextSecondaryColor;
  }

  static Color textMuted(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? kDarkTextMuted
        : kTextSecondaryColor.withOpacity(0.7);
  }

  // Reply preview bar background
  static Color replyBarBackground(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? Colors.white.withOpacity(0.08)
        : Colors.grey.shade100;
  }

  static Color inputBackground(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark
        ? kDarkInputBackground
        : Colors.white;
  }

  // Premium glassmorphic app bar background
  static Widget appBarGlass(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ClipRect(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(
          sigmaX: isDark ? 15.0 : 10.0,
          sigmaY: isDark ? 15.0 : 10.0,
        ),
        child: Container(
          decoration: BoxDecoration(
            color: isDark
                ? const Color(0xD905070A) // Premium matte/glass dark color (85% opacity)
                : Colors.white.withOpacity(0.85),
            border: Border(
              bottom: BorderSide(
                color: isDark
                    ? const Color(0x0FFFFFFF) // rgba(255,255,255,0.06)
                    : Colors.black.withOpacity(0.05),
                width: 1,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
