import 'package:material_ui/material_ui.dart';

import '../core/app_controller.dart';
import '../core/background.dart';
import '../core/models.dart';
import 'account_page.dart';
import 'common.dart';
import 'replies_page.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.app});
  final AppController app;

  Future<void> _update(void Function(MailSettings s) change) async {
    final s = app.settings.copy();
    change(s);
    await app.saveSettings(s);
  }

  @override
  Widget build(BuildContext context) {
    final s = app.settings;
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      children: [
        const SectionTitle('Mail account'),
        Card(
          child: ListTile(
            leading: const Icon(Icons.account_circle_outlined),
            title: Text(s.mainAddress.isEmpty ? 'Not set up' : s.mainAddress),
            subtitle: Text(s.isConfigured
                ? '${s.protocol.name.toUpperCase()} ${s.incomingHost}  •  SMTP ${s.smtpHost}'
                : 'Tap to enter your mail server details'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => AccountPage(app: app))),
          ),
        ),
        const SectionTitle('Requests'),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.record_voice_over_outlined),
                title: const Text('Request phrase'),
                subtitle: Text('"${s.commandPrefix}"  -  emails must start the request with this'),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () => _editPhrase(context),
              ),
              const Divider(indent: 56),
              ListTile(
                leading: const Icon(Icons.help_outline),
                title: const Text('How to send a request'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _showHelp(context),
              ),
              const Divider(indent: 56),
              ListTile(
                leading: const Icon(Icons.mark_email_read_outlined),
                title: const Text('Replies to requesters'),
                subtitle: Text(_repliesSummary(s)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => RepliesPage(app: app))),
              ),
            ],
          ),
        ),
        const SectionTitle('Checking for mail'),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.timer_outlined),
                title: const Text('Check interval while the app is open'),
                subtitle: Text(_intervalLabel(s.pollSeconds)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _pickInterval(context),
              ),
              const Divider(indent: 56),
              SwitchListTile(
                secondary: const Icon(Icons.sync_outlined),
                title: const Text('Check in the background'),
                subtitle: const Text('Keep checking for mail when the app is closed'),
                value: s.backgroundChecks,
                onChanged: (v) => _update((x) => x.backgroundChecks = v),
              ),
              const Divider(indent: 56),
              ListTile(
                enabled: s.backgroundChecks,
                leading: const Icon(Icons.av_timer_outlined),
                title: const Text('Check interval while the app is closed'),
                subtitle: Text('About ${_minutesLabel(s.backgroundMinutes).toLowerCase()}. Android decides the exact time.'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _pickBackgroundInterval(context),
              ),
              const Divider(indent: 56),
              SwitchListTile(
                secondary: const Icon(Icons.notifications_outlined),
                title: const Text('Notify me about new requests'),
                value: s.notifyNewRequests,
                onChanged: (v) => _update((x) => x.notifyNewRequests = v),
              ),
              const Divider(indent: 56),
              SwitchListTile(
                secondary: const Icon(Icons.mark_email_unread_outlined),
                title: const Text('Notify me about new emails'),
                subtitle: const Text('Shows the sender and subject. Tap the notification to open the email.'),
                value: s.notifyNewMail,
                onChanged: (v) async {
                  if (v) await Notifier.requestPermission().catchError((_) {});
                  await _update((x) => x.notifyNewMail = v);
                },
              ),
            ],
          ),
        ),
        const SectionTitle('Security'),
        Card(
          child: SwitchListTile(
            secondary: const Icon(Icons.fingerprint),
            title: const Text('App lock'),
            subtitle: const Text('Ask for fingerprint, face or the screen lock when the app is opened'),
            value: s.biometricLock,
            onChanged: (v) async {
              final error = await app.setBiometricLock(v);
              if (!context.mounted) return;
              showMessage(context, error ?? (v ? 'App lock is on.' : 'App lock is off.'), error: error != null);
            },
          ),
        ),
        const SectionTitle('Appearance'),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'system', label: Text('System'), icon: Icon(Icons.brightness_auto_outlined)),
            ButtonSegment(value: 'light', label: Text('Light'), icon: Icon(Icons.light_mode_outlined)),
            ButtonSegment(value: 'dark', label: Text('Dark'), icon: Icon(Icons.dark_mode_outlined)),
          ],
          selected: {s.themeMode},
          onSelectionChanged: (v) => _update((x) => x.themeMode = v.first),
        ),
        const SizedBox(height: 28),
        Text(
          'AKS Mail 1.2\nEvery automated reply and forwarded email is copied to your own address.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }

  static String _repliesSummary(MailSettings s) {
    final on = [
      if (s.sendPendingReply) 'received',
      if (s.sendConfirmationByDefault) 'approved',
      if (s.sendDeniedReply) 'denied',
    ];
    return on.isEmpty ? 'No replies are sent' : 'Sent when a request is ${on.join(', ')}. Tap to change or edit the wording.';
  }

  static String _intervalLabel(int seconds) => seconds < 60 ? 'Every $seconds seconds' : 'Every ${seconds ~/ 60} minute${seconds == 60 ? '' : 's'}';

  static String _minutesLabel(int minutes) =>
      minutes == 1 ? 'Every minute' : 'Every $minutes minutes';

  Future<void> _pickBackgroundInterval(BuildContext context) async {
    final picked = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Check interval while closed'),
        children: [
          for (final minutes in const [1, 2, 5, 10, 15])
            ListTile(
              title: Text(_minutesLabel(minutes)),
              trailing: minutes == app.settings.backgroundMinutes ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(ctx, minutes),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
            child: Text(
              'Android may delay checks to save battery, most of all when the phone is idle. '
              'For regular checks, allow background activity for this app in the battery settings of the phone.',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
    if (picked != null) await _update((x) => x.backgroundMinutes = picked);
  }

  Future<void> _pickInterval(BuildContext context) async {
    final picked = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Check interval'),
        children: [
          for (final seconds in const [30, 60, 120, 300, 900])
            ListTile(
              title: Text(_intervalLabel(seconds)),
              trailing: seconds == app.settings.pollSeconds ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(ctx, seconds),
            ),
        ],
      ),
    );
    if (picked != null) await _update((x) => x.pollSeconds = picked);
  }

  Future<void> _editPhrase(BuildContext context) async {
    final controller = TextEditingController(text: app.settings.commandPrefix);
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Request phrase'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Phrase',
            helperText: 'Requests are recognised only when they begin with this phrase',
            helperMaxLines: 2,
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (value != null && value.isNotEmpty) {
      await _update((x) => x.commandPrefix = value);
      if (context.mounted) showMessage(context, 'Request phrase updated.');
    }
  }

  void _showHelp(BuildContext context) {
    final p = app.settings.commandPrefix;
    final theme = Theme.of(context);
    Widget example(String text, String note) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(10)),
                child: SelectableText(text, style: const TextStyle(fontFamily: 'monospace', fontSize: 13)),
              ),
              const SizedBox(height: 4),
              Text(note, style: theme.textTheme.bodySmall),
            ],
          ),
        );
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('How to send a request', style: theme.textTheme.titleLarge),
              const SizedBox(height: 8),
              Text('The requester sends an email to ${app.settings.mainAddress.isEmpty ? 'your address' : app.settings.mainAddress} containing one of these lines:'),
              const SizedBox(height: 14),
              example('$p, please forward emails from billing@vendor.com to colleague@company.com', 'Forward one sender to a named person.'),
              example('$p, please forward emails from billing@vendor.com', 'No "to" address: forwards to the person who sent the request.'),
              example('$p, please forward emails from @vendor.com to colleague@company.com', 'Forward everyone at a domain.'),
              const Text('The requester receives a "Pending Admin Approval" reply, and the request appears on the Approvals tab.'),
            ],
          ),
        ),
      ),
    );
  }
}
