import 'package:flutter/material.dart';
import 'package:tasklens/domain/entities/task_models.dart';

class TaskLensColors {
  static const Color brandPurple = Color(0xFF7C3AED);
  static const Color brandPurpleDeep = Color(0xFF5B21B6);
  static const Color brandPurpleSoft = Color(0xFFF3EEFF);
  static const Color pageBackgroundLight = Color(0xFFF8F7FC);
  static const Color cardBorderLight = Color(0xFFEBE7F5);

  static Color quadrantAccent(TaskQuadrant? quadrant) {
    return switch (quadrant) {
      TaskQuadrant.q1 => const Color(0xFFDC2626),
      TaskQuadrant.q2 => const Color(0xFF2563EB),
      TaskQuadrant.q3 => const Color(0xFFD97706),
      TaskQuadrant.q4 => const Color(0xFF059669),
      null => const Color(0xFF6B7280),
    };
  }

  static Color quadrantTint(TaskQuadrant? quadrant) {
    return switch (quadrant) {
      TaskQuadrant.q1 => const Color(0xFFFEE2E2),
      TaskQuadrant.q2 => const Color(0xFFDBEAFE),
      TaskQuadrant.q3 => const Color(0xFFFEF3C7),
      TaskQuadrant.q4 => const Color(0xFFD1FAE5),
      null => const Color(0xFFF3F4F6),
    };
  }
}

class TaskLensTheme {
  static const Color seedColor = TaskLensColors.brandPurple;

  static ThemeData light() {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: seedColor,
      brightness: Brightness.light,
      surface: Colors.white,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: TaskLensColors.pageBackgroundLight,
      appBarTheme: const AppBarTheme(
        backgroundColor: TaskLensColors.pageBackgroundLight,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        scrolledUnderElevation: 0.5,
      ),
      cardTheme: CardThemeData(
        color: Colors.white,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: TaskLensColors.cardBorderLight),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        indicatorColor: TaskLensColors.brandPurpleSoft,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const IconThemeData(color: TaskLensColors.brandPurple);
          }
          return IconThemeData(color: colorScheme.onSurfaceVariant);
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: TaskLensColors.brandPurple,
            );
          }
          return TextStyle(
            fontSize: 12,
            color: colorScheme.onSurfaceVariant,
          );
        }),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: TaskLensColors.cardBorderLight),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: TaskLensColors.cardBorderLight),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(
            color: TaskLensColors.brandPurple,
            width: 1.5,
          ),
        ),
      ),
    );
  }

  static ThemeData dark() {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: seedColor,
      brightness: Brightness.dark,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      appBarTheme: const AppBarTheme(
        centerTitle: false,
        scrolledUnderElevation: 1,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
    );
  }
}
