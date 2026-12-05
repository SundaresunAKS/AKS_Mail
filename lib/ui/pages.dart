import 'package:material_ui/material_ui.dart';

import '../core/app_controller.dart';
import '../core/models.dart';
import 'common.dart';
import 'email_view.dart';

// ------------------------------------------------------------------- Rules
class RulesPage extends StatelessWidget {
  const RulesPage({super.key, required this.app});
  final AppController app;

  @override
  Widget build(BuildContext context) {
    if (app.rules.isEmpty) {
      return EmptyState(
        icon: Icons.alt_route,
        title: 'No forwarding rules yet',
        message: 'Approving a request creates a rule automatically. You can also add one yourself.',
        action: FilledButton.icon(
          onPressed: () => showAddRuleDialog(context, app),
          icon: const Icon(Icons.add),
          label: const Text('Add rule'),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
      itemCount: app.rules.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, i) => _RuleCard(app: app, rule: app.rules[i]),
    );
  }
}

class _RuleCard extends StatelessWidget {
  const _RuleCard({required this.app, required this.rule});
  final AppController app;
  final ForwardRule rule;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(rule.sourceEmail, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(children: [
                      Icon(Icons.subdirectory_arrow_right, size: 16, color: theme.colorScheme.primary),
                      const SizedBox(width: 4),
                      Expanded(child: Text(rule.requestorEmail, style: theme.textTheme.bodyMedium)),
                    ]),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${rule.requestId == null ? 'Added manually' : 'From request #${rule.requestId}'}'
                    '  •  ${rule.forwardCount} forwarded'
                    '${rule.lastForwardedAt == null ? '' : '  •  last ${relativeTime(rule.lastForwardedAt)}'}',
                    style: muted,
                  ),
                ],
              ),
            ),
            Switch(
              value: rule.active,
              onChanged: (v) async {
                await app.setRuleActive(rule.id, v);
                if (context.mounted) showMessage(context, v ? 'Rule enabled.' : 'Rule disabled. Forwarding stopped.');
              },
            ),
            IconButton(
              tooltip: 'Delete rule',
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                final ok = await confirm(
                  context,
                  title: 'Delete this rule?',
                  message: 'Emails from ${rule.sourceEmail} will no longer be forwarded to ${rule.requestorEmail}.'
                      '${rule.requestId == null ? '' : '\n\nThe request it came from will be marked as revoked.'}',
                  action: 'Delete',
                  destructive: true,
                );
                if (!ok) return;
                await app.deleteRule(rule.id);
                if (context.mounted) showMessage(context, 'Rule deleted.');
              },
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showAddRuleDialog(BuildContext context, AppController app) async {
  final source = TextEditingController();
  final target = TextEditingController();
  String? error;
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: const Text('Add forwarding rule'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: source,
                keyboardType: TextInputType.emailAddress,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Forward emails from',
                  hintText: 'billing@vendor.com or @vendor.com',
                  helperText: 'An address, or @domain for everyone at a domain',
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: target,
                keyboardType: TextInputType.emailAddress,
                autocorrect: false,
                decoration: const InputDecoration(labelText: 'Forward to', hintText: 'colleague@company.com'),
              ),
              if (error != null) ...[
                const SizedBox(height: 12),
                Text(error!, style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              try {
                await app.addRule(source.text, target.text);
                if (ctx.mounted) Navigator.pop(ctx);
                if (context.mounted) showMessage(context, 'Rule added.');
              } catch (e) {
                setState(() => error = '$e');
              }
            },
            child: const Text('Add rule'),
          ),
        ],
      ),
    ),
  );
}

