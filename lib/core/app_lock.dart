import 'package:local_auth/local_auth.dart';

/// Fingerprint / face unlock, with the phone's own PIN, pattern or password
/// as the fallback so the user can never be locked out of the app.
class AppLock {
  static final _auth = LocalAuthentication();

  /// True when the phone has a screen lock or biometrics set up.
  static Future<bool> isAvailable() async {
    try {
      return await _auth.isDeviceSupported();
    } catch (_) {
      return false;
    }
  }

  static Future<bool> authenticate(String reason) async {
    try {
      return await _auth.authenticate(localizedReason: reason, persistAcrossBackgrounding: true);
    } catch (_) {
      return false; // cancelled, too many attempts, or not available
    }
  }
}
