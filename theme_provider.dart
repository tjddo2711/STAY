import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ThemeProvider extends ChangeNotifier {
  bool _isDark = false;
  bool _disposed = false;
  int _revision = 0;

  bool get isDark => _isDark;

  ThemeMode get themeMode =>
      _isDark ? ThemeMode.dark : ThemeMode.light;

  ThemeProvider() {
    loadTheme();
  }

  Future<void> loadTheme() async {
    final revision = _revision;

    try {
      final prefs = await SharedPreferences.getInstance();

      final savedTheme =
          prefs.getBool('isDarkMode') ??
              prefs.getBool('dark_mode') ??
              false;

      if (_disposed || revision != _revision) return;

      if (_isDark != savedTheme) {
        _isDark = savedTheme;
        notifyListeners();
      }
    } catch (e) {
      debugPrint('테마 불러오기 실패: $e');
    }
  }

  Future<void> setDarkMode(bool value) async {
    if (_disposed) return;

    final revision = ++_revision;

    if (_isDark != value) {
      _isDark = value;
      notifyListeners();
    }

    try {
      final prefs = await SharedPreferences.getInstance();

      if (revision != _revision) return;

      final saved = await prefs.setBool('isDarkMode', value);

      if (!saved) {
        debugPrint('테마 설정 저장 실패');
      }
    } catch (e) {
      debugPrint('테마 설정 오류: $e');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}