// ------------------------------------------------------------------- Inbox
class InboxPage extends StatelessWidget {
  const InboxPage({super.key, required this.app});
  final AppController app;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return RefreshIndicator(
      onRefresh: () => app.checkNow(),
      child: app.emails.isEmpty
          ? EmptyState(
              icon: Icons.mark_email_unread_outlined,
              title: 'No emails yet',
              message: 'The ${app.settings.maxEmails} most recent incoming emails are kept here. Pull down to check now.',
            )
          : ListView.separated(
              padding: const EdgeInsets.only(bottom: 24),
              itemCount: app.emails.length + 1,
              separatorBuilder: (_, i) => i == 0 ? const SizedBox.shrink() : const Divider(indent: 72),
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: Text(
                      'Most recent ${app.settings.maxEmails} incoming emails',
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  );
                }
                final e = app.emails[i - 1];
                final name = e.senderName.isEmpty ? e.sender : e.senderName;
                // Unread mail stands out in bold, as in other mail apps.
                final weight = e.isRead ? FontWeight.w400 : FontWeight.w700;
                return ListTile(
                  leading: CircleAvatar(
                    backgroundColor: theme.colorScheme.secondaryContainer,
                    foregroundColor: theme.colorScheme.onSecondaryContainer,
                    child: Text(name.isEmpty ? '?' : name[0].toUpperCase()),
                  ),
                  title: Row(
                    children: [
                      Expanded(
                        child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: weight)),
                      ),
                      const SizedBox(width: 8),
                      if (e.fileAttachments.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Icon(Icons.attach_file, size: 15, color: theme.colorScheme.onSurfaceVariant),
                        ),
                      // The time of the mail itself, not of the download.
                      Text(
                        formatMailTime(e.date),
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: weight,
                          color: e.isRead ? null : theme.colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                  subtitle: Row(
                    children: [
                      Expanded(
                        child: Text(
                          e.subject.isEmpty ? '(no subject)' : e.subject,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: e.isRead ? null : TextStyle(fontWeight: weight, color: theme.colorScheme.onSurface),
                        ),
                      ),
                      if (e.status != 'STORED') ...[const SizedBox(width: 8), emailStatusChip(e.status)],
                    ],
                  ),
                  onTap: () {
                    app.markRead(e);
                    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => EmailDetailPage(email: e, app: app)));
                  },
                );
              },
            ),
    );
  }
}

// ---------------------------------------------------------------- Activity
class ActivityPage extends StatelessWidget {
  const ActivityPage({super.key, required this.app});
  final AppController app;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          TabBar(tabs: [
            const Tab(text: 'History'),
            Tab(text: app.failed.isEmpty ? 'Failed' : 'Failed (${app.failed.length})'),
          ]),
          Expanded(child: TabBarView(children: [_history(context), _failed(context)])),
        ],
      ),
    );
  }

  static IconData _icon(String event) {
    final e = event.toLowerCase();
    if (e.contains('fail')) return Icons.error_outline;
    if (e.contains('approved')) return Icons.check_circle_outline;
    if (e.contains('denied') || e.contains('revoked')) return Icons.block_outlined;
    if (e.contains('forwarded')) return Icons.forward_to_inbox_outlined;
    if (e.contains('request')) return Icons.mark_email_unread_outlined;
    if (e.contains('rule')) return Icons.alt_route;
    if (e.contains('settings')) return Icons.settings_outlined;
    return Icons.info_outline;
  }

  Widget _history(BuildContext context) {
    final theme = Theme.of(context);
    if (app.audit.isEmpty) {
      return const EmptyState(
        icon: Icons.history,
        title: 'No activity yet',
        message: 'Requests, approvals, forwarded emails and errors are recorded here.',
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: app.audit.length,
      separatorBuilder: (_, _) => const Divider(indent: 56),
      itemBuilder: (context, i) {
        final a = app.audit[i];
        final isError = a.event.toLowerCase().contains('fail');
        return ListTile(
          dense: true,
          leading: Icon(_icon(a.event), color: isError ? theme.colorScheme.error : theme.colorScheme.primary),
          title: Text(a.event, style: theme.textTheme.bodyLarge),
          subtitle: Text(a.details.isEmpty ? formatDateTime(a.ts) : '${a.details}\n${formatDateTime(a.ts)}'),
          isThreeLine: a.details.isNotEmpty,
        );
      },
    );
  }

  Widget _failed(BuildContext context) {
    final theme = Theme.of(context);
    if (app.failed.isEmpty) {
      return const EmptyState(
        icon: Icons.mark_email_read_outlined,
        title: 'Nothing failed',
        message: 'Emails that could not be sent after several attempts are kept here so you can retry them.',
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: app.failed.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, i) {
        final f = app.failed[i];
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Expanded(child: Text(f.kind, style: theme.textTheme.titleSmall)),
                  StatusChip('${f.attempts} attempt${f.attempts == 1 ? '' : 's'}', tone: ChipTone.danger),
                ]),
                const SizedBox(height: 6),
                InfoRow('To', f.recipients.join(', ')),
                InfoRow('Subject', f.subject),
                InfoRow('Created', formatDateTime(f.createdAt)),
                InfoRow('Error', f.error),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () async {
                          await app.discardFailed(f.id);
                          if (context.mounted) showMessage(context, 'Discarded.');
                        },
                        child: const Text('Discard'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () async {
                          try {
                            final ok = await app.retryFailed(f.id);
                            if (context.mounted) {
                              showMessage(context, ok ? 'Sent.' : 'Sending failed again.', error: !ok);
                            }
                          } catch (e) {
                            if (context.mounted) showMessage(context, '$e', error: true);
                          }
                        },
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
