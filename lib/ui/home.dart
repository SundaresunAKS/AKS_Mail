import 'package:material_ui/material_ui.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import 'account_page.dart';
import 'approvals_page.dart';
import 'common.dart';
import 'email_view.dart';
import 'pages.dart';
import 'settings_page.dart';

/// First-run screen shown until a mail account is configured.
class WelcomePage extends StatelessWidget {
  const WelcomePage({super.key, required this.app});
  final AppController app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget step(IconData icon, String title, String text) => Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: theme.colorScheme.secondaryContainer,
                child: Icon(icon, size: 20, color: theme.colorScheme.onSecondaryContainer),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleSmall),
                    const SizedBox(height: 2),
                    Text(text, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                  ],
                ),
              ),
            ],
          ),
        );
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
          children: [
            Icon(Icons.forward_to_inbox_rounded, size: 56, color: theme.colorScheme.primary),
            const SizedBox(height: 16),
            Text('AKS Mail', style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(
              'Review email forwarding requests and let approved mail forward itself.',
              style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 32),
            step(Icons.mark_email_unread_outlined, 'Requests arrive by email',
                'Someone asks to receive emails from a particular sender. They get an automatic "pending" reply.'),
            step(Icons.fact_check_outlined, 'You approve or deny',
                'Each request waits for your decision. You can revoke an approval at any time.'),
            step(Icons.alt_route, 'Approved mail is forwarded',
                'Matching emails are forwarded automatically, and you receive a copy of every one.'),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
          child: FilledButton.icon(
            onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => AccountPage(app: app))),
            icon: const Icon(Icons.arrow_forward),
            label: const Text('Set up mail account'),
          ),
        ),
      ),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.app});
  final AppController app;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;
  static const _titles = ['Emails', 'Approvals', 'Forwarding rules', 'Activity', 'Settings'];

  AppController get app => widget.app;

  @override
  void initState() {
    super.initState();
    app.openRequest.addListener(_openFromNotification);
    WidgetsBinding.instance.addPostFrameCallback((_) => _openFromNotification());
  }

  @override
  void dispose() {
    app.openRequest.removeListener(_openFromNotification);
    super.dispose();
  }

  /// A tapped notification opens the email it was about, or the right tab.
  Future<void> _openFromNotification() async {
    final payload = app.openRequest.value;
    if (payload == null || !mounted) return;
    app.openRequest.value = null;
    Navigator.of(context).popUntil((route) => route.isFirst);
    if (payload == 'requests') {
      setState(() => _tab = 1);
      return;
    }
    setState(() => _tab = 0);
    if (!payload.startsWith('mail:')) return;
    final id = payload.substring(5);
    StoredEmail? find() => app.emails.where((e) => e.messageId == id).firstOrNull;
    var email = find();
    if (email == null) {
      await app.reload(); // stored by the background check a moment ago
      email = find();
    }
    if (email == null || !mounted) return;
    app.markRead(email);
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => EmailDetailPage(email: email!, app: app)));
  }

  Future<void> _check() async {
    final r = await app.checkNow();
    if (!mounted || r.skipped) return;
    if (!r.ok) {
      showMessage(context, r.error, error: true);
    } else if (r.newRequests > 0) {
      showMessage(context, '${r.newRequests} new request${r.newRequests == 1 ? '' : 's'} to review.');
    } else if (r.forwarded > 0) {
      showMessage(context, '${r.forwarded} email${r.forwarded == 1 ? '' : 's'} forwarded.');
    } else {
      showMessage(context, r.stored > 0 ? '${r.stored} new email${r.stored == 1 ? '' : 's'}.' : 'No new mail.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pages = [
      InboxPage(app: app),
      ApprovalsPage(app: app),
      RulesPage(app: app),
      ActivityPage(app: app),
      SettingsPage(app: app),
    ];
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The email list is headed by the mailbox it shows.
            // A long address shrinks to fit instead of being cut off.
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                _tab == 0 && app.settings.mainAddress.isNotEmpty ? app.settings.mainAddress : _titles[_tab],
                maxLines: 1,
              ),
            ),
            Text(
              app.checking ? 'Checking for mail…' : 'Last checked ${relativeTime(app.lastCheck)}',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
        actions: [
          if (app.checking)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
            )
          else
            IconButton(tooltip: 'Check for mail now', icon: const Icon(Icons.refresh), onPressed: _check),
        ],
      ),
      body: Column(
        children: [
          if (app.lastError.isNotEmpty) _ErrorBanner(app: app),
          Expanded(child: pages[_tab]),
        ],
      ),
      floatingActionButton: _tab == 2 && app.rules.isNotEmpty
          ? FloatingActionButton.extended(
              onPressed: () => showAddRuleDialog(context, app),
              icon: const Icon(Icons.add),
              label: const Text('Add rule'),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          NavigationDestination(
            icon: Badge(
              isLabelVisible: app.unreadCount > 0,
              label: Text('${app.unreadCount}'),
              child: const Icon(Icons.inbox_outlined),
            ),
            selectedIcon: const Icon(Icons.inbox),
            label: 'Emails',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: app.pendingCount > 0,
              label: Text('${app.pendingCount}'),
              child: const Icon(Icons.fact_check_outlined),
            ),
            selectedIcon: const Icon(Icons.fact_check),
            label: 'Approvals',
          ),
          const NavigationDestination(icon: Icon(Icons.alt_route), label: 'Rules'),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: app.failed.isNotEmpty,
              label: Text('${app.failed.length}'),
              child: const Icon(Icons.history),
            ),
            label: 'Activity',
          ),
          const NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: 'Settings'),
        ],
      ),
    );
  }
}

/// Shown while the last mailbox check failed.
class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.app});
  final AppController app;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: BoxDecoration(color: scheme.errorContainer, borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          Icon(app.paused ? Icons.pause_circle_outline : Icons.cloud_off_outlined, color: scheme.onErrorContainer),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  app.paused ? 'Mail checks are paused' : 'Could not check for mail',
                  style: TextStyle(fontWeight: FontWeight.w600, color: scheme.onErrorContainer),
                ),
                Text(
                  app.paused ? 'The server rejected the sign-in. Correct the mail account to resume.' : app.lastError,
                  style: TextStyle(fontSize: 12.5, color: scheme.onErrorContainer),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => AccountPage(app: app))),
            child: const Text('Fix'),
          ),
        ],
      ),
    );
  }
}
