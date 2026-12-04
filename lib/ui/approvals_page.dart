import 'package:material_ui/material_ui.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import 'common.dart';

enum _Filter { pending, approved, closed }

class ApprovalsPage extends StatefulWidget {
  const ApprovalsPage({super.key, required this.app});
  final AppController app;

  @override
  State<ApprovalsPage> createState() => _ApprovalsPageState();
}

class _ApprovalsPageState extends State<ApprovalsPage> {
  _Filter _filter = _Filter.pending;

  AppController get app => widget.app;

  @override
  Widget build(BuildContext context) {
    final items = app.requests.where((r) {
      return switch (_filter) {
        _Filter.pending => r.status == RequestStatus.pending,
        _Filter.approved => r.status == RequestStatus.approved,
        _Filter.closed => r.status == RequestStatus.denied || r.status == RequestStatus.revoked,
      };
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<_Filter>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: _Filter.pending, label: Text('Pending (${app.pendingCount})')),
                const ButtonSegment(value: _Filter.approved, label: Text('Approved')),
                const ButtonSegment(value: _Filter.closed, label: Text('Closed')),
              ],
              selected: {_filter},
              onSelectionChanged: (s) => setState(() => _filter = s.first),
            ),
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => app.checkNow(),
            child: items.isEmpty
                ? _empty()
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, i) => _RequestCard(app: app, request: items[i]),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _empty() => switch (_filter) {
        _Filter.pending => EmptyState(
            icon: Icons.inbox_outlined,
            title: 'No requests waiting',
            message: 'New forwarding requests appear here for your approval.\n\n'
                'Requesters send an email such as:\n'
                '"${app.settings.commandPrefix}, please forward emails from billing@vendor.com to me@company.com"',
          ),
        _Filter.approved => const EmptyState(
            icon: Icons.verified_outlined,
            title: 'No approved requests',
            message: 'Requests you approve are listed here. You can revoke them at any time.',
          ),
        _Filter.closed => const EmptyState(
            icon: Icons.block_outlined,
            title: 'Nothing here',
            message: 'Denied and revoked requests are listed here.',
          ),
      };
}

