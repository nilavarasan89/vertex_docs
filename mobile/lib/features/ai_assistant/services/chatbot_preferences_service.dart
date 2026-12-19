import 'package:shared_preferences/shared_preferences.dart';

class ChatbotPreferencesService {
  static const String _styleKey = 'vertex_ai_response_style';
  static const String _autoReadKey = 'vertex_ai_auto_read_aloud';

  Future<String> getResponseStyle() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_styleKey) ?? 'Balanced';
  }

  Future<void> setResponseStyle(String style) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_styleKey, style);
  }

  Future<bool> getAutoReadAloud() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_autoReadKey) ?? false;
  }

  Future<void> setAutoReadAloud(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoReadKey, value);
  }
}
