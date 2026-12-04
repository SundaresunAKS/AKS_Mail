import 'package:material_ui/material_ui.dart';

import 'core/app_controller.dart';
import 'ui/common.dart';
import 'ui/home.dart';
import 'ui/lock_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final app = AppController();
  app.init();
  runApp(MailWorkflowApp(app: app));
}

class MailWorkflowApp extends StatelessWidget {
  const MailWorkflowApp({super.key, required this.app});
  final AppController app;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) => MaterialApp(
        title: 'AKS Mail',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        themeMode: switch (app.settings.themeMode) {
          'light' => ThemeMode.light,
          'dark' => ThemeMode.dark,
          _ => ThemeMode.system,
        },
        // The lock covers every screen, including an email that is open.
        builder: (context, child) => Stack(
          children: [
            ?child,
            if (app.locked) Positioned.fill(child: LockScreen(app: app)),
          ],
        ),
        home: !app.ready
            ? const Scaffold(body: Center(child: CircularProgressIndicator()))
            : app.settings.isConfigured
                ? HomeShell(app: app)
                : WelcomePage(app: app),
      ),
    );
  }
}
