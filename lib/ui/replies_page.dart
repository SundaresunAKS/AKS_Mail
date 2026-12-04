import 'package:material_ui/material_ui.dart';

import '../core/app_controller.dart';
import '../core/templates.dart';
import 'common.dart';

/// Which automatic replies a requester receives, and what they say.
class RepliesPage extends StatefulWidget {
  const RepliesPage({super.key, required this.app});
  final AppController app;

  @override
  State<RepliesPage> createState() => _RepliesPageState();
}

class _RepliesPageState extends State<RepliesPage> {
  late bool _pending, _approved, _denied;
  late final TextEditingController _pendingText, _approvedText, _deniedText;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final s = widget.app.settings;
    _pending = s.sendPendingReply;
    _approved = s.sendConfirmationByDefault;
    _denied = s.sendDeniedReply;
    _pendingText = TextEditingController(text: s.pendingMessage);
    _approvedText = TextEditingController(text: s.approvedMessage);
    _deniedText = TextEditingController(text: s.deniedMessage);
  }

  @override
  void dispose() {
    _pendingText.dispose();
    _approvedText.dispose();
    _deniedText.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final s = widget.app.settings.copy()
      ..sendPendingReply = _pending
      ..sendConfirmationByDefault = _approved
      ..sendDeniedReply = _denied
      ..pendingMessage = _pendingText.text.trim()
      ..approvedMessage = _approvedText.text.trim()
      ..deniedMessage = _deniedText.text.trim();
    await widget.app.saveSettings(s);
    if (!mounted) return;
    showMessage(context, 'Reply settings saved.');
    Navigator.pop(context);
  }

  Widget _section({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
    required TextEditingController controller,
    required String defaultText,
  }) {
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(
          children: [
            SwitchListTile(
              secondary: Icon(icon),
              title: Text(title),
              subtitle: Text(subtitle),
              value: value,
              onChanged: onChanged,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: TextField(
                controller: controller,
                enabled: value,
                minLines: 2,
                maxLines: 6,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: 'Message',
                  alignLabelWithHint: true,
                  hintText: defaultText,
                  hintMaxLines: 4,
                  helperText: 'Leave empty to use the standard message',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Replies to requesters')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              'Choose which replies are sent and write your own wording. The request details '
              '(reference, source and forwarding address) are added below your message automatically.',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          _section(
            icon: Icons.hourglass_top_outlined,
            title: 'When a request arrives',
            subtitle: 'Tells the requester it is waiting for your approval',
            value: _pending,
            onChanged: (v) => setState(() => _pending = v),
            controller: _pendingText,
            defaultText: defaultPendingMessage,
          ),
          _section(
            icon: Icons.check_circle_outline,
            title: 'When you approve',
            subtitle: 'Default choice; you can still change it for each approval',
            value: _approved,
            onChanged: (v) => setState(() => _approved = v),
            controller: _approvedText,
            defaultText: defaultApprovedMessage,
          ),
          _section(
            icon: Icons.block_outlined,
            title: 'When you deny',
            subtitle: 'Tells the requester the request was not approved',
            value: _denied,
            onChanged: (v) => setState(() => _denied = v),
            controller: _deniedText,
            defaultText: defaultDeniedMessage,
          ),
          const SizedBox(height: 4),
          FilledButton.icon(
            onPressed: _saving ? null : _save,
            icon: const Icon(Icons.save_outlined),
            label: const Text('Save'),
          ),
        ],
      ),
    );
  }
}