class _RequestCard extends StatelessWidget {
  const _RequestCard({required this.app, required this.request});
  final AppController app;
  final ForwardRequest request;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = request;
    final (label, tone) = switch (r.status) {
      RequestStatus.pending => ('Pending', ChipTone.warning),
      RequestStatus.approved => ('Approved', ChipTone.success),
      RequestStatus.denied => ('Denied', ChipTone.danger),
      RequestStatus.revoked => ('Revoked', ChipTone.danger),
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Request #${r.id}',
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
                const SizedBox(width: 8),
                StatusChip(label, tone: tone),
                IconButton(
                  tooltip: 'Delete request',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _delete(context),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text('Forward emails from', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            Text(r.sourceEmail, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(Icons.arrow_downward_rounded, size: 16, color: theme.colorScheme.primary),
                const SizedBox(width: 6),
                Text('to', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ],
            ),
            const SizedBox(height: 2),
            Text(r.requestorEmail, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            const Divider(),
            const SizedBox(height: 8),
            if (r.senderEmail.isNotEmpty && r.senderEmail != r.requestorEmail)
              InfoRow('Requested by', r.senderEmail, icon: Icons.person_outline),
            InfoRow('Received', formatDateTime(r.createdAt), icon: Icons.schedule),
            if (r.decidedAt != null) InfoRow('Decided', formatDateTime(r.decidedAt), icon: Icons.task_alt),
            if (r.excerpt.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
                  onPressed: () => _showMessage(context),
                  icon: const Icon(Icons.mail_outline, size: 18),
                  label: const Text('View original message'),
                ),
              ),
            const SizedBox(height: 8),
            _actions(context),
          ],
        ),
      ),
    );
  }

  Widget _actions(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    switch (request.status) {
      case RequestStatus.pending:
        return Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: scheme.error),
                onPressed: () => _deny(context),
                icon: const Icon(Icons.close),
                label: const Text('Deny'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton.icon(
                onPressed: () => _approve(context),
                icon: const Icon(Icons.check),
                label: const Text('Approve'),
              ),
            ),
          ],
        );
      case RequestStatus.approved:
        return SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: scheme.error),
            onPressed: () => _revoke(context),
            icon: const Icon(Icons.undo),
            label: const Text('Revoke approval'),
          ),
        );
      case RequestStatus.denied:
      case RequestStatus.revoked:
        return SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () => _approve(context),
            icon: const Icon(Icons.check),
            label: const Text('Approve after all'),
          ),
        );
    }
  }

  void _showMessage(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.92,
        builder: (ctx, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          children: [
            Text(request.subject.isEmpty ? '(no subject)' : request.subject, style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text('From ${request.senderEmail}', style: Theme.of(ctx).textTheme.bodySmall),
            const Divider(height: 24),
            SelectableText(request.excerpt),
          ],
        ),
      ),
    );
  }

  Future<void> _approve(BuildContext context) async {
    var sendConfirmation = app.settings.sendConfirmationByDefault;
    final go = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Approve this request?', style: Theme.of(ctx).textTheme.titleLarge),
                const SizedBox(height: 10),
                Text(
                  'Incoming emails from ${request.sourceEmail} will be forwarded automatically to '
                  '${request.requestorEmail}. A copy of every forwarded email is sent to your own address.',
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Send approval confirmation email'),
                  subtitle: const Text('Tells the requester that forwarding is now active'),
                  value: sendConfirmation,
                  onChanged: (v) => setState(() => sendConfirmation = v),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel'))),
                    const SizedBox(width: 12),
                    Expanded(child: FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Approve'))),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (go != true || !context.mounted) return;
    try {
      final sent = await app.approve(request.id, sendConfirmation: sendConfirmation);
      if (!context.mounted) return;
      if (sendConfirmation && !sent) {
        showMessage(context, 'Approved, but the confirmation email could not be sent. See Activity > Failed.', error: true);
      } else {
        showMessage(context, sent ? 'Approved. Confirmation email sent.' : 'Approved. Forwarding is active.');
      }
    } catch (e) {
      if (context.mounted) showMessage(context, '$e', error: true);
    }
  }

  Future<void> _deny(BuildContext context) async {
    final ok = await confirm(
      context,
      title: 'Deny this request?',
      message: 'No emails from ${request.sourceEmail} will be forwarded to ${request.requestorEmail}.',
      action: 'Deny',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    try {
      await app.deny(request.id);
      if (context.mounted) showMessage(context, 'Request denied.');
    } catch (e) {
      if (context.mounted) showMessage(context, '$e', error: true);
    }
  }

  Future<void> _delete(BuildContext context) async {
    final r = request;
    final ok = await confirm(
      context,
      title: 'Delete request #${r.id}?',
      message: switch (r.status) {
        RequestStatus.approved =>
          'Forwarding from ${r.sourceEmail} to ${r.requestorEmail} will stop and the request will be removed from the list. '
              'The requester is not notified.',
        RequestStatus.pending =>
          'The request will be removed without a decision. The requester is not notified and can send it again.',
        _ => 'The request will be removed from the list.',
      },
      action: 'Delete',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    try {
      await app.deleteRequest(r.id);
      if (context.mounted) showMessage(context, 'Request deleted.');
    } catch (e) {
      if (context.mounted) showMessage(context, '$e', error: true);
    }
  }

  Future<void> _revoke(BuildContext context) async {
    final ok = await confirm(
      context,
      title: 'Revoke this approval?',
      message: 'Forwarding from ${request.sourceEmail} to ${request.requestorEmail} will stop immediately.',
      action: 'Revoke',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    try {
      await app.revoke(request.id);
      if (context.mounted) showMessage(context, 'Approval revoked. Forwarding stopped.');
    } catch (e) {
      if (context.mounted) showMessage(context, '$e', error: true);
    }
  }
}
