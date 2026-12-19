import 'package:flutter/material.dart';

/// Centralized Light-only Theme Provider for Vertex Docs.
///
/// Always enforces [ThemeMode.light] across the entire application;
/// Dark Mode has been completely removed.
class ThemeProvider with ChangeNotifier {
  ThemeMode get themeMode => ThemeMode.light;
  bool get isInitialized => true;

  ThemeProvider({ThemeMode? initialMode});

  /// Retained as a no-op for API compatibility; always stays in Light Mode.
  Future<void> setThemeMode(ThemeMode mode) async {}

  String get themeModeName => 'light';

  Future<void> setThemeModeByName(String name) async {}

  bool isDarkMode(BuildContext context) => false;
}
