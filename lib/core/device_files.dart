import 'package:flutter/services.dart';

/// Opening and saving attachment files through the Android side of the app.
class DeviceFiles {
  static const _channel = MethodChannel('aksmail/files');

  /// Opens the file in another app (PDF viewer, gallery, ...).
  static Future<void> open(String path, String mime) => _call('openFile', {'path': path, 'mime': mime});

  /// Copies the file to the phone's Downloads folder. Returns where it went.
  static Future<String> saveToDownloads(String path, String name, String mime) async =>
      await _call('saveToDownloads', {'path': path, 'name': name, 'mime': mime}) as String? ?? 'Downloads';

  /// Opens a link from an email in the browser or mail app.
  static Future<void> openUrl(String url) => _call('openUrl', {'url': url});

  static Future<Object?> _call(String method, Map<String, Object?> args) async {
    try {
      return await _channel.invokeMethod<Object?>(method, args);
    } on PlatformException catch (e) {
      throw DeviceFileException(e.message ?? 'The phone could not complete this.');
    } on MissingPluginException {
      throw DeviceFileException('This is available on Android only.');
    }
  }
}

class DeviceFileException implements Exception {
  DeviceFileException(this.message);
  final String message;
  @override
  String toString() => message;
}
