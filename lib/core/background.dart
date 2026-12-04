import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:workmanager/workmanager.dart';

import 'database.dart';
import 'models.dart';
import 'settings_store.dart';
import 'workflow_engine.dart';

const _taskName = 'mailCheck';
const _uniqueName = 'mailflow.periodicCheck';
const _chainTask = 'mailCheckChain';
const _chainName = 'mailflow.shortCheck';

/// Local notifications: one per new email (sender, subject, preview) and one
/// for forwarding requests that wait for approval.
///
/// A notification carries a payload that says what to open when it is tapped:
/// `mail:<message id>`, `inbox` or `requests`.
class Notifier {
  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _ready = false;

  static const requestsPayload = 'requests';
  static const inboxPayload = 'inbox';
  static String mailPayload(String messageId) => 'mail:$messageId';

  /// Called on the UI isolate when the user taps a notification.
  static void Function(String payload)? onOpen;

  static const _requestsId = 1;
  static const _summaryId = 2;
  static const _manyAtOnce = 5;

  static Future<void> init() async {
    if (_ready) return;
    await _plugin.initialize(
      settings: const InitializationSettings(android: AndroidInitializationSettings('ic_stat_mail')),
      onDidReceiveNotificationResponse: (response) {
        final payload = response.payload;
        if (payload != null && payload.isNotEmpty) onOpen?.call(payload);
      },
    );
    _ready = true;
  }

  /// The payload of the notification that started the app, if one did.
  static Future<String?> launchPayload() async {
    await init();
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details == null || !details.didNotificationLaunchApp) return null;
    return details.notificationResponse?.payload;
  }

  static Future<void> requestPermission() async {
    await init();
    await _plugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
  }

  static Future<void> showPending(int newCount, int totalPending) async {
    await init();
    await _plugin.show(
      id: _requestsId,
      title: newCount == 1 ? 'New forwarding request' : '$newCount new forwarding requests',
      body: totalPending == 1 ? '1 request is waiting for your approval' : '$totalPending requests are waiting for your approval',
      payload: requestsPayload,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'approvals',
          'Approval requests',
          channelDescription: 'New forwarding requests waiting for approval',
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
    );
  }

  static AndroidNotificationDetails _mailDetails({StyleInformation? style, DateTime? when}) => AndroidNotificationDetails(
        'mail',
        'New emails',
        channelDescription: 'Emails that arrive in your mailbox',
        importance: Importance.high,
        priority: Priority.high,
        category: AndroidNotificationCategory.email,
        styleInformation: style,
        when: when?.millisecondsSinceEpoch,
      );

  /// Sender as the title, subject and the first lines of the message below.
  /// A large batch (first sync, long time offline) becomes a single notification.
  static Future<void> showNewMail(List<StoredEmail> mails) async {
    if (mails.isEmpty) return;
    await init();
    String from(StoredEmail e) => e.senderName.isEmpty ? e.sender : e.senderName;
    if (mails.length > _manyAtOnce) {
      final senders = mails.map(from).toSet().take(4).join(', ');
      await _plugin.show(
        id: _summaryId,
        title: '${mails.length} new emails',
        body: senders,
        payload: inboxPayload,
        notificationDetails: NotificationDetails(android: _mailDetails()),
      );
      return;
    }
    for (final e in mails) {
      final subject = e.subject.isEmpty ? '(no subject)' : e.subject;
      final preview = e.bodyText.replaceAll(RegExp(r'\s+'), ' ').trim();
      final short = preview.length > 240 ? '${preview.substring(0, 240)}…' : preview;
      await _plugin.show(
        id: 1000 + e.id % 1000000,
        title: from(e),
        body: subject,
        payload: mailPayload(e.messageId),
        notificationDetails: NotificationDetails(
          android: _mailDetails(
            style: BigTextStyleInformation(short.isEmpty ? subject : '$subject\n$short', contentTitle: from(e)),
            when: e.date.toLocal(),
          ),
        ),
      );
    }
  }

  /// Shows what one mailbox check brought in, according to the settings.
  static Future<void> showResult(AppDatabase db, MailSettings settings, CycleResult result) async {
    if (result.newRequests > 0 && settings.notifyNewRequests) {
      await showPending(result.newRequests, await db.pendingCount());
    }
    if (result.newMailIds.isNotEmpty && settings.notifyNewMail) {
      final ids = result.newMailIds.toSet();
      await showNewMail((await db.emails()).where((e) => ids.contains(e.messageId)).toList().reversed.toList());
    }
  }

  /// Removes the "requests waiting" notification once the app is opened.
  static Future<void> clear() async {
    await init();
    await _plugin.cancel(id: _requestsId);
    await _plugin.cancel(id: _summaryId);
  }
}

/// Entry point of the periodic background mailbox check (WorkManager).
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    try {
      WidgetsFlutterBinding.ensureInitialized();
      final settings = await SettingsStore().load();
      if (!settings.isConfigured || !settings.backgroundChecks) return true;
      // Intervals under 15 minutes: each run schedules the next one. The 15-minute
      // periodic task restarts the chain if Android ever drops it.
      if (settings.backgroundMinutes < 15) {
        await BackgroundChecks.scheduleNext(
          settings.backgroundMinutes,
          task == _chainTask ? ExistingWorkPolicy.update : ExistingWorkPolicy.keep,
        );
      }
      final db = await AppDatabase.shared();
      final result = await WorkflowEngine(settings, db).pollOnce();
      await Notifier.showResult(db, settings, result);
    } catch (_) {
      // Never crash the worker; the next run retries.
    }
    return true;
  });
}

class BackgroundChecks {
  static Future<void> init() => Workmanager().initialize(callbackDispatcher);

  /// Android runs periodic work every 15 minutes at the most often. Shorter
  /// intervals use a chain of one-off tasks, each scheduling the next.
  static Future<void> apply({required bool enabled, int minutes = 15}) async {
    if (!enabled) {
      await Workmanager().cancelByUniqueName(_uniqueName);
      await Workmanager().cancelByUniqueName(_chainName);
      return;
    }
    if (minutes < 15) {
      await scheduleNext(minutes, ExistingWorkPolicy.replace);
    } else {
      await Workmanager().cancelByUniqueName(_chainName);
    }
    await Workmanager().registerPeriodicTask(
      _uniqueName,
      _taskName,
      frequency: const Duration(minutes: 15),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
    );
  }

  static Future<void> scheduleNext(int minutes, ExistingWorkPolicy policy) => Workmanager().registerOneOffTask(
        _chainName,
        _chainTask,
        initialDelay: Duration(minutes: minutes.clamp(1, 14)),
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: policy,
      );
}
