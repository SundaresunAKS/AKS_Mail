import 'package:flutter_test/flutter_test.dart';
import 'package:mail_workflow/core/app_controller.dart';
import 'package:mail_workflow/core/database.dart';
import 'package:mail_workflow/core/models.dart';
import 'package:mail_workflow/core/workflow_engine.dart';
import 'package:mail_workflow/ui/common.dart';
import 'package:mail_workflow/ui/home.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Lets real database work started by a tap finish, then redraws.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

void main() {
  testWidgets('a rule for a bare domain can be added from the Rules tab', (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final app = AppController();
    await tester.runAsync(() async {
      sqfliteFfiInit();
      app.db = await AppDatabase.open(factory: databaseFactoryFfi, path: inMemoryDatabasePath);
      app.settings = MailSettings(
        mainAddress: 'me@example.com',
        incomingHost: 'mail.example.com',
        smtpHost: 'mail.example.com',
        password: 'x',
      );
      app.engine = WorkflowEngine(app.settings, app.db);
      app.ready = true;
      await app.reload();
    });

    await tester.pumpWidget(ListenableBuilder(
      listenable: app,
      builder: (context, _) => MaterialApp(theme: buildTheme(Brightness.light), home: HomeShell(app: app)),
    ));
    await tester.pump();
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Rules')));
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('Add rule'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextField).at(0), 'mail.sundar.com');
    await tester.enterText(find.byType(TextField).at(1), 'sundaresun.aks@gmail.com');
    await tester.tap(find.widgetWithText(FilledButton, 'Add rule').last);
    await settle(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('Add forwarding rule'), findsNothing, reason: 'the dialog closes after adding');
    expect(app.rules.single.sourceEmail, '@mail.sundar.com');
    expect(app.rules.single.requestorEmail, 'sundaresun.aks@gmail.com');
    expect(find.text('@mail.sundar.com'), findsOneWidget);

    await tester.runAsync(() => app.db.close());
  });
}
