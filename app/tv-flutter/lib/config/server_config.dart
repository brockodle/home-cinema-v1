import 'package:shared_preferences/shared_preferences.dart';

const _kServerUrlKey = 'homecinema_server_url';

class ServerConfig {
  ServerConfig._();

  static Future<String?> loadServerUrl() async {
    final prefs = await SharedPreferences.getInstance();
    final url = prefs.getString(_kServerUrlKey)?.trim();
    if (url == null || url.isEmpty) return null;
    return url.replaceAll(RegExp(r'/+$'), '');
  }

  static Future<void> saveServerUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kServerUrlKey, url.trim().replaceAll(RegExp(r'/+$'), ''));
  }

  static Future<void> clearServerUrl() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kServerUrlKey);
  }
}
