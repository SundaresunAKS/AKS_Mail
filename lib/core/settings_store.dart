import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

/// Preferences in SharedPreferences; passwords in the Android Keystore-backed
/// secure storage (never written to plain preferences or the database).
class SettingsStore {
  static const _prefsKey = 'mail_settings_v1';
  static const _passwordKey = 'mail_password';
  static const _smtpPasswordKey = 'smtp_password';
  static const _secure = FlutterSecureStorage();

  Future<MailSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload(); // the background isolate may have a stale cache
    final raw = prefs.getString(_prefsKey);
    final json = raw == null ? <String, dynamic>{} : jsonDecode(raw) as Map<String, dynamic>;
    String password = '', smtpPassword = '';
    try {
      password = await _secure.read(key: _passwordKey) ?? '';
      smtpPassword = await _secure.read(key: _smtpPasswordKey) ?? '';
    } catch (_) {
      // Keystore unreadable (e.g. restored backup): ask for the password again.
    }
    return MailSettings.fromJson(json, password: password, smtpPassword: smtpPassword);
  }

  Future<void> save(MailSettings s) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(s.toJson()));
    await _secure.write(key: _passwordKey, value: s.password);
    await _secure.write(key: _smtpPasswordKey, value: s.smtpPassword);
  }
}
