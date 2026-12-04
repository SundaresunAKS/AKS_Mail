import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/app_controller.dart';
import '../core/background.dart';
import '../core/models.dart';
import 'common.dart';

/// Mail account form (first-time setup and later edits).
class AccountPage extends StatefulWidget {
  const AccountPage({super.key, required this.app});
  final AppController app;

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  final _form = GlobalKey<FormState>();
  late MailSettings _s;
  late final TextEditingController _address, _password, _inHost, _inPort, _user, _folder, _outHost, _outPort, _outUser, _outPassword;
  bool _showPassword = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _s = widget.app.settings.copy();
    _address = TextEditingController(text: _s.mainAddress);
    _password = TextEditingController(text: _s.password);
    _inHost = TextEditingController(text: _s.incomingHost);
    _inPort = TextEditingController(text: '${_s.incomingPort}');
    _user = TextEditingController(text: _s.username);
    _folder = TextEditingController(text: _s.imapFolder);
    _outHost = TextEditingController(text: _s.smtpHost);
    _outPort = TextEditingController(text: '${_s.smtpPort}');
    _outUser = TextEditingController(text: _s.smtpUsername);
    _outPassword = TextEditingController(text: _s.smtpPassword);
  }

  @override
  void dispose() {
    for (final c in [_address, _password, _inHost, _inPort, _user, _folder, _outHost, _outPort, _outUser, _outPassword]) {
      c.dispose();
    }
    super.dispose();
  }

  MailSettings _collect() => _s
    ..mainAddress = _address.text.trim().toLowerCase()
    ..password = _password.text
    ..incomingHost = _inHost.text.trim()
    ..incomingPort = int.tryParse(_inPort.text.trim()) ?? _s.incomingPort
    ..username = _user.text.trim()
    ..imapFolder = _folder.text.trim().isEmpty ? 'INBOX' : _folder.text.trim()
    ..smtpHost = _outHost.text.trim()
    ..smtpPort = int.tryParse(_outPort.text.trim()) ?? _s.smtpPort
    ..smtpUsername = _outUser.text.trim()
    ..smtpPassword = _outPassword.text;

  void _setProtocol(IncomingProtocol p) => setState(() {
        _s.protocol = p;
        _inPort.text = p == IncomingProtocol.imap ? (_s.incomingSsl ? '993' : '143') : (_s.incomingSsl ? '995' : '110');
      });

  void _setSmtpSecurity(SmtpSecurity v) => setState(() {
        _s.smtpSecurity = v;
        _outPort.text = switch (v) { SmtpSecurity.ssl => '465', SmtpSecurity.starttls => '587', SmtpSecurity.none => '25' };
      });

  String? _required(String? v) => (v == null || v.trim().isEmpty) ? 'Required' : null;
  String? _port(String? v) {
    final n = int.tryParse((v ?? '').trim());
    return (n == null || n < 1 || n > 65535) ? 'Invalid port' : null;
  }

  Future<void> _test() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    final result = await widget.app.engine.testConnection(_collect().copy());
    if (!mounted) return;
    setState(() => _busy = false);
    Widget line(String title, String text, bool ok) => ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(ok ? Icons.check_circle : Icons.error, color: ok ? const Color(0xFF1F8A4C) : Theme.of(context).colorScheme.error),
          title: Text(title),
          subtitle: Text(text),
        );
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Connection test'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            line('Incoming mail (${_s.protocol.name.toUpperCase()})', result.incoming, result.incomingOk),
            line('Outgoing mail (SMTP)', result.outgoing, result.outgoingOk),
            if (!result.incomingOk || !result.outgoingOk)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'Please correct the settings before trying again. Repeated failed sign-ins can make the mail server block this device.',
                  style: TextStyle(fontSize: 12),
                ),
              ),
          ],
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
      ),
    );
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final first = !widget.app.settings.isConfigured;
    setState(() => _busy = true);
    await widget.app.saveSettings(_collect().copy());
    if (first) {
      try {
        await Notifier.requestPermission();
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() => _busy = false);
    showMessage(context, 'Mail account saved.');
    if (Navigator.canPop(context)) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final digits = [FilteringTextInputFormatter.digitsOnly];
    return Scaffold(
      appBar: AppBar(title: const Text('Mail account')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          children: [
            const SectionTitle('Account'),
            TextFormField(
              controller: _address,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Email address',
                helperText: 'Used to read, send and receive a copy of every automated email',
                prefixIcon: Icon(Icons.alternate_email),
              ),
              validator: (v) => isValidEmail(v ?? '') ? null : 'Enter a valid email address',
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _password,
              obscureText: !_showPassword,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'Password or app password',
                prefixIcon: const Icon(Icons.lock_outline),
                suffixIcon: IconButton(
                  icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility),
                  onPressed: () => setState(() => _showPassword = !_showPassword),
                ),
              ),
              validator: _required,
            ),
            const SectionTitle('Incoming mail'),
            SegmentedButton<IncomingProtocol>(
              segments: const [
                ButtonSegment(value: IncomingProtocol.imap, label: Text('IMAP')),
                ButtonSegment(value: IncomingProtocol.pop3, label: Text('POP3')),
              ],
              selected: {_s.protocol},
              onSelectionChanged: (s) => _setProtocol(s.first),
            ),
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 3,
                  child: TextFormField(
                    controller: _inHost,
                    autocorrect: false,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(labelText: 'Server', hintText: 'mail.example.com'),
                    validator: _required,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: TextFormField(
                    controller: _inPort,
                    keyboardType: TextInputType.number,
                    inputFormatters: digits,
                    decoration: const InputDecoration(labelText: 'Port'),
                    validator: _port,
                  ),
                ),
              ],
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Encrypted connection (SSL/TLS)'),
              value: _s.incomingSsl,
              onChanged: (v) {
                _s.incomingSsl = v;
                _setProtocol(_s.protocol);
              },
            ),
            const SectionTitle('Outgoing mail (SMTP)'),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 3,
                  child: TextFormField(
                    controller: _outHost,
                    autocorrect: false,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(labelText: 'Server', hintText: 'mail.example.com'),
                    validator: _required,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: TextFormField(
                    controller: _outPort,
                    keyboardType: TextInputType.number,
                    inputFormatters: digits,
                    decoration: const InputDecoration(labelText: 'Port'),
                    validator: _port,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            SegmentedButton<SmtpSecurity>(
              segments: const [
                ButtonSegment(value: SmtpSecurity.ssl, label: Text('SSL')),
                ButtonSegment(value: SmtpSecurity.starttls, label: Text('STARTTLS')),
                ButtonSegment(value: SmtpSecurity.none, label: Text('None')),
              ],
              selected: {_s.smtpSecurity},
              onSelectionChanged: (s) => _setSmtpSecurity(s.first),
            ),
            const SizedBox(height: 8),
            Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: 8),
                title: const Text('Advanced'),
                subtitle: const Text('Only needed if your provider uses different sign-in names'),
                children: [
                  TextFormField(
                    controller: _user,
                    autocorrect: false,
                    decoration: const InputDecoration(labelText: 'Incoming user name', helperText: 'Leave empty to use the email address'),
                  ),
                  if (_s.protocol == IncomingProtocol.imap) ...[
                    const SizedBox(height: 14),
                    TextFormField(controller: _folder, autocorrect: false, decoration: const InputDecoration(labelText: 'IMAP folder')),
                  ],
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: _outUser,
                    autocorrect: false,
                    decoration: const InputDecoration(labelText: 'SMTP user name', helperText: 'Leave empty to use the incoming user name'),
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: _outPassword,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(labelText: 'SMTP password', helperText: 'Leave empty to use the same password'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            if (_busy) const Padding(padding: EdgeInsets.only(bottom: 12), child: LinearProgressIndicator()),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _test,
                    icon: const Icon(Icons.wifi_tethering),
                    label: const Text('Test connection'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _busy ? null : _save,
                    icon: const Icon(Icons.save_outlined),
                    label: const Text('Save'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'Your password is stored encrypted on this device only. Emails are never deleted from the server.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
