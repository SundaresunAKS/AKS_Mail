import 'dart:async';

import 'package:flutter/widgets.dart';

import 'app_lock.dart';
import 'background.dart';
import 'database.dart';
import 'models.dart';
import 'settings_store.dart';
import 'workflow_engine.dart';

/// Holds the app state for the UI and drives foreground mailbox checks.
class AppController extends ChangeNotifier with WidgetsBindingObserver {
  final _store = SettingsStore();
  late AppDatabase db;
  late WorkflowEngine engine;

  bool ready = false;
  MailSettings settings = MailSettings();
  List<ForwardRequest> requests = [];
  List<ForwardRule> rules = [];
  List<StoredEmail> emails = [];
  List<AuditEntry> audit = [];
  List<FailedDispatch> failed = [];
  DateTime? lastCheck;
  String lastError = '';
  bool paused = false;
  bool checking = false;
  Timer? _timer;

  /// True while the biometric lock screen must cover the app.
  bool locked = false;
  bool _authenticating = false;
  DateTime? _leftAt;

  /// What a tapped notification asked to open (see [Notifier]); the home
  /// screen acts on it and sets it back to null.
  final openRequest = ValueNotifier<String?>(null);

  int get pendingCount => requests.where((r) => r.status == RequestStatus.pending).length;
  int get unreadCount => emails.where((e) => !e.isRead).length;
  int get activeRuleCount => rules.where((r) => r.active).length;

  Future<void> init() async {
    settings = await _store.load();
    db = await AppDatabase.shared();
    engine = WorkflowEngine(settings, db);
    locked = settings.biometricLock;
    WidgetsBinding.instance.addObserver(this);
    await reload();
    ready = true;
    notifyListeners();
    try {
      Notifier.onOpen = (payload) => openRequest.value = payload;
      openRequest.value = await Notifier.launchPayload();
    } catch (_) {}
    try {
      await BackgroundChecks.init();
      await BackgroundChecks.apply(enabled: settings.isConfigured && settings.backgroundChecks, minutes: settings.backgroundMinutes);
    } catch (_) {
      // Background scheduling is best-effort; foreground checks still work.
    }
    _restartTimer();
    if (settings.isConfigured) unawaited(checkNow());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!ready) return;
    if (state == AppLifecycleState.resumed) {
      // Lock again after the app was away for a while. The unlock prompt itself
      // also takes the app out of the foreground, hence the check.
      final away = _leftAt == null ? Duration.zero : DateTime.now().difference(_leftAt!);
      _leftAt = null;
      if (settings.biometricLock && !_authenticating && away > const Duration(seconds: 20)) {
        locked = true;
        notifyListeners();
      }
      // The background worker may have changed things while we were away.
      Notifier.clear().catchError((_) {});
      reload().then((_) => checkNow());
      _restartTimer();
    } else if (state == AppLifecycleState.paused) {
      if (!_authenticating) _leftAt ??= DateTime.now();
      _timer?.cancel();
    }
  }

  void _restartTimer() {
    _timer?.cancel();
    if (!settings.isConfigured) return;
    _timer = Timer.periodic(Duration(seconds: settings.pollSeconds.clamp(30, 3600)), (_) => checkNow());
  }

  /// Re-reads everything shown in the UI from the database.
  Future<void> reload() async {
    requests = await db.requests();
    rules = await db.rules();
    emails = await db.emails();
    audit = await db.auditLog();
    failed = await db.failed();
    lastCheck = DateTime.tryParse(await db.getState(WorkflowEngine.lastCheckKey) ?? '');
    lastError = await db.getState(WorkflowEngine.lastErrorKey) ?? '';
    paused = await engine.isPaused();
    notifyListeners();
  }

  Future<CycleResult> checkNow() async {
    if (checking || !settings.isConfigured) return CycleResult()..skipped = true;
    checking = true;
    notifyListeners();
    try {
      final result = await engine.pollOnce();
      try {
        await Notifier.showResult(db, settings, result);
      } catch (_) {}
      return result;
    } finally {
      checking = false;
      await reload();
    }
  }

  /// Shows the fingerprint / face / screen-lock prompt. Returns true when the
  /// user got through.
  Future<bool> unlock() async {
    if (_authenticating) return false;
    _authenticating = true;
    try {
      final ok = await AppLock.authenticate('Unlock AKS Mail');
      if (ok) {
        locked = false;
        _leftAt = null;
        notifyListeners();
      }
      return ok;
    } finally {
      _authenticating = false;
    }
  }

  /// Turns the lock on or off; either way the user has to pass the prompt
  /// first. Returns an error text, or null when it worked.
  Future<String?> setBiometricLock(bool enabled) async {
    if (!await AppLock.isAvailable()) {
      return 'Set up a fingerprint, face unlock or screen lock in the phone settings first.';
    }
    _authenticating = true;
    try {
      if (!await AppLock.authenticate(enabled ? 'Confirm to turn on the app lock' : 'Confirm to turn off the app lock')) {
        return 'Not confirmed. The app lock was not changed.';
      }
    } finally {
      _authenticating = false;
      _leftAt = null;
    }
    await saveSettings(settings.copy()..biometricLock = enabled);
    return null;
  }

  /// Opening an email marks it read (on this phone only).
  Future<void> markRead(StoredEmail email) async {
    if (email.isRead) return;
    await db.markEmailRead(email.id);
    await reload();
  }

  Future<String?> processAsRequest(StoredEmail email) => _run(() => engine.processAsRequest(email));

  Future<T> _run<T>(Future<T> Function() action) async {
    try {
      return await action();
    } finally {
      await reload();
    }
  }

  Future<bool> approve(int id, {required bool sendConfirmation}) =>
      _run(() => engine.approve(id, sendConfirmation: sendConfirmation));
  Future<void> deny(int id) => _run(() => engine.deny(id));
  Future<void> revoke(int id) => _run(() => engine.revoke(id));
  Future<void> deleteRequest(int id) => _run(() => engine.deleteRequest(id));
  Future<void> addRule(String source, String requestor) => _run(() => engine.addRule(source, requestor));
  Future<void> setRuleActive(int id, bool active) => _run(() => engine.setRuleActive(id, active));
  Future<void> deleteRule(int id) => _run(() => engine.deleteRule(id));
  Future<bool> retryFailed(int id) => _run(() => engine.retryFailed(id));
  Future<void> discardFailed(int id) => _run(() => engine.discardFailed(id));

  Future<void> saveSettings(MailSettings updated) async {
    final wasConfigured = settings.isConfigured;
    await _store.save(updated);
    settings = updated;
    engine.settings = updated;
    await db.audit('Settings updated');
    try {
      await BackgroundChecks.apply(enabled: updated.isConfigured && updated.backgroundChecks, minutes: updated.backgroundMinutes);
    } catch (_) {}
    _restartTimer();
    await reload();
    if (updated.isConfigured && (!wasConfigured || paused == false)) unawaited(checkNow());
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
