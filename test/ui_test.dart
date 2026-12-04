import 'package:flutter_test/flutter_test.dart';
import 'package:mail_workflow/core/app_controller.dart';
import 'package:mail_workflow/core/models.dart';
import 'package:mail_workflow/ui/account_page.dart';
import 'package:mail_workflow/ui/common.dart';
import 'package:mail_workflow/ui/home.dart';
import 'package:material_ui/material_ui.dart';

AppController sampleApp() {
  final now = DateTime.now().toUtc().toIso8601String();
  Map<String, Object?> req(int id, String status) => {
        'id': id,
        'requestor_email': 'a.very.long.colleague.name@subsidiary.company-example.com',
        'source_email': 'billing@vendor.com',
        'sender_email': 'asker@corp.com',
        'message_id': '<m$id>',
        'subject': 'Hi Sundar - Forwarding Request',
        'excerpt': 'Hi Sundar, please forward emails from billing@vendor.com',
        'status': status,
        'created_at': now,
        'decided_at': status == 'pending' ? null : now,
      };
  return AppController()
    ..ready = true
    ..settings = MailSettings(
      mainAddress: 'me@example.com',
      incomingHost: 'mail.example.com',
      smtpHost: 'mail.example.com',
      password: 'x',
    )
    ..requests = [
      ForwardRequest.fromRow(req(3, 'pending')),
      ForwardRequest.fromRow(req(2, 'approved')),
      ForwardRequest.fromRow(req(1, 'denied')),
    ]
    ..rules = [
      ForwardRule.fromRow({
        'id': 1,
        'source_email': '@vendor.com',
        'requestor_email': 'a.very.long.colleague.name@subsidiary.company-example.com',
        'request_id': 2,
        'active': 1,
        'created_at': now,
        'forward_count': 4,
        'last_forwarded_at': now,
      }),
    ]
    ..emails = [
      StoredEmail.fromRow({
        'id': 1,
        'message_id': '<e1>',
        'sender': 'billing@vendor.com',
        'sender_name': 'Billing Department of a Vendor With A Long Name',
        'recipients': '["me@example.com"]',
        'subject': 'Invoice 42 for the month of November with a rather long subject line',
        'date': now,
        'body_text': 'Please find the invoice attached.',
        'attachments': '["invoice.pdf"]',
        'received_at': now,
        'status': 'FORWARDED',
        'note': 'forwarded to 1',
      }),
    ]
    ..audit = [
      AuditEntry.fromRow({'id': 1, 'ts': now, 'event': 'Request approved', 'details': '#2: billing@vendor.com -> x@y.com'}),
      AuditEntry.fromRow({'id': 2, 'ts': now, 'event': 'Mail check failed', 'details': 'Cannot reach the mail server'}),
    ]
    ..failed = [
      FailedDispatch.fromRow({
        'id': 1,
        'created_at': now,
        'kind': 'Forward',
        'recipients': '["x@y.com","me@example.com"]',
        'subject': 'Fwd: Invoice',
        'raw': 'raw',
        'error': 'Cannot reach the mail server (connection refused)',
        'attempts': 2,
        'related_id': 1,
      }),
    ]
    ..lastCheck = DateTime.now()
    ..lastError = 'Cannot reach the mail server'
    ..paused = false;
}

Future<void> pumpApp(WidgetTester tester, Widget home, {Size size = const Size(360, 720), Brightness b = Brightness.light}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: buildTheme(b), home: home));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('every tab renders on a small phone without layout errors', (tester) async {
    final app = sampleApp();
    await pumpApp(tester, HomeShell(app: app), size: const Size(320, 640));
    expect(find.text('Could not check for mail'), findsOneWidget);
    // The app opens on the email list, headed by the mailbox address.
    expect(find.text('me@example.com'), findsOneWidget);
    expect(find.text('Billing Department of a Vendor With A Long Name'), findsOneWidget);
    expect(find.text('Forwarded'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'layout of Emails');
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Approvals')));
    await tester.pumpAndSettle();
    expect(find.text('Request #3'), findsOneWidget);
    expect(find.text('Approve'), findsOneWidget);
    expect(find.byTooltip('Delete request'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'layout of Approvals');

    await tester.tap(find.text('Approved'));
    await tester.pumpAndSettle();
    expect(find.text('Revoke approval'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'layout of Approved');
    await tester.tap(find.text('Closed'));
    await tester.pumpAndSettle();
    expect(find.text('Approve after all'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'layout of Closed');

    for (final (tab, marker) in [
      ('Rules', '@vendor.com'),
      ('Activity', 'Request approved'),
      ('Settings', 'Request phrase'),
    ]) {
      await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(tab)));
      await tester.pumpAndSettle();
      expect(find.text(marker), findsWidgets, reason: tab);
      expect(tester.takeException(), isNull, reason: 'layout of $tab');
    }
    await tester.ensureVisible(find.text('Replies to requesters'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replies to requesters'));
    await tester.pumpAndSettle();
    expect(find.text('When a request arrives'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('When you deny'), 200, scrollable: find.byType(Scrollable).first);
    expect(tester.takeException(), isNull, reason: 'layout of Replies');
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Check interval while the app is closed'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -60));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check interval while the app is closed'));
    await tester.pumpAndSettle();
    expect(find.text('Every minute'), findsOneWidget);
    expect(find.text('Every 10 minutes'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('approve sheet, failed tab and dark theme render', (tester) async {
    final app = sampleApp();
    await pumpApp(tester, HomeShell(app: app), b: Brightness.dark);
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Approvals')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Approve'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(find.text('Send approval confirmation email'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Activity')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Failed (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('email view shows sender, time, attachments and text', (tester) async {
    final app = sampleApp();
    await pumpApp(tester, HomeShell(app: app), size: const Size(320, 640));
    await tester.tap(find.text('Billing Department of a Vendor With A Long Name'));
    await tester.pumpAndSettle();
    expect(find.text('Invoice 42 for the month of November with a rather long subject line'), findsOneWidget);
    expect(find.text('1 attachment'), findsOneWidget);
    expect(find.text('invoice.pdf'), findsOneWidget);
    expect(find.text('Please find the invoice attached.'), findsOneWidget);
    await tester.tap(find.text('To: me@example.com'));
    await tester.pumpAndSettle();
    expect(find.text('billing@vendor.com'), findsOneWidget);
    // Stored by an older version: the name is known but the file is not on the phone.
    await tester.tap(find.text('invoice.pdf'));
    await tester.pumpAndSettle();
    expect(find.textContaining('not kept on the phone'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('welcome and account form render and validate', (tester) async {
    final app = AppController()..ready = true;
    await pumpApp(tester, WelcomePage(app: app), size: const Size(320, 640));
    expect(find.text('Set up mail account'), findsOneWidget);

    await pumpApp(tester, AccountPage(app: app), size: const Size(320, 640));
    await tester.tap(find.text('POP3'));
    await tester.pumpAndSettle();
    expect(find.text('995'), findsOneWidget);
    final list = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('Save'), 200, scrollable: list);
    await tester.ensureVisible(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Enter a valid email address'), -200, scrollable: list);
    expect(find.text('Enter a valid email address'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